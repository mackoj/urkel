import UrkelAST

// Everything that moves a machine from one phase to another: events, guards, `always`, timers, `@on` reactions and
// the events of the combined state enum. They all build their body with `move(_:from:)`.

extension SwiftSyntaxEmitter {
    /// The phase a set of transition methods starts from: a simple state, or a child of a compound state.
    struct Origin {
        /// The phase type, such as `PlayerPhase.Active.Playing`.
        let phase: String
        /// The state's name in the source, for doc comments.
        let name: String
        /// The names a hook can use for this phase itself: `Active.Playing` and `Playing`.
        let hookNames: [String]
        /// The compound state around this phase. Its hooks run only when a move crosses its border.
        let parent: String?
        /// The data this phase carries.
        let params: [Parameter]
        /// How generated code reads the machine's stored properties: empty inside a method, `m.` in the state enum.
        let receiver: String
        /// Wraps a machine in this phase into the combined state enum.
        let wrap: (String) -> String

        /// Where the phase's own data is read from: `self.`, or the receiver.
        var dataReceiver: String { receiver.isEmpty ? "self." : receiver }
    }

    func origin(_ state: SimpleStateDecl, receiver: String = "", in file: EmitPlan) -> Origin {
        let caseName = stateCaseName(for: state.name)
        return Origin(
            phase: phasePath(for: state.name, in: file), name: state.name, hookNames: [state.name],
            parent: nil, params: state.params, receiver: receiver, wrap: { ".\(caseName)(\($0))" })
    }

    func origin(_ child: SimpleStateDecl, of compound: CompoundStateDecl, receiver: String = "", in file: EmitPlan)
        -> Origin
    {
        let path = "\(compound.name).\(child.name)"
        let caseName = stateCaseName(for: compound.name)
        let inner = innerStateEnumName(for: compound.name, machineName: file.machineName)
        let childCase = stateCaseName(for: child.name)
        return Origin(
            phase: phasePath(for: path, in: file), name: path, hookNames: [path, child.name],
            parent: compound.name, params: [], receiver: receiver, wrap: { ".\(caseName)(\(inner).\(childCase)(\($0)))" })
    }

    // MARK: - Destinations

    /// A destination resolved to one phase: a compound state is entered through its initial child.
    private func destination(_ name: String, in file: EmitPlan) -> Origin? {
        if let compound = file.compoundStatesByName[name] {
            let child = compound.children.first { $0.kind == .`init` } ?? compound.children.first
            return child.map { origin($0, of: compound, in: file) }
        }
        if let state = file.simpleStatesByName[name] { return origin(state, in: file) }
        for compound in file.compoundStates {
            if let child = compound.children.first(where: { $0.name == name || "\(compound.name).\($0.name)" == name }) {
                return origin(child, of: compound, in: file)
            }
        }
        return nil
    }

    private func machineType(_ phase: Origin, in file: EmitPlan) -> String {
        "\(machineTypeName(for: file.machineName))<\(phase.phase)>"
    }

    // MARK: - One move

    /// What one transition does, whatever triggered it.
    struct Move {
        let destination: String
        /// The closure the user supplies. Reactions have none.
        var closure: String?
        var params: [Parameter] = []
        var actions: [String] = []
        var fork: ForkClause?
    }

    /// Destination data that neither the event nor the source phase provides. The method takes it as extra parameters,
    /// so a phase never starts without its data.
    private func missingParams(_ move: Move, from origin: Origin, in file: EmitPlan) -> [Parameter] {
        (destination(move.destination, in: file)?.params ?? []).filter { param in
            !move.params.contains { $0.label == param.label }
                && !origin.params.contains { $0.label == param.label && $0.typeExpr == param.typeExpr }
        }
    }

    private func signature(_ moves: [Move], params: [Parameter], from origin: Origin, in file: EmitPlan) -> [Parameter] {
        moves.reduce(into: params) { result, move in
            for param in missingParams(move, from: origin, in: file)
            where !result.contains(where: { $0.label == param.label }) {
                result.append(param)
            }
        }
    }

