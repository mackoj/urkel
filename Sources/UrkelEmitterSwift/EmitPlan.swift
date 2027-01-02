import UrkelAST

extension SwiftSyntaxEmitter {
    /// What the emitter derives from a `UrkelFile`, computed once per `emit(file:)`.
    ///
    /// Emission asks the same questions for every state and transition: a state's outgoing transitions and hooks,
    /// every closure the machine stores, which states run a timer. Answering them from the file each time made
    /// emitting a machine cubic in its number of transitions. The members the emitter reads from a file have the
    /// same names here, so the emitter reads a plan where it used to read the file.
    struct EmitPlan {
        /// A closure that the user provides.
        struct Effect {
            enum Kind { case transition, output, action, `guard` }

            /// Its name in the effects struct.
            let name: String
            let kind: Kind
            /// What it receives after the context.
            let params: [Parameter]
        }

        let machineName: String
        let contextType: String?
        let isPure: Bool
        let hasSnapshot: Bool
        let isObservable: Bool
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
        /// Everything the machine asks of its user: transitions, then actions, then guards, in the order of first use.
        let effects: [Effect]
        private let actions: [String: Effect]
        private let guards: [String: Effect]
        /// Every phase with data. A nested one has its full name, `Active.Playing`, and its parent's data before its own.
        let statesWithData: [SimpleStateDecl]
        /// Every type that the file names.
        let types: [String]
        /// Every event, once per set of values, in source order.
        let sentEvents: [EventDecl]
        /// Every output event, once.
        let outputs: [EventDecl]
        /// Whether `*` sends some: their streams last until a final state.
        let hasMachineOutputs: Bool
        /// The output events of `*`, and the states that send one of their own instead.
        private let machineOutputNames: Set<String>
        private let ownOutputs: Set<SourceEvent>
        /// The states that have some of their own. A nested one has its own name.
        let outputStateNames: Set<String>
        /// Whether one of them has no nested states.
        let hasSimpleOutputs: Bool
        let compoundStatesWithOutputs: [CompoundStateDecl]
        /// The names that several sent events have.
        let repeatedEventNames: Set<String>
        /// Whether the machine's file, and the client's, name a Foundation type or are told to import it.
        let machineNeedsFoundation: Bool
        let clientNeedsFoundation: Bool
        let statesWithTimers: [SimpleStateDecl]
        /// The states without nested ones, by their own name, and the compound states, that have a timer.
        let timerStateNames: Set<String>
        let compoundStatesWithTimers: [CompoundStateDecl]
        /// The compound states that a transition enters through `.History`. The machine remembers the child it left.
        let historyStates: [CompoundStateDecl]
        let subMachineImports: [ImportDecl]
        let entryActions: [String: [String]]
        let exitActions: [String: [String]]
        /// `source.event` pairs whose top-level, standard-arrow transitions include a guarded one: each of their
        /// transitions has its own effect, named after its destination.
        private let guardedEvents: Set<SourceEvent>
        /// The effect names of the events that exist with several payloads.
        private let overloadedEvents: [EventKey: String]

