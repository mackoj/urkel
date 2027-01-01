import UrkelAST

extension SwiftSyntaxEmitter {
    /// What the emitter derives from a `UrkelFile`, computed once per `emit(file:)`.
    ///
    /// Emission asks the same questions for every state and transition: a state's outgoing transitions and hooks,
    /// every closure the machine stores, which states run a timer. Answering them from the file each time made
    /// emitting a machine cubic in its number of transitions. The members the emitter reads from a file have the
    /// same names here, so the emitter reads a plan where it used to read the file.
    struct EmitPlan {
        let machineName: String
        let contextType: String?
        let docComments: [DocComment]
        let states: [StateDecl]
        let imports: [ImportDecl]
        let entryExitHooks: [EntryExitDecl]
        let transitionStmts: [TransitionStmt]
        let reactiveStmts: [ReactiveStmt]
        let simpleStates: [SimpleStateDecl]
        let initState: SimpleStateDecl?

        let compoundStates: [CompoundStateDecl]
        /// The first compound state and the first simple state with each name, as `first(where:)` finds them.
        let compoundStatesByName: [String: CompoundStateDecl]
        let simpleStatesByName: [String: SimpleStateDecl]
        /// Top-level transitions by the name of their source state, in source order.
        let outgoing: [String: [TransitionStmt]]
        /// Every closure the machine stores for a transition, in the order they are first used.
        let closureInfos: [TransitionClosureInfo]
        private let closurePropNames: Set<String>
        let actionNames: [String]
        let guardNames: [String]
        let statesWithData: [SimpleStateDecl]
        /// Whether a payload, a state's data or the context is a Foundation type.
        let usesFoundationTypes: Bool
        let statesWithTimers: [SimpleStateDecl]
        let timerStateNames: Set<String>
        let subMachineImports: [ImportDecl]
        let entryActions: [String: [String]]
        let exitActions: [String: [String]]
        /// `source.event` pairs whose top-level, standard-arrow transitions include a guarded one: each of their
        /// transitions stores its own closure, named after its destination.
        private let guardedEvents: Set<SourceEvent>

        init(_ file: UrkelFile) {
            machineName = file.machineName
            contextType = file.contextType
            docComments = file.docComments
            states = file.states
            imports = file.imports
            entryExitHooks = file.entryExitHooks
            let transitionStmts = Self.expandingWildcards(in: file)
            self.transitionStmts = transitionStmts
            reactiveStmts = file.reactiveStmts
            let simpleStates = file.simpleStates
            self.simpleStates = simpleStates
            initState = file.initState

            let compoundStates = file.states.compactMap { state -> CompoundStateDecl? in
                guard case .compound(let compound) = state else { return nil }
                return compound
            }
            self.compoundStates = compoundStates
            compoundStatesByName = Dictionary(compoundStates.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            simpleStatesByName = Dictionary(simpleStates.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })

            let allTransitions = transitionStmts + compoundStates.flatMap(\.innerTransitions)
            var outgoing: [String: [TransitionStmt]] = [:]
            var guardedEvents = Set<SourceEvent>()
            var timerSources = Set<String>()
            for t in transitionStmts {
                guard case .state(let ref) = t.source else { continue }
                outgoing[ref.name, default: []].append(t)
                if case .timer = t.event, t.arrow == .standard { timerSources.insert(ref.name) }
            }
            for t in allTransitions where t.arrow == .standard && t.guard != nil {
                guard case .state(let ref) = t.source, case .event(let ev) = t.event else { continue }
                guardedEvents.insert(SourceEvent(source: ref.name, event: ev.name))
            }
            self.outgoing = outgoing
            self.guardedEvents = guardedEvents
            let statesWithTimers = simpleStates.filter { timerSources.contains($0.name) }
            self.statesWithTimers = statesWithTimers
            timerStateNames = Set(statesWithTimers.map(\.name))
            statesWithData = simpleStates.filter { !$0.params.isEmpty }
            let events = allTransitions.flatMap { t -> [Parameter] in
                // An output event has no generated method yet, so its payload is in no signature.
                guard case .event(let event) = t.event, !t.isOutputEvent else { return [] }
                return event.params
            }
            let types = (events + simpleStates.flatMap(\.params)).map(\.typeExpr) + [file.contextType].compactMap { $0 }
            usesFoundationTypes = types.contains { type in
                type.split { !$0.isLetter && !$0.isNumber }.contains { Self.foundationTypes.contains(String($0)) }
            }

            var seen = Set<String>()
            var closureInfos: [TransitionClosureInfo] = []
            for t in allTransitions {
                // Standard event transitions
                if case .event(let ev) = t.event, t.arrow == .standard {
                    let propName = Self.transitionPropName(for: t, guardedEvents: guardedEvents)
                    if seen.insert(propName).inserted {
                        closureInfos.append(TransitionClosureInfo(
                            event: ev.name,
                            propName: propName,
                            params: ev.params.map { Parameter(label: $0.label, typeExpr: $0.typeExpr) }
                        ))
                    }
                }
                // Eventless transitions share one closure per destination
                if t.event == .always, t.arrow == .standard, t.destination != nil {
                    let propName = Self.transitionPropName(for: t, guardedEvents: guardedEvents)
                    if seen.insert(propName).inserted {
                        closureInfos.append(TransitionClosureInfo(
                            event: String(propName.dropFirst()), propName: propName, params: []))
                    }
                }
                // Timer transitions — closure takes (Ctx) -> Ctx with no event params
                if case .timer(_) = t.event, t.arrow == .standard, let dest = t.destination {
                    let propName = "_timerTo\(typeName(from: dest.name))"
                    if seen.insert(propName).inserted {
                        closureInfos.append(TransitionClosureInfo(
                            event: "timerTo\(typeName(from: dest.name))",
                            propName: propName,
                            params: []
                        ))
                    }
                }
            }
            self.closureInfos = closureInfos
            closurePropNames = seen

            var actionNames: [String] = []
            var seenActions = Set<String>()
            for t in allTransitions {
                for a in (t.action?.actions ?? []) where seenActions.insert(a).inserted { actionNames.append(a) }
            }
            for hook in file.entryExitHooks {
                for a in hook.actions where seenActions.insert(a).inserted { actionNames.append(a) }
            }
            for r in reactiveStmts {
                for a in (r.action?.actions ?? []) where seenActions.insert(a).inserted { actionNames.append(a) }
            }
            self.actionNames = actionNames

            var guardNames: [String] = []
            var seenGuards = Set<String>()
            for t in allTransitions {
                switch t.guard {
                case .named(let n), .negated(let n):
                    if seenGuards.insert(n).inserted { guardNames.append(n) }
                case .else, nil:
                    break
                }
            }
            self.guardNames = guardNames

            var entryActions: [String: [String]] = [:]
            var exitActions: [String: [String]] = [:]
            for hook in file.entryExitHooks {
                switch hook.hook {
                case .entry: entryActions[hook.state.name, default: []].append(contentsOf: hook.actions)
                case .exit:  exitActions[hook.state.name, default: []].append(contentsOf: hook.actions)
                }
            }
            self.entryActions = entryActions
            self.exitActions = exitActions

            let forkMachines = Set(transitionStmts.compactMap { $0.fork?.machine })
            let reactiveMachines = Set(reactiveStmts.compactMap { r -> String? in
                if case .machine(let n) = r.source.target { return n }
                return nil
            })
            let referenced = forkMachines.union(reactiveMachines)
            subMachineImports = file.imports.filter { referenced.contains($0.name) }
        }