    /// The statements that perform `move` and the expression that builds the machine in its new phase.
    private func move(_ move: Move, from origin: Origin, indent: Int, in file: EmitPlan)
        -> (statements: [String], destination: Origin, machine: String)?
    {
        guard let dest = destination(move.destination, in: file) else { return nil }
        let pad = String(repeating: " ", count: indent)
        let this = origin.receiver
        let hasContext = file.contextType != nil
        let missing = Set(missingParams(move, from: origin, in: file).map(\.label))
        // Between two children the parent stays active; naming the parent leaves it and enters it again.
        let staysInParent = origin.parent != nil && dest.parent == origin.parent && move.destination != origin.parent
        let exited = origin.hookNames + (staysInParent ? [] : [origin.parent].compactMap { $0 })
        let entered = (staysInParent ? [] : [dest.parent].compactMap { $0 }) + dest.hookNames
        var lines: [String] = []

        // Data the next phase keeps from this one, read before the machine is taken apart.
        for param in dest.params
        where !missing.contains(param.label) && !move.params.contains(where: { $0.label == param.label }) {
            lines.append("\(pad)let \(param.label) = \(origin.dataReceiver)\(param.label)")
        }
        if file.timerStateNames.contains(origin.name) {
            lines.append("\(pad)\(this)_timer?.cancel()")
        }
        for action in exited.flatMap({ file.exitActions[$0] ?? [] }) {
            lines.append("\(pad)await \(this)\(file.actionProperty(action))(\(hasContext ? "\(this)_context" : ""))")
        }
        if let fork = move.fork {
            lines.append("\(pad)let \(stateCaseName(for: fork.machine)) = \(this)_make\(typeName(from: fork.machine))()")
        }

        var context = hasContext ? "\(this)_context" : nil
        if let closure = move.closure {
            let arguments = ([context].compactMap { $0 } + move.params.map(\.label)).joined(separator: ", ")
            lines.append("\(pad)\(hasContext ? "let next = " : "")try await \(this)\(closure)(\(arguments))")
            if hasContext { context = "next" }
        }
        for action in move.actions + entered.flatMap({ file.entryActions[$0] ?? [] }) {
            lines.append("\(pad)await \(this)\(file.actionProperty(action))(\(context ?? ""))")
        }

        let arguments = constructionArguments(
            context: context, destination: dest, forked: move.fork?.machine, receiver: this, in: file)
        let machine = """
            \(machineType(dest, in: file))(
            \(arguments.map { "\(pad)    \($0)" }.joined(separator: ",\n"))
            \(pad))
            """
        return (lines, dest, machine)
    }

    private func constructionArguments(
        context: String?, destination: Origin, forked: String?, receiver: String, in file: EmitPlan
    ) -> [String] {
        var arguments: [String] = []
        if let context { arguments.append("_context: \(context)") }
        if !file.statesWithData.isEmpty {
            arguments.append("_stateData: \(stateDataValue(destination.name, params: destination.params))")
        }
        for name in file.closureInfos.map(\.propName) + file.actionNames.map(file.actionProperty)
            + file.guardNames.map(file.guardProperty)
        {
            arguments.append("\(name): \(receiver)\(name)")
        }
        for machine in file.subMachineImports.map(\.name) {
            let property = "_\(stateCaseName(for: machine))State"
            let value = forked == machine ? stateCaseName(for: machine) : "\(receiver)\(property)"
            arguments.append("\(property): \(value)")
            arguments.append("_make\(typeName(from: machine)): \(receiver)_make\(typeName(from: machine))")
        }
        return arguments
    }

    /// `.loaded(data: data)`, or `.none` for a state without data.
    func stateDataValue(_ state: String, params: [Parameter]) -> String {
        guard !params.isEmpty else { return ".none" }
        return ".\(stateCaseName(for: state))(\(params.map { "\($0.label): \($0.label)" }.joined(separator: ", ")))"
    }

    private func parameterList(_ params: [Parameter]) -> String {
        params.map { "\($0.label): \($0.typeExpr)" }.joined(separator: ", ")
    }

    // MARK: - Transition extensions

    func emitTransitionExtensions(for file: EmitPlan) -> String {
        let machineT = machineTypeName(for: file.machineName)
        var extensions: [String] = []
        func add(_ origin: Origin, _ transitions: [TransitionStmt]) {
            let methods = transitionMethods(transitions, from: origin, in: file)
            guard !methods.isEmpty else { return }
            extensions.append("""
                // MARK: - \(machineT)<\(origin.name.split(separator: ".").map { typeName(from: String($0)) }.joined(separator: "."))>

                extension \(machineT) where Phase == \(origin.phase) {
                \(methods.joined(separator: "\n\n"))
                }
                """)
        }
        for state in file.states {
            switch state {
            case .simple(let state) where state.kind != .final:
                add(origin(state, in: file), file.outgoing[state.name] ?? [])
            case .simple:
                break
            case .compound(let compound):
                for child in compound.children where child.kind != .final {
                    add(origin(child, of: compound, in: file), transitions(of: child, in: compound, file: file))
                }
            }
        }
        return extensions.joined(separator: "\n\n")
    }