        init(_ source: UrkelFile) {
            let file = source.namedForSwift()
            machineName = file.machineName
            contextType = file.contextType
            isPure = file.isPure
            hasSnapshot = file.hasSnapshot
            isObservable = file.isObservable
            docComments = file.docComments
            let (states, topLevel) = Self.attachingToChildren(file)
            self.states = states
            imports = file.imports
            entryExitHooks = file.entryExitHooks
            let transitionStmts = Self.expandingWildcards(topLevel, states: states)
            self.transitionStmts = transitionStmts
            reactiveStmts = file.reactiveStmts
            let simpleStates = file.simpleStates
            self.simpleStates = simpleStates
            initState = file.initState

            let compoundStates = states.compactMap { state -> CompoundStateDecl? in
                guard case .compound(let compound) = state else { return nil }
                return compound
            }
            self.compoundStates = compoundStates
            compoundStatesByName = Dictionary(compoundStates.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            simpleStatesByName = Dictionary(simpleStates.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })

            let allTransitions = transitionStmts + compoundStates.flatMap(\.innerTransitions)
            var sentEvents: [String: [EventDecl]] = [:]
            self.sentEvents = allTransitions.compactMap { transition in
                guard case .event(let event) = transition.event, !transition.isOutputEvent,
                    sentEvents[event.name]?.contains(event) != true
                else { return nil }
                sentEvents[event.name, default: []].append(event)
                return event
            }
            repeatedEventNames = Set(sentEvents.filter { $0.value.count > 1 }.keys)
            let machineOutputNames = Set(topLevel.lazy.filter { $0.source == .wildcard && $0.isOutputEvent }.compactMap(\.eventName))
            var ownOutputs = Set<SourceEvent>()
            if !machineOutputNames.isEmpty {
                for transition in topLevel + compoundStates.flatMap(\.innerTransitions) where transition.isOutputEvent {
                    guard case .state(let ref) = transition.source, let name = transition.eventName else { continue }
                    ownOutputs.insert(SourceEvent(source: ref.name, event: name))
                }
            }
            var outputs: [EventDecl] = []
            var outputSources = Set<String>()
            var hasMachineOutputs = false
            for transition in allTransitions where transition.isOutputEvent {
                guard case .event(let event) = transition.event, case .state(let ref) = transition.source else { continue }
                if !outputs.contains(event) { outputs.append(event) }
                if machineOutputNames.contains(event.name), !ownOutputs.contains(SourceEvent(source: ref.name, event: event.name)) {
                    hasMachineOutputs = true
                } else {
                    outputSources.insert(ref.name)
                }
            }
            self.outputs = outputs
            self.hasMachineOutputs = hasMachineOutputs
            self.machineOutputNames = machineOutputNames
            self.ownOutputs = ownOutputs
            outputStateNames = outputSources
            compoundStatesWithOutputs = compoundStates.filter { outputSources.contains($0.name) }
            hasSimpleOutputs = outputSources.count > compoundStatesWithOutputs.count
            let destinations = allTransitions.compactMap(\.destination) + file.reactiveStmts.compactMap(\.destination)
            let restored = Set(destinations.filter { $0.components.last == "History" }.map(\.name))
            historyStates = restored.isEmpty ? [] : compoundStates.filter { compound in
                compound.history != nil && restored.contains("\(compound.name).History")
                    && !compound.children.contains { $0.name == "History" }
            }
            var outgoing: [String: [TransitionStmt]] = [:]
            var guardedEvents = Set<SourceEvent>()
            var timerSources = Set<String>()
            for t in transitionStmts {
                guard case .state(let ref) = t.source else { continue }
                outgoing[ref.name, default: []].append(t)
            }
            for t in allTransitions {
                guard case .timer = t.event, t.arrow == .standard, case .state(let ref) = t.source else { continue }
                timerSources.insert(ref.name)
            }
            for t in allTransitions where t.arrow == .standard && t.guard != nil {
                guard case .state(let ref) = t.source, case .event(let ev) = t.event else { continue }
                guardedEvents.insert(SourceEvent(source: ref.name, event: ev.name))
            }
            self.outgoing = outgoing
            self.guardedEvents = guardedEvents
            statesWithTimers = timerSources.isEmpty
                ? [] : (simpleStates + compoundStates.flatMap(\.children)).filter { timerSources.contains($0.name) }
            compoundStatesWithTimers = compoundStates.filter { timerSources.contains($0.name) }
            timerStateNames = timerSources
            let nested = compoundStates.flatMap { compound in
                compound.children.map {
                    SimpleStateDecl(kind: $0.kind, params: $0.params, name: "\(compound.name).\($0.name)")
                }
            }
            statesWithData = (simpleStates + nested).filter { !$0.params.isEmpty }

            let overloadedEvents = Self.overloadedEvents(in: allTransitions)
            self.overloadedEvents = overloadedEvents
            var names = Set<String>()
            var effects: [Effect] = []
            for t in allTransitions where t.arrow == .standard && t.destination != nil {
                let name = Self.effectName(for: t, guardedEvents: guardedEvents, overloadedEvents: overloadedEvents)
                guard names.insert(name).inserted else { continue }
                var params: [Parameter] = []
                if case .event(let event) = t.event { params = event.params }
                effects.append(Effect(name: name, kind: .transition, params: params))
            }

            for event in outputs where names.insert(event.name).inserted {
                effects.append(Effect(name: event.name, kind: .output, params: event.params))
            }

            /// An event, an action and a guard may share a name in the source.
            func unique(_ name: String, suffix: String) -> String {
                let name = variableName(from: typeName(from: name))
                return names.insert(escaped(name)).inserted ? escaped(name) : "\(name)\(suffix)"
            }
            let (actionNames, actionParams) = Self.actions(in: file, transitions: allTransitions)
            var actions: [String: Effect] = [:]
            for name in actionNames {
                let effect = Effect(name: unique(name, suffix: "Action"), kind: .action, params: actionParams[name] ?? [])
                actions[name] = effect
                effects.append(effect)
            }
            self.actions = actions

            let (guardNames, guardParams) = Self.guards(in: allTransitions)
            var guards: [String: Effect] = [:]
            for name in guardNames {
                let effect = Effect(name: unique(name, suffix: "Guard"), kind: .guard, params: guardParams[name] ?? [])
                guards[name] = effect
                effects.append(effect)
            }
            self.guards = guards
            self.effects = effects

            let importsFoundation = file.imports.contains { $0.name == "Foundation" }
            let context = [file.contextType].compactMap { $0 }
            let payloads = allTransitions.flatMap { t -> [Parameter] in
                if case .event(let event) = t.event { event.params } else { [] }
            }
            types = (payloads + statesWithData.flatMap(\.params) + (file.initState?.params ?? [])).map(\.typeExpr) + context
            machineNeedsFoundation = importsFoundation
                || Self.nameFoundation((payloads + statesWithData.flatMap(\.params)).map(\.typeExpr) + context)
            clientNeedsFoundation = importsFoundation
                || Self.nameFoundation(
                    (effects.flatMap(\.params) + (file.initState?.params ?? [])).map(\.typeExpr) + context)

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

            let forkMachines = Set(allTransitions.compactMap { $0.fork?.machine })
            let reactiveMachines = Set(reactiveStmts.compactMap { r -> String? in
                if case .machine(let n) = r.source.target { return n }
                return nil
            })
            let referenced = forkMachines.union(reactiveMachines)
            subMachineImports = file.imports.filter { referenced.contains($0.name) }
        }