        private static let foundationTypes: Set<String> = [
            "AttributedString", "Bundle", "Calendar", "CharacterSet", "Data", "Date", "DateComponents", "DateInterval",
            "Decimal", "HTTPURLResponse", "IndexPath", "IndexSet", "Locale", "Measurement", "Notification",
            "NSError", "Progress", "TimeInterval", "TimeZone", "URL", "URLComponents", "URLError", "URLRequest",
            "URLResponse", "URLSession", "UUID",
        ]

        /// The property that stores the closure for transition `t`.
        func transitionPropName(for t: TransitionStmt) -> String {
            Self.transitionPropName(for: t, guardedEvents: guardedEvents)
        }

        private static func transitionPropName(for t: TransitionStmt, guardedEvents: Set<SourceEvent>) -> String {
            guard case .event(let ev) = t.event, case .state(let ref) = t.source else {
                return "_alwaysTo\(typeName(from: t.destination?.name ?? ""))"
            }
            if guardedEvents.contains(SourceEvent(source: ref.name, event: ev.name)), let dest = t.destination {
                return "_\(variableName(from: typeName(from: ev.name)))To\(typeName(from: dest.name))"
            } else {
                return closurePropertyName(for: ev.name, params: ev.params.map { Parameter(label: $0.label, typeExpr: $0.typeExpr) })
            }
        }

        /// The property that stores an action's closure. An event may have the same name as an action.
        func actionProperty(_ name: String) -> String {
            let property = actionPropertyName(for: name)
            return closurePropNames.contains(property) ? "\(property)Action" : property
        }

        /// The property that stores a guard's closure. An event or an action may have the same name as a guard.
        func guardProperty(_ name: String) -> String {
            let property = guardPropertyName(for: name)
            return closurePropNames.contains(property) || actionNames.contains(name) ? "\(property)Guard" : property
        }

        /// The file's transitions with each `*` source written out for every state that can be left (US-1.18). A state
        /// that handles the event itself keeps its own transition.
        private static func expandingWildcards(in file: UrkelFile) -> [TransitionStmt] {
            let statements = file.transitionStmts
            guard statements.contains(where: { $0.source == .wildcard }) else { return statements }
            let handled = Set(statements.compactMap { t -> SourceEvent? in
                guard case .state(let ref) = t.source, let event = t.eventName else { return nil }
                return SourceEvent(source: ref.name, event: event)
            })
            let sources = file.states.compactMap { state -> String? in
                if case .simple(let simple) = state, simple.kind == .final { return nil }
                return state.name
            }
            return statements.flatMap { t -> [TransitionStmt] in
                guard t.source == .wildcard else { return [t] }
                return sources.compactMap { source in
                    if let event = t.eventName, handled.contains(SourceEvent(source: source, event: event)) { return nil }
                    return TransitionStmt(
                        source: .state(StateRef(source)), arrow: t.arrow, event: t.event, guard: t.guard,
                        destination: t.destination, fork: t.fork, action: t.action, docComments: t.docComments)
                }
            }
        }

        private struct SourceEvent: Hashable {
            let source: String
            let event: String
        }
    }
}