    /// A child's own transitions, then its parent's, except for the events the child handles itself.
    private func transitions(of child: SimpleStateDecl, in compound: CompoundStateDecl, file: EmitPlan) -> [TransitionStmt] {
        let own = compound.innerTransitions.filter {
            guard case .state(let ref) = $0.source else { return false }
            return ref.name == child.name || ref.name == "\(compound.name).\(child.name)"
        }
        let handled = Set(own.compactMap(\.eventName))
        return own + (file.outgoing[compound.name] ?? []).filter { $0.eventName.map { !handled.contains($0) } ?? true }
    }

    private func transitionMethods(_ transitions: [TransitionStmt], from origin: Origin, in file: EmitPlan) -> [String] {
        var methods: [String] = []
        var seen = Set<String>()
        for transition in transitions where transition.arrow == .standard {
            guard case .event(let event) = transition.event, seen.insert(event.name).inserted else { continue }
            let group = transitions.filter { $0.arrow == .standard && $0.eventName == event.name }
            let doc = transition.docComments.isEmpty ? nil : transition.docComments.map(\.text)
            methods.append(contentsOf: transitionMethod(
                event.name, params: event.params, group: group, from: origin, doc: doc, in: file))
        }
        for transition in transitions where transition.isInPlaceHandler {
            guard case .event(let event) = transition.event, seen.insert(event.name).inserted else { continue }
            let calls = (transition.action?.actions ?? []).map { action in
                "        await \(file.actionProperty(action))(\(file.contextType == nil ? "" : "_context"))"
            }
            methods.append("""
                    /// Handles `\(event.name)` in-place; machine remains in `\(origin.name)`.
                    public borrowing func \(event.name)(\(parameterList(event.params))) async {
                \(calls.joined(separator: "\n"))
                    }
                """)
        }
        let always = transitions.filter { $0.event == .always }
        if !always.isEmpty {
            methods.append(contentsOf: transitionMethod(
                "autoTransition", params: [], group: always.filter { $0.arrow == .standard }, from: origin,
                doc: ["Evaluates the `always` transitions of `\(origin.name)`. Call it after entering this phase."],
                inPlace: always.filter { $0.arrow == .`internal` }.flatMap { $0.action?.actions ?? [] }, in: file))
        }
        if file.timerStateNames.contains(origin.name) {
            methods.append(contentsOf: timerMethods(transitions, from: origin, in: file))
        }
        return methods
    }

    /// One consuming method. Without guards it returns the next phase; with guards, the combined state, and it stays
    /// in the current phase when no guard matches.
    private func transitionMethod(
        _ name: String, params: [Parameter], group: [TransitionStmt], from origin: Origin, doc: [String]?,
        inPlace: [String] = [], in file: EmitPlan
    ) -> [String] {
        let moves = group.compactMap { transition -> (TransitionStmt, Move)? in
            guard let destination = transition.destination else { return nil }
            return (transition, Move(
                destination: destination.name, closure: file.transitionPropName(for: transition), params: params,
                actions: transition.action?.actions ?? [], fork: transition.fork))
        }
        let list = parameterList(signature(moves.map(\.1), params: params, from: origin, in: file))

        if let (transition, first) = moves.first, transition.guard == nil {
            guard let body = move(first, from: origin, indent: 8, in: file) else { return [] }
            let doc = doc ?? ["Transitions from `\(origin.name)` to `\(first.destination)`."]
            return ["""
                \(doc.map { "    /// \($0)" }.joined(separator: "\n"))
                    public consuming func \(name)(\(list)) async throws -> \(machineType(body.destination, in: file)) {
                \((body.statements + ["        return \(body.machine)"]).joined(separator: "\n"))
                    }
                """]
        }

        let context = file.contextType == nil ? "" : "_context"
        var lines: [String] = []
        var hasElse = false
        for (transition, next) in moves where !hasElse {
            let isElse = transition.guard == nil || transition.guard == .else
            guard let body = move(next, from: origin, indent: isElse ? 8 : 12, in: file) else { continue }
            let pad = isElse ? "        " : "            "
            let statements = body.statements + ["\(pad)return \(body.destination.wrap(body.machine))"]
            switch transition.guard {
            case .named(let guardName):
                lines.append("        if await \(file.guardProperty(guardName))(\(context)) {")
            case .negated(let guardName):
                lines.append("        if !(await \(file.guardProperty(guardName))(\(context))) {")
            case .else, nil:
                hasElse = true
            }
            lines.append(contentsOf: statements)
            if !isElse { lines.append("        }") }
        }
        if !hasElse {
            lines.append(contentsOf: inPlace.map { "        await \(file.actionProperty($0))(\(context))" })
            lines.append("        return \(origin.wrap("self"))")
        }
        let summary = doc ?? ["Handles `\(name)`; switch over the result to see which guard matched."]
        let stays = hasElse ? [] : ["Stays in `\(origin.name)` when no guard matches."]
        return ["""
            \((summary + stays).map { "    /// \($0)" }.joined(separator: "\n"))
                public consuming func \(name)(\(list)) async throws -> \(stateEnumTypeName(for: file.machineName)) {
            \(lines.joined(separator: "\n"))
                }
            """]
    }