        /// Whether `*` sends `event` in `state`, and not the state itself.
        func isMachineOutput(_ event: EventDecl, of state: String) -> Bool {
            machineOutputNames.contains(event.name) && !ownOutputs.contains(SourceEvent(source: state, event: event.name))
        }

        /// Whether `*` sends `event` in every state.
        func isMachineOutput(_ event: EventDecl) -> Bool {
            machineOutputNames.contains(event.name) && !ownOutputs.contains { $0.event == event.name }
        }

        /// Every action, in the order of first use, with the values it receives: those that each event triggering it
        /// carries. A hook, a timer or `always` carries none.
        private static func actions(in file: UrkelFile, transitions: [TransitionStmt])
            -> (names: [String], params: [String: [Parameter]])
        {
            var uses = transitions.map { ($0.action?.actions ?? [], $0.event.values) }
            uses += file.entryExitHooks.map { ($0.actions, []) }
            uses += file.reactiveStmts.map { ($0.action?.actions ?? [], []) }
            return commonValues(uses)
        }

        /// Every guard, in the order of first use, with the values it receives: the same rule as for actions.
        private static func guards(in transitions: [TransitionStmt]) -> (names: [String], params: [String: [Parameter]]) {
            commonValues(transitions.map { t in
                switch t.guard {
                case .named(let name), .negated(let name): ([name], t.event.values)
                case .else, nil: ([], [])
                }
            })
        }

        /// The names in the order of first use, and the values that all the uses of each have in common.
        private static func commonValues(_ uses: [(names: [String], values: [Parameter])])
            -> (names: [String], params: [String: [Parameter]])
        {
            var names: [String] = []
            var params: [String: [Parameter]] = [:]
            for use in uses {
                for name in use.names {
                    if let known = params[name] {
                        params[name] = known.filter(use.values.contains)
                    } else {
                        names.append(name)
                        params[name] = use.values
                    }
                }
            }
            return (names, params)
        }

        private static func nameFoundation(_ types: [String]) -> Bool {
            types.contains { type in
                type.split { !$0.isLetter && !$0.isNumber }.contains { name in
                    foundationTypes.contains(String(name)) || name.hasPrefix("NS") || name.hasPrefix("URL")
                }
            }
        }

        /// The common ones. For another, the machine says `@import Foundation`.
        private static let foundationTypes: Set<String> = [
            "AttributedString", "Bundle", "CGFloat", "CGPoint", "CGRect", "CGSize", "Calendar", "CharacterSet", "Data",
            "Date", "DateComponents", "DateInterval", "Decimal", "FileHandle", "FileManager", "HTTPURLResponse",
            "IndexPath", "IndexSet", "JSONDecoder", "JSONEncoder", "Locale", "LocalizedError", "Measurement",
            "Notification", "Process", "Progress", "TimeInterval", "TimeZone", "UUID", "UserDefaults",
        ]

        /// The effect that transition `t` runs.
        func effectName(for t: TransitionStmt) -> String {
            Self.effectName(for: t, guardedEvents: guardedEvents, overloadedEvents: overloadedEvents)
        }

        private static func effectName(
            for t: TransitionStmt, guardedEvents: Set<SourceEvent>, overloadedEvents: [EventKey: String]
        ) -> String {
            let destination = typeName(from: t.destination?.name ?? "")
            guard case .event(let event) = t.event else {
                return t.event == .always ? "alwaysTo\(destination)" : "timerTo\(destination)"
            }
            let name = overloadedEvents.isEmpty ? event.name : overloadedEvents[EventKey(event)] ?? event.name
            guard case .state(let ref) = t.source,
                guardedEvents.contains(SourceEvent(source: ref.name, event: event.name))
            else { return name }
            return "\(unescaped(name))To\(destination)"
        }