    // MARK: - Timers (US-5.10)

    private func timerMethods(_ transitions: [TransitionStmt], from origin: Origin, in file: EmitPlan) -> [String] {
        var methods: [String] = []
        var seen = Set<String>()
        for transition in transitions where transition.arrow == .standard {
            guard case .timer(let timer) = transition.event, let destination = transition.destination?.name,
                seen.insert(destination).inserted
            else { continue }
            if methods.isEmpty {
                let seconds = timer.duration.seconds
                let literal = seconds == seconds.rounded() ? "\(Int(seconds))" : "\(seconds)"
                methods.append("""
                        /// Starts the \(literal)-second timer of `\(origin.name)`. Call it after entering this phase.
                        ///
                        /// `onFire` runs when the time is up: whoever owns the machine then performs the timed
                        /// transition. Keep the machine this returns: leaving the phase or dropping the machine cancels
                        /// the timer.
                        public consuming func startTimer(
                            onFire: @escaping @Sendable () async -> Void
                        ) -> \(machineType(origin, in: file)) {
                            _timer = \(timerTypeName(for: file))(after: .seconds(\(literal)), onFire: onFire)
                            return self
                        }
                    """)
            }
            let timed = Move(
                destination: destination, closure: "_timerTo\(typeName(from: destination))",
                actions: transition.action?.actions ?? [], fork: transition.fork)
            guard let body = move(timed, from: origin, indent: 8, in: file) else { continue }
            let list = parameterList(signature([timed], params: [], from: origin, in: file))
            methods.append("""
                    /// Performs the timed transition `\(origin.name) → \(destination)`, once `startTimer(onFire:)` fired.
                    public consuming func to\(typeName(from: destination))(\(list)) async throws -> \(machineType(body.destination, in: file)) {
                \((body.statements + ["        return \(body.machine)"]).joined(separator: "\n"))
                    }
                """)
        }
        return methods
    }

    func timerTypeName(for file: EmitPlan) -> String { "_\(typeName(from: file.machineName))Timer" }

    /// The object that owns a phase's timer. It is a class because a sub-machine is moved out of its parent, which
    /// Swift does not allow for a struct with a `deinit`.
    func timerType(for file: EmitPlan) -> String {
        """
        /// Runs `onFire` after a delay, unless it is cancelled or released first.
        fileprivate final class \(timerTypeName(for: file)): Sendable {
            private let delay: Task<Void, Never>

            init(after duration: Duration, onFire: @escaping @Sendable () async -> Void) {
                delay = Task {
                    do { try await Task.sleep(for: duration) } catch { return }
                    // In a task of its own: `onFire` often leaves the phase, and that must not cancel the rest of it.
                    Task { await onFire() }
                }
            }

            func cancel() { delay.cancel() }

            deinit { delay.cancel() }
        }

        """
    }

    // MARK: - Combined state: events

    /// Every phase a combined state can hold, with the pattern that matches it.
    private func erasedOrigins(in file: EmitPlan) -> [(state: StateDecl, children: [(SimpleStateDecl, Origin)])] {
        file.states.map { state in
            switch state {
            case .simple(let simple): (state, [(simple, origin(simple, receiver: "m.", in: file))])
            case .compound(let compound):
                (state, compound.children.map { ($0, origin($0, of: compound, receiver: "m.", in: file)) })
            }
        }
    }

    /// A consuming switch over every phase. `body` returns the statements of a phase, or nil to keep it as it is.
    private func erasedSwitch(in file: EmitPlan, _ body: (StateDecl, SimpleStateDecl, Origin) -> [String]?) -> String {
        erasedOrigins(in: file).map { state, children in
            let caseName = stateCaseName(for: state.name)
            func arm(_ child: SimpleStateDecl, _ origin: Origin, pattern: String, pad: String) -> String {
                let statements = body(state, child, origin) ?? ["return \(origin.wrap("m"))"]
                return "\(pad)case .\(pattern)(let m):\n" + statements.map { "\(pad)    \($0)" }.joined(separator: "\n")
            }
            if case .simple = state, let (child, origin) = children.first {
                return arm(child, origin, pattern: caseName, pad: "        ")
            }
            let arms = children.map { arm($0, $1, pattern: stateCaseName(for: $0.name), pad: "            ") }
            return """
                        case .\(caseName)(let inner):
                            switch consume inner {
                \(arms.joined(separator: "\n"))
                            }
                """
        }.joined(separator: "\n")
    }

    /// One method per event on the combined state: it moves the phases that handle the event and keeps the others.
    func emitStateEnumEvents(for file: EmitPlan) -> String {
        struct Event: Hashable { let name: String; let types: [String] }
        var events: [EventDecl] = []
        var seen = Set<Event>()
        for transition in file.transitionStmts + file.compoundStates.flatMap(\.innerTransitions)
        where transition.arrow == .standard {
            guard case .event(let event) = transition.event else { continue }
            let key = Event(name: event.name, types: event.params.map { "\($0.label): \($0.typeExpr)" })
            if seen.insert(key).inserted { events.append(event) }
        }

        let sent = events.map { event -> String in
            var list = event.params
            let arms = erasedSwitch(in: file) { state, child, origin in
                let handlers = candidates(state, child, in: file).filter {
                    guard case .event(let other) = $0.event else { return false }
                    return other == event
                }
                let group = handlers.filter { $0.arrow == .standard }
                guard let first = group.first, let destination = first.destination,
                    let dest = self.destination(destination.name, in: file)
                else {
                    guard handlers.contains(where: \.isInPlaceHandler) else { return nil }
                    let arguments = event.params.map { "\($0.label): \($0.label)" }.joined(separator: ", ")
                    return ["await m.\(event.name)(\(arguments))", "return \(origin.wrap("m"))"]
                }
                let moves = group.compactMap { $0.destination.map { Move(destination: $0.name, params: event.params) } }
                let params = signature(moves, params: event.params, from: origin, in: file)
                for param in params where !list.contains(where: { $0.label == param.label }) { list.append(param) }
                let call = "try await m.\(event.name)(\(params.map { "\($0.label): \($0.label)" }.joined(separator: ", ")))"
                return ["return \(first.guard == nil ? dest.wrap(call) : call)"]
            }
            return """
                    /// Sends `\(event.name)`. Phases that do not handle it are returned unchanged.
                    public consuming func \(event.name)(\(parameterList(list))) async throws -> \(stateEnumTypeName(for: file.machineName)) {
                        switch consume self {
                \(arms)
                        }
                    }
                """
        }
        return (sent + inPlaceEvents(except: events, in: file) + automaticMoves(in: file)).joined(separator: "\n\n")
    }

    /// The transitions that the methods of a phase are generated from. A final phase has none.
    private func candidates(_ state: StateDecl, _ child: SimpleStateDecl, in file: EmitPlan) -> [TransitionStmt] {
        guard child.kind != .final else { return [] }
        if case .compound(let compound) = state { return transitions(of: child, in: compound, file: file) }
        return file.outgoing[child.name] ?? []
    }