        /// `fail` and `fail(reason: String)` need two effects: `fail` and `failReason`. The types are added when the
        /// labels are the same too.
        private static func overloadedEvents(in transitions: [TransitionStmt]) -> [EventKey: String] {
            var payloads: [String: [EventDecl]] = [:]
            for t in transitions where t.arrow == .standard {
                guard case .event(let event) = t.event, payloads[event.name]?.contains(event) != true else { continue }
                payloads[event.name, default: []].append(event)
            }
            var names: [EventKey: String] = [:]
            for events in payloads.values where events.count > 1 {
                for event in events {
                    let labels = event.params.map(\.label)
                    let isAmbiguous = events.contains { $0 != event && $0.params.map(\.label) == labels }
                    names[EventKey(event)] = event.params.reduce(into: event.params.isEmpty ? event.name : unescaped(event.name)) { name, param in
                        name += typeName(from: param.label)
                        if isAmbiguous { name += typeName(from: param.typeExpr) }
                    }
                }
            }
            return names
        }

        func action(_ name: String) -> Effect { actions[name] ?? Effect(name: name, kind: .action, params: []) }

        func `guard`(_ name: String) -> Effect { guards[name] ?? Effect(name: name, kind: .guard, params: []) }

        /// A transition from a child, `Playing.Paused -> eject -> Idle`, means the same inside the braces of its parent and
        /// outside. This moves the outside ones in, and gives each source the child's own name. Each child also gets the
        /// data of its parent.
        private static func attachingToChildren(_ file: UrkelFile) -> (states: [StateDecl], topLevel: [TransitionStmt]) {
            var children: [String: (parent: String, name: String)] = [:]
            for case .compound(let compound) in file.states {
                for child in compound.children {
                    children[child.name] = (compound.name, child.name)
                    children["\(compound.name).\(child.name)"] = (compound.name, child.name)
                }
            }
            guard !children.isEmpty else { return (file.states, file.transitionStmts) }

            func child(_ transition: TransitionStmt) -> (parent: String, transition: TransitionStmt)? {
                guard case .state(let ref) = transition.source, let child = children[ref.name] else { return nil }
                return (child.parent, TransitionStmt(
                    source: .state(StateRef(child.name)), arrow: transition.arrow, event: transition.event,
                    guard: transition.guard, destination: transition.destination, fork: transition.fork,
                    action: transition.action, docComments: transition.docComments))
            }
            var topLevel: [TransitionStmt] = []
            var attached: [String: [TransitionStmt]] = [:]
            for transition in file.transitionStmts {
                if let (parent, transition) = child(transition) {
                    attached[parent, default: []].append(transition)
                } else {
                    topLevel.append(transition)
                }
            }
            let states = file.states.map { state -> StateDecl in
                guard case .compound(let compound) = state else { return state }
                return .compound(CompoundStateDecl(
                    name: compound.name, params: compound.params, history: compound.history,
                    children: compound.params.isEmpty ? compound.children : compound.children.map { child in
                        SimpleStateDecl(
                            kind: child.kind, params: compound.params + child.params, name: child.name,
                            history: child.history, docComments: child.docComments)
                    },
                    innerTransitions: compound.innerTransitions.map { child($0)?.transition ?? $0 }
                        + (attached[compound.name] ?? []),
                    docComments: compound.docComments))
            }
            return (states, topLevel)
        }

        /// The file's transitions with each `*` source written out for every state that can be left (US-1.18). A state
        /// that handles the event itself keeps its own transition.
        private static func expandingWildcards(_ statements: [TransitionStmt], states: [StateDecl]) -> [TransitionStmt] {
            guard statements.contains(where: { $0.source == .wildcard }) else { return statements }
            let handled = Set(statements.compactMap { t -> SourceEvent? in
                guard case .state(let ref) = t.source, let event = t.eventName else { return nil }
                return SourceEvent(source: ref.name, event: event)
            })
            let sources = states.compactMap { state -> String? in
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

        private struct EventKey: Hashable {
            let name: String
            let params: [String]

            init(_ event: EventDecl) {
                name = event.name
                params = event.params.flatMap { [$0.label, $0.typeExpr] }
            }
        }

        private struct SourceEvent: Hashable {
            let source: String
            let event: String
        }
    }
}

extension EventOrTimer {
    /// The values an event carries. A timer and `always` carry none.
    fileprivate var values: [Parameter] {
        if case .event(let event) = self { event.params } else { [] }
    }
}