    /// Events that no phase answers with a transition, only with `-*> event / action`.
    private func inPlaceEvents(except sent: [EventDecl], in file: EmitPlan) -> [String] {
        var events: [EventDecl] = []
        for transition in file.transitionStmts + file.compoundStates.flatMap(\.innerTransitions)
        where transition.isInPlaceHandler {
            guard case .event(let event) = transition.event, !sent.contains(event), !events.contains(event) else { continue }
            events.append(event)
        }
        return events.map { event in
            let arguments = event.params.map { "\($0.label): \($0.label)" }.joined(separator: ", ")
            func arms(_ children: [(SimpleStateDecl, Origin)], of state: StateDecl, pad: String) -> String? {
                let handling = children.filter { child, _ in
                    // The phase's own method is generated from the first transition with this name.
                    candidates(state, child, in: file).first { $0.eventName == event.name }.map {
                        $0.isInPlaceHandler && $0.event == .event(event)
                    } ?? false
                }
                guard !handling.isEmpty else { return nil }
                let cases = handling.map { child, _ in
                    "\(pad)case .\(stateCaseName(for: child.name))(let m): await m.\(event.name)(\(arguments))"
                }
                return (cases + (handling.count == children.count ? [] : ["\(pad)default: break"])).joined(separator: "\n")
            }
            let origins = erasedOrigins(in: file)
            var cases = origins.compactMap { state, children -> String? in
                if case .simple = state {
                    return arms(children, of: state, pad: "        ")
                }
                return arms(children, of: state, pad: "            ").map {
                    """
                            case .\(stateCaseName(for: state.name))(let inner):
                                switch inner {
                    \($0)
                                }
                    """
                }
            }
            if cases.count < origins.count { cases.append("        default: break") }
            return """
                    /// Sends `\(event.name)`, which never changes the phase. Phases that do not handle it ignore it.
                    public borrowing func \(event.name)(\(parameterList(event.params))) async {
                        switch self {
                \(cases.joined(separator: "\n"))
                        }
                    }
                """
        }
    }

    /// `autoTransition()`, `startTimer(onFire:)` and the timed transitions, for whichever phase the machine is in.
    private func automaticMoves(in file: EmitPlan) -> [String] {
        let all = file.transitionStmts + file.compoundStates.flatMap(\.innerTransitions)
        let enumName = stateEnumTypeName(for: file.machineName)
        var methods: [String] = []

        if all.contains(where: { $0.event == .always }) {
            var list: [Parameter] = []
            let arms = erasedSwitch(in: file) { state, child, origin in
                let always = candidates(state, child, in: file).filter { $0.event == .always }
                guard !always.isEmpty else { return nil }
                let group = always.filter { $0.arrow == .standard && $0.destination != nil }
                let moves = group.compactMap { $0.destination.map { Move(destination: $0.name) } }
                let params = signature(moves, params: [], from: origin, in: file)
                for param in params where !list.contains(where: { $0.label == param.label }) { list.append(param) }
                let call = "try await m.autoTransition(\(params.map { "\($0.label): \($0.label)" }.joined(separator: ", ")))"
                guard let first = group.first, first.guard == nil, let name = first.destination?.name,
                    let dest = destination(name, in: file)
                else { return ["return \(call)"] }
                return ["return \(dest.wrap(call))"]
            }
            methods.append("""
                    /// Evaluates the `always` transitions of the current phase. A phase without any is returned unchanged.
                    public consuming func autoTransition(\(parameterList(list))) async throws -> \(enumName) {
                        switch consume self {
                \(arms)
                        }
                    }
                """)
        }

        /// Where the timers of a phase lead, as `timerMethods` names them.
        func timed(_ state: StateDecl, _ child: SimpleStateDecl, _ origin: Origin) -> [String] {
            guard file.timerStateNames.contains(origin.name) else { return [] }
            return candidates(state, child, in: file).compactMap { transition in
                guard transition.arrow == .standard, case .timer = transition.event else { return nil }
                return transition.destination?.name
            }
        }
        var destinations: [String] = []
        for (state, children) in erasedOrigins(in: file) {
            for (child, origin) in children {
                for name in timed(state, child, origin) where !destinations.contains(name) { destinations.append(name) }
            }
        }
        guard !destinations.isEmpty else { return methods }

        let starts = erasedSwitch(in: file) { state, child, origin in
            timed(state, child, origin).isEmpty ? nil : ["return \(origin.wrap("m.startTimer(onFire: onFire)"))"]
        }
        methods.append("""
                /// Starts the timer of the current phase. A phase without one is returned unchanged.
                public consuming func startTimer(
                    onFire: @escaping @Sendable () async -> Void
                ) -> \(enumName) {
                    switch consume self {
            \(starts)
                    }
                }
            """)
        for name in destinations {
            var list: [Parameter] = []
            let method = "to\(typeName(from: name))"
            let arms = erasedSwitch(in: file) { state, child, origin in
                guard timed(state, child, origin).contains(name), let dest = destination(name, in: file) else { return nil }
                let params = signature([Move(destination: name)], params: [], from: origin, in: file)
                for param in params where !list.contains(where: { $0.label == param.label }) { list.append(param) }
                let arguments = params.map { "\($0.label): \($0.label)" }.joined(separator: ", ")
                return ["return \(dest.wrap("try await m.\(method)(\(arguments))"))"]
            }
            methods.append("""
                    /// Performs the timed transition to `\(name)`. Phases without it are returned unchanged.
                    public consuming func \(method)(\(parameterList(list))) async throws -> \(enumName) {
                        switch consume self {
                \(arms)
                        }
                    }
                """)
        }
        return methods
    }

    // MARK: - Combined state: `@on` reactions (US-5.11)

    func emitReactiveExtension(for file: EmitPlan) -> String {
        var order: [String] = []
        var groups: [String: [ReactiveStmt]] = [:]
        for reaction in file.reactiveStmts {
            guard case .machine(let machine) = reaction.source.target else { continue }
            let state =
                switch reaction.source.state {
                case .named(let name): typeName(from: name)
                case .`init`: "Init"
                case .final: "Final"
                case .any: "Any"
                }
            let method = "on\(typeName(from: machine))\(state)"
            if groups[method] == nil { order.append(method) }
            groups[method, default: []].append(reaction)
        }
        guard !order.isEmpty else { return "" }

        let methods = order.map { method -> String in
            let reactions = groups[method] ?? []
            func reaction(in state: StateDecl, _ child: SimpleStateDecl) -> ReactiveStmt? {
                guard child.kind != .final else { return nil }
                return reactions.first { $0.ownState == state.name || $0.ownState == child.name }
                    ?? reactions.first { $0.ownState == nil }
            }
            func actionCalls(_ reaction: ReactiveStmt) -> [String] {
                (reaction.action?.actions ?? []).map {
                    "await m.\(file.actionProperty($0))(\(file.contextType == nil ? "" : "m._context"))"
                }
            }

            if reactions.allSatisfy({ $0.arrow == .`internal` }) {
                let arms = file.simpleStates.compactMap { state -> String? in
                    guard let reaction = reaction(in: .simple(state), state) else { return nil }
                    let calls = actionCalls(reaction)
                    guard !calls.isEmpty else { return nil }
                    return "        case .\(stateCaseName(for: state.name))(let m): \(calls.joined(separator: "; "))"
                }
                let covered = arms.count == file.states.count
                return """
                        public borrowing func \(method)() async {
                            switch self {
                    \((arms + (covered ? [] : ["        default: break"])).joined(separator: "\n"))
                            }
                        }
                    """
            }

            var list: [Parameter] = []
            let arms = erasedSwitch(in: file) { state, child, origin in
                guard let reaction = reaction(in: state, child) else { return nil }
                guard reaction.arrow == .standard, let destination = reaction.destination?.name else {
                    return actionCalls(reaction) + ["return \(origin.wrap("m"))"]
                }
                let next = Move(destination: destination, params: [], actions: reaction.action?.actions ?? [])
                for param in signature([next], params: [], from: origin, in: file)
                where !list.contains(where: { $0.label == param.label }) {
                    list.append(param)
                }
                guard let body = move(next, from: origin, indent: 0, in: file) else { return nil }
                return body.statements + ["return \(body.destination.wrap(body.machine))"]
            }
            return """
                    public consuming func \(method)(\(parameterList(list))) async -> \(stateEnumTypeName(for: file.machineName)) {
                        switch consume self {
                \(arms)
                        }
                    }
                """
        }
        return """
            extension \(stateEnumTypeName(for: file.machineName)) {
            \(methods.joined(separator: "\n\n"))
            }
            """
    }
}

extension TransitionStmt {
    /// The event's name, or nil for a timer or `always`.
    var eventName: String? {
        guard case .event(let event) = event else { return nil }
        return event.name
    }
}
