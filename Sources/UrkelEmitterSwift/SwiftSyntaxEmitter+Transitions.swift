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
        let isFinal: Bool
        /// The data this phase carries.
        let params: [Parameter]
        /// How generated code reads the machine's stored properties: empty inside a method, `machine.` in the state enum.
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
            parent: nil, isFinal: state.kind == .final, params: state.params, receiver: receiver, wrap: { ".\(caseName)(\($0))" })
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
            parent: compound.name, isFinal: child.kind == .final, params: child.params, receiver: receiver,
            wrap: { ".\(caseName)(\(inner).\(childCase)(\($0)))" })
    }

    // MARK: - Destinations

    /// A destination resolved to one phase: a compound state is entered through its initial child.
    func destination(_ name: String, in file: EmitPlan) -> Origin? {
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

    func machineType(_ phase: Origin, in file: EmitPlan) -> String {
        "\(machineTypeName(for: file.machineName))<\(phase.phase)>"
    }

    // MARK: - One move

    /// What one transition does, whatever triggered it.
    struct Move {
        let destination: String
        /// The effect the user supplies. Reactions have none.
        var effect: String?
        var params: [Parameter] = []
        var actions: [String] = []
        var fork: ForkClause?
        /// Data of the destination that the machine remembered, in scope under its own name.
        var restored: [Parameter] = []
    }

    /// Destination data that neither the event nor the source phase provides. The method takes it as extra parameters,
    /// so a phase never starts without its data.
    func missingParams(_ move: Move, from origin: Origin, in file: EmitPlan) -> [Parameter] {
        let (property, moves) = resolved(move, from: origin, in: file)
        if property != nil {
            return moves.reduce(into: []) { result, next in
                for param in missingParams(next.move, from: origin, in: file) where !result.contains(param) { result.append(param) }
            }
        }
        return moves.flatMap { destination($0.move.destination, in: file)?.params ?? [] }.filter { param in
            !move.params.contains { $0.label == param.label } && !move.restored.contains(param)
                && !origin.params.contains { $0.label == param.label && $0.typeExpr == param.typeExpr }
        }
    }

    func signature(_ moves: [Move], params: [Parameter], from origin: Origin, in file: EmitPlan) -> [Parameter] {
        moves.reduce(into: params) { result, move in
            for param in missingParams(move, from: origin, in: file)
            where !result.contains(where: { $0.label == param.label }) {
                result.append(param)
            }
        }
    }

    // MARK: - History (US-1.11)

    func historyTypeName(_ compound: CompoundStateDecl, in file: EmitPlan) -> String {
        "\(typeName(from: file.machineName))\(typeName(from: compound.name))History"
    }

    func historyProperty(_ compound: CompoundStateDecl) -> String { "\(UrkelAST.stateCaseName(for: compound.name))History" }

    /// The value before the first visit: the initial child.
    func initialHistory(_ compound: CompoundStateDecl) -> String {
        let child = compound.children.first { $0.kind == .`init` } ?? compound.children.first
        return ".\(stateCaseName(for: child?.name ?? ""))"
    }

    /// The moves that `move` stands for. `-> Active.History` from outside `Active` is one per child, chosen at run time by
    /// `property`; from a child, it comes back to that child.
    private func resolved(_ move: Move, from origin: Origin, in file: EmitPlan)
        -> (property: String?, moves: [(child: String, move: Move)])
    {
        guard let compound = file.historyStates.first(where: { move.destination == "\($0.name).History" }) else {
            return (nil, [("", move)])
        }
        func entering(_ name: String, restored: [Parameter] = []) -> Move {
            Move(
                destination: name, effect: move.effect, params: move.params, actions: move.actions, fork: move.fork,
                restored: restored)
        }
        if origin.parent == compound.name { return (nil, [("", entering(origin.name))]) }
        return (historyProperty(compound), compound.children.map { child in
            let data = ownData(of: child, in: compound)
            // The event's own value wins over the remembered one.
            let isReplaced = data.map { param in move.params.contains { $0.label == param.label } }
            let bindings = zip(data, isReplaced).map { $1 ? "_" : "let \($0.label)" }.joined(separator: ", ")
            return (
                "\(stateCaseName(for: child.name))\(isReplaced.contains(false) ? "(\(bindings))" : "")",
                entering("\(compound.name).\(child.name)", restored: zip(data, isReplaced).filter { !$1 }.map(\.0)))
        })
    }

    /// What a child carries besides the data of its parent.
    func ownData(of child: SimpleStateDecl, in compound: CompoundStateDecl) -> [Parameter] {
        child.params.filter { !compound.params.contains($0) }
    }

    func historyCase(_ child: SimpleStateDecl, of compound: CompoundStateDecl) -> String {
        let data = ownData(of: child, in: compound)
        return "    case \(stateCaseName(for: child.name))\(data.isEmpty ? "" : "(\(parameterList(data)))")"
    }

    func historyConformances(_ compound: CompoundStateDecl, in file: EmitPlan) -> String {
        guard file.hasSnapshot else { return "Sendable" }
        let hasData = compound.children.contains { !ownData(of: $0, in: compound).isEmpty }
        return hasData ? "Codable, Equatable, Sendable" : "String, Codable, Sendable"
    }

    /// The phase that `move` enters, or nil when only the machine knows.
    private func knownDestination(_ move: Move, from origin: Origin, in file: EmitPlan) -> Origin? {
        let (property, moves) = resolved(move, from: origin, in: file)
        return property == nil ? moves.first.flatMap { destination($0.move.destination, in: file) } : nil
    }

    /// The lines that perform `move` and end with `finish`, which receives the new machine as a combined state.
    private func performing(
        _ next: Move, from origin: Origin, indent: Int, in file: EmitPlan, finish: (String) -> String
    ) -> [String] {
        let pad = String(repeating: " ", count: indent)
        func lines(_ next: Move, indent: Int) -> [String] {
            guard let body = move(next, from: origin, indent: indent, in: file) else { return [] }
            return body.statements
                + ["\(String(repeating: " ", count: indent))\(finish(body.destination.wrap(body.machine)))"]
        }
        let (property, moves) = resolved(next, from: origin, in: file)
        guard let property else { return moves.flatMap { lines($0.move, indent: indent) } }
        return ["\(pad)switch \(origin.receiver)_\(property) {"]
            + moves.flatMap { ["\(pad)case .\($0.child):"] + lines($0.move, indent: indent + 4) }
            + ["\(pad)}"]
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
        where !missing.contains(param.label) && !move.restored.contains(param) && !move.params.contains(where: { $0.label == param.label }) {
            lines.append("\(pad)let \(param.label) = \(origin.dataReceiver)\(param.label)")
        }
        // First, because it may throw: then nothing has happened, and the timer still runs.
        if let effect = move.effect {
            let arguments = ((hasContext ? ["\(this)_context"] : []) + move.params.map(\.label)).joined(separator: ", ")
            lines.append("\(pad)\(hasContext ? "let _next = " : "")try await \(this)_effects.\(effect)(\(arguments))")
        }
        if let own = origin.hookNames.last, file.timerStateNames.contains(own) {
            lines.append("\(pad)\(this)_timer?.cancel()")
        }
        if let parent = origin.parent, !staysInParent, file.timerStateNames.contains(parent) {
            lines.append("\(pad)\(this)_\(timerName(of: parent))?.cancel()")
        }
        if let own = origin.hookNames.last, file.outputStateNames.contains(own) {
            lines.append("\(pad)\(this)_outputs?.finish()")
        }
        if let parent = origin.parent, !staysInParent, file.outputStateNames.contains(parent) {
            lines.append("\(pad)\(this)_\(outputsName(of: parent))?.finish()")
        }
        if file.hasMachineOutputs, dest.isFinal { lines.append("\(pad)\(this)\(machineOutputsProperty)?.finish()") }
        for action in exited.flatMap({ file.exitActions[$0] ?? [] }) {
            lines.append("\(pad)\(actionCall(action, context: hasContext ? "\(this)_context" : nil, receiver: this, in: file))")
        }
        if let fork = move.fork {
            let machine = typeName(from: fork.machine)
            lines.append(
                "\(pad)let \(subMachineProperty(fork.machine)) = \(subMachineTypeName(fork.machine, in: file))(\(this)_make\(machine)())")
        }
        let context = hasContext ? (move.effect == nil ? "\(this)_context" : "_next") : nil
        for action in move.actions + entered.flatMap({ file.entryActions[$0] ?? [] }) {
            lines.append("\(pad)\(actionCall(action, context: context, receiver: this, in: file))")
        }

        var arguments = constructionArguments(
            context: context, origin: origin, destination: dest, forked: move.fork?.machine, receiver: this, in: file)
        // The parent's timer runs on while the machine moves inside it.
        if let parent = origin.parent, staysInParent, file.timerStateNames.contains(parent) {
            arguments.append("_\(timerName(of: parent)): \(this)_\(timerName(of: parent))")
        }
        arguments += outputArguments(entering: dest, from: this, stayingInParent: staysInParent, in: file)
        let machine = """
            \(machineType(dest, in: file))(
            \(arguments.map { "\(pad)    \($0)" }.joined(separator: ",\n"))
            \(pad))
            """
        return (lines, dest, machine)
    }

    private func actionCall(_ name: String, context: String?, receiver: String, in file: EmitPlan) -> String {
        let action = file.action(name)
        let arguments = [context].compactMap { $0 } + action.params.map(\.label)
        return "await \(receiver)_effects.\(action.name)(\(arguments.joined(separator: ", ")))"
    }

    private func constructionArguments(
        context: String?, origin: Origin, destination: Origin, forked: String?, receiver: String, in file: EmitPlan
    ) -> [String] {
        var arguments: [String] = []
        if let context { arguments.append("_context: \(context)") }
        if !file.statesWithData.isEmpty {
            arguments.append("_stateData: \(stateDataValue(destination.name, params: destination.params))")
        }
        for compound in file.historyStates {
            let property = "_\(historyProperty(compound))"
            guard let child = compound.children.first(where: { origin.name == "\(compound.name).\($0.name)" }) else {
                arguments.append("\(property): \(receiver)\(property)")
                continue
            }
            let data = ownData(of: child, in: compound).map { "\(argument($0)): \(origin.dataReceiver)\($0.label)" }
            arguments.append(
                "\(property): .\(stateCaseName(for: child.name))\(data.isEmpty ? "" : "(\(data.joined(separator: ", ")))")")
        }
        arguments.append("_effects: \(receiver)_effects")
        for machine in file.subMachineImports.map(\.name) {
            let property = subMachineProperty(machine)
            arguments.append("\(property): \(forked == machine ? "" : receiver)\(property)")
            arguments.append("_make\(typeName(from: machine)): \(receiver)_make\(typeName(from: machine))")
        }
        return arguments
    }

    /// `.loaded(data: data)`, or `.none` for a state without data.
    func stateDataValue(_ state: String, params: [Parameter]) -> String {
        guard !params.isEmpty else { return ".none" }
        return ".\(stateDataCaseName(for: state))(\(params.map { "\(argument($0)): \($0.label)" }.joined(separator: ", ")))"
    }

    func parameterList(_ params: [Parameter]) -> String {
        params.map { "\(argument($0)): \($0.typeExpr)" }.joined(separator: ", ")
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
    func transitions(of child: SimpleStateDecl, in compound: CompoundStateDecl, file: EmitPlan) -> [TransitionStmt] {
        let own = compound.innerTransitions.filter {
            guard case .state(let ref) = $0.source else { return false }
            return ref.name == child.name
        }
        let handled = Set(own.compactMap(\.eventName))
        return own + (file.outgoing[compound.name] ?? []).filter { $0.eventName.map { !handled.contains($0) } ?? true }
    }

    private func transitionMethods(_ transitions: [TransitionStmt], from origin: Origin, in file: EmitPlan) -> [String] {
        var methods: [String] = []
        // Events with the same name and another payload are overloads.
        var seen: [EventDecl] = []
        for transition in transitions where transition.arrow == .standard {
            guard case .event(let event) = transition.event, !seen.contains(event) else { continue }
            seen.append(event)
            let group = transitions.filter { $0.arrow == .standard && $0.event == transition.event }
            let doc = transition.docComments.isEmpty ? nil : transition.docComments.map(\.text)
            methods.append(contentsOf: transitionMethod(
                event.name, params: event.params, group: group, from: origin, doc: doc, in: file))
        }
        for transition in transitions where transition.isInPlaceHandler {
            guard case .event(let event) = transition.event, !seen.contains(event) else { continue }
            seen.append(event)
            let calls = (transition.action?.actions ?? []).map { action in
                "        \(actionCall(action, context: file.contextType.map { _ in "_context" }, receiver: "", in: file))"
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
        methods.append(contentsOf: timerMethods(transitions, from: origin, in: file))
        methods.append(contentsOf: outputMethods(transitions, from: origin, in: file))
        return methods
    }

    /// The transitions that are tried: none after the first one without a guard, or with `[else]`.
    private static func reachable(_ group: [TransitionStmt]) -> ArraySlice<TransitionStmt> {
        group.firstIndex { $0.guard == nil || $0.guard == .else }.map { group[...$0] } ?? group[...]
    }

    /// One consuming method. Without guards it returns the next phase; with guards, the combined state, and it stays
    /// in the current phase when no guard matches.
    private func transitionMethod(
        _ name: String, params: [Parameter], group: [TransitionStmt], from origin: Origin, doc: [String]?,
        inPlace: [String] = [], in file: EmitPlan
    ) -> [String] {
        let moves = Self.reachable(group).compactMap { transition -> (TransitionStmt, Move)? in
            guard let destination = transition.destination else { return nil }
            return (transition, Move(
                destination: destination.name, effect: file.effectName(for: transition), params: params,
                actions: transition.action?.actions ?? [], fork: transition.fork))
        }
        let list = parameterList(signature(moves.map(\.1), params: params, from: origin, in: file))

        if let (transition, first) = moves.first, transition.guard == nil,
            knownDestination(first, from: origin, in: file) != nil
        {
            guard let first = resolved(first, from: origin, in: file).moves.first?.move,
                let body = move(first, from: origin, indent: 8, in: file)
            else { return [] }
            let doc = doc ?? ["Transitions from `\(origin.name)` to `\(first.destination)`."]
            return ["""
                \(doc.map { "    /// \($0)" }.joined(separator: "\n"))
                    public consuming func \(name)(\(list)) async throws -> \(machineType(body.destination, in: file)) {
                \((body.statements + ["        return \(body.machine)"]).joined(separator: "\n"))
                    }
                """]
        }

        func check(_ name: String) -> String {
            let condition = file.guard(name)
            let arguments = (file.contextType == nil ? [] : ["_context"]) + condition.params.map(\.label)
            return "await _effects.\(condition.name)(\(arguments.joined(separator: ", ")))"
        }
        var lines: [String] = []
        var hasElse = false
        for (transition, next) in moves where !hasElse {
            let isElse = transition.guard == nil || transition.guard == .else
            let statements = performing(next, from: origin, indent: isElse ? 8 : 12, in: file) { "return \($0)" }
            guard !statements.isEmpty else { continue }
            switch transition.guard {
            case .named(let guardName):
                lines.append("        if \(check(guardName)) {")
            case .negated(let guardName):
                lines.append("        if !(\(check(guardName))) {")
            case .else, nil:
                hasElse = true
            }
            lines.append(contentsOf: statements)
            if !isElse { lines.append("        }") }
        }
        if !hasElse {
            lines.append(contentsOf: inPlace.map {
                "        \(actionCall($0, context: file.contextType.map { _ in "_context" }, receiver: "", in: file))"
            })
            lines.append("        return \(origin.wrap("self"))")
        }
        let isGuarded = moves.contains { $0.0.guard != nil }
        let summary = doc ?? [isGuarded
            ? "Handles `\(name)`; switch over the result to see which guard matched."
            : "Transitions from `\(origin.name)` to `\(moves.first?.1.destination ?? "")`: the nested state that was left last."]
        let stays = hasElse ? [] : ["Stays in `\(origin.name)` when no guard matches."]
        return ["""
            \((summary + stays).map { "    /// \($0)" }.joined(separator: "\n"))
                public consuming func \(name)(\(list)) async throws -> \(stateEnumTypeName(for: file.machineName)) {
            \(lines.joined(separator: "\n"))
                }
            """]
    }

    // MARK: - Timers (US-5.10)

    /// A timer that runs in a phase: its own, or the one of the compound state around it.
    private struct PhaseTimer {
        /// The state that the timer belongs to.
        let owner: String
        /// `timer`, or `activeTimer` for the one of `Active`.
        let name: String
        let duration: Duration
        /// What moves the machine once the time is up: `toIdle()`, or `timerFired()` when guards choose.
        let moves: [(method: String, group: [TransitionStmt])]

        var start: String { "start\(typeName(from: name))" }
    }

    /// `activeTimer`, for the compound state `Active`.
    func timerName(of compound: String) -> String { "\(UrkelAST.stateCaseName(for: compound))Timer" }

    private func timers(_ transitions: [TransitionStmt], of origin: Origin, in file: EmitPlan) -> [PhaseTimer] {
        guard !file.timerStateNames.isEmpty else { return [] }
        func timer(owner: String, name: String, _ isOwned: (String) -> Bool) -> PhaseTimer? {
            let timed = transitions.filter {
                guard case .timer = $0.event, $0.arrow == .standard, $0.destination != nil, case .state(let ref) = $0.source
                else { return false }
                return isOwned(ref.name)
            }
            guard let first = timed.first, case .timer(let timer) = first.event else { return nil }
            let moves = first.guard == nil
                ? [(method: "to\(typeName(from: first.destination?.name ?? ""))", group: [first])]
                : [(method: "\(name)Fired", group: timed)]
            return PhaseTimer(owner: owner, name: name, duration: timer.duration, moves: moves)
        }
        let own = timer(owner: origin.name, name: "timer") { $0 != origin.parent }
        let parents = origin.parent.flatMap { parent in
            timer(owner: parent, name: timerName(of: parent)) { $0 == parent }
        }
        return [own, parents].compactMap { $0 }
    }

    private func timerMethods(_ transitions: [TransitionStmt], from origin: Origin, in file: EmitPlan) -> [String] {
        var methods: [String] = []
        var seen = Set<String>()
        for timer in timers(transitions, of: origin, in: file) {
            let seconds = timer.duration.seconds
            let literal = seconds == seconds.rounded() ? "\(Int(seconds))" : "\(seconds)"
            methods.append("""
                    /// Starts the \(literal)-second timer of `\(timer.owner)`. Call it after entering \(timer.owner == origin.name ? "this phase" : "`\(timer.owner)`").
                    ///
                    /// `onFire` runs when the time is up: whoever owns the machine then performs the timed
                    /// transition. Keep the machine this returns: leaving \(timer.owner == origin.name ? "the phase" : "`\(timer.owner)`") or dropping the machine cancels
                    /// the timer.
                    public consuming func \(timer.start)(
                        onFire: @escaping @Sendable () async -> Void
                    ) -> \(machineType(origin, in: file)) {
                        _\(timer.name) = \(timerTypeName(for: file))(after: .seconds(\(literal)), onFire: onFire)
                        return self
                    }
                """)
            for move in timer.moves where seen.insert(move.method).inserted {
                let doc = move.group.count == 1 && move.group.first?.guard == nil
                    ? "Performs the timed transition `\(timer.owner) → \(move.group.first?.destination?.name ?? "")`, once `\(timer.start)(onFire:)` fired."
                    : "Performs the timed transition of `\(timer.owner)` that the guards choose, once `\(timer.start)(onFire:)` fired."
                methods.append(contentsOf: transitionMethod(
                    move.method, params: [], group: move.group, from: origin, doc: [doc], in: file))
            }
        }
        return methods
    }

    func timerTypeName(for file: EmitPlan) -> String { "_\(typeName(from: file.machineName))Timer" }

    /// The object that owns a phase's timer. A machine and its duplicate share it while an event runs.
    func timerType(for file: EmitPlan) -> String {
        """
        /// Runs `onFire` after a delay, unless it is cancelled or released first.
        final class \(timerTypeName(for: file)): Sendable {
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

    /// Every phase a combined state can hold.
    func erasedOrigins(in file: EmitPlan) -> [(state: StateDecl, children: [(SimpleStateDecl, Origin)])] {
        file.states.map { state in
            switch state {
            case .simple(let simple): (state, [(simple, origin(simple, receiver: "_machine.", in: file))])
            case .compound(let compound):
                (state, compound.children.map { ($0, origin($0, of: compound, receiver: "_machine.", in: file)) })
            }
        }
    }

    /// A switch over the current phase. `body` returns the statements of a phase, or nil for one that `fallback` covers.
    func erasedSwitch(
        binding: String = "_machine", fallback: String, in file: EmitPlan, _ body: (StateDecl, SimpleStateDecl, Origin) -> [String]?
    ) -> String {
        let origins = erasedOrigins(in: file)
        func arms(_ children: [(SimpleStateDecl, Origin)], of state: StateDecl, pad: String) -> [String] {
            children.compactMap { child, origin in
                body(state, child, origin).map { statements in
                    (["\(pad)case .\(stateCaseName(for: child.name))(let \(binding)):"]
                        + statements.map { "\(pad)    \($0)" }).joined(separator: "\n")
                }
            }
        }
        var cases = origins.compactMap { state, children -> String? in
            if case .simple = state { return arms(children, of: state, pad: "        ").first }
            var inner = arms(children, of: state, pad: "            ")
            guard !inner.isEmpty else { return nil }
            if inner.count < children.count { inner.append("            default: \(fallback)") }
            return """
                        case .\(stateCaseName(for: state.name))(let _inner):
                            switch _inner {
                \(inner.joined(separator: "\n"))
                            }
                """
        }
        if cases.count < origins.count { cases.append("        default: \(fallback)") }
        return """
                    switch self {
            \(cases.joined(separator: "\n"))
                    }
            """
    }

    /// `a: a, b: b`, to pass parameters on.
    func forwarded(_ params: [Parameter]) -> String {
        params.map { "\(argument($0)): \($0.label)" }.joined(separator: ", ")
    }

    /// The transitions that the methods of a phase are generated from. A final phase has none.
    func candidates(_ state: StateDecl, _ child: SimpleStateDecl, in file: EmitPlan) -> [TransitionStmt] {
        guard child.kind != .final else { return [] }
        if case .compound(let compound) = state { return transitions(of: child, in: compound, file: file) }
        return file.outgoing[child.name] ?? []
    }

    /// The events of each method of the combined state. `Idle -> fail -> Broken` takes the `reason` that `Broken` needs, so it
    /// has the signature of `Busy -> fail(reason: String) -> Broken`: one method sends both.
    func combinedEvents(in file: EmitPlan) -> [[EventDecl]] {
        let events = file.sentEvents
        let repeated = file.repeatedEventNames
        guard !repeated.isEmpty else { return events.map { [$0] } }
        var groups: [(signature: [Parameter], events: [EventDecl])] = []
        for event in events {
            let list = repeated.contains(event.name) ? combinedParameters(of: event, in: file) : event.params
            if let index = groups.firstIndex(where: { $0.events[0].name == event.name && $0.signature == list }) {
                groups[index].events.append(event)
            } else {
                groups.append((list, [event]))
            }
        }
        return groups.map(\.events)
    }

    /// The event's own values, then the data that some phase needs besides.
    private func combinedParameters(of event: EventDecl, in file: EmitPlan) -> [Parameter] {
        var list = event.params
        for (state, children) in erasedOrigins(in: file) {
            for (child, origin) in children {
                for param in parameters(of: event, candidates(state, child, in: file), from: origin, in: file)
                where !list.contains(where: { $0.label == param.label }) {
                    list.append(param)
                }
            }
        }
        return list
    }

    /// What the method of one phase takes for `event`.
    func parameters(of event: EventDecl, _ transitions: [TransitionStmt], from origin: Origin, in file: EmitPlan) -> [Parameter] {
        let group = transitions.filter { $0.arrow == .standard && $0.event == .event(event) }
        let moves = Self.reachable(group).compactMap { transition in
            transition.destination.map { Move(destination: $0.name, params: event.params) }
        }
        return signature(moves, params: event.params, from: origin, in: file)
    }

    /// Every timer of the machine, and the moves they make, in the order of the states.
    private func timers(in file: EmitPlan) -> (starts: [PhaseTimer], moves: [String]) {
        guard !file.timerStateNames.isEmpty else { return ([], []) }
        var starts: [PhaseTimer] = []
        var moves: [String] = []
        for (state, children) in erasedOrigins(in: file) {
            for (child, origin) in children {
                for timer in timers(candidates(state, child, in: file), of: origin, in: file) {
                    if !starts.contains(where: { $0.name == timer.name }) { starts.append(timer) }
                    for move in timer.moves where !moves.contains(move.method) { moves.append(move.method) }
                }
            }
        }
        return (starts, moves)
    }

    /// The error for an event that the phase doesn't handle.
    func emitRefusal(for file: EmitPlan) -> String {
        var events: [String] = []
        for name in file.sentEvents.map(\.name) + timers(in: file).moves + file.outputs.map(\.name)
        where !events.contains(name) {
            events.append(name)
        }
        guard !events.isEmpty else { return "" }
        let states = erasedOrigins(in: file).flatMap { $0.children.map { stateCaseName(for: $0.0.name) } }
        let machineTN = typeName(from: file.machineName)
        let refusal = refusalTypeName(for: file.machineName)
        let arms = erasedOrigins(in: file).map { state, children in
            let name = stateCaseName(for: state.name)
            if case .simple = state { return "        case .\(name): .\(name)" }
            let inner = children.map { "            case .\(stateCaseName(for: $0.0.name)): .\(stateCaseName(for: $0.0.name))" }
            return """
                        case .\(name)(let _inner):
                            switch _inner {
                \(inner.joined(separator: "\n"))
                            }
                """
        }
        return """
            // MARK: - \(machineTN) Refusal

            /// An event reached a phase that doesn't handle it. The machine is where it was.
            public struct \(refusal): Error, Hashable, Sendable, CustomStringConvertible {
                public enum Event: Hashable, Sendable {
                    case \(events.joined(separator: ", "))
                }

                public enum State: Hashable, Sendable {
                    case \(states.joined(separator: ", "))
                }

                public let event: Event
                /// The phase the machine was in, and still is.
                public let state: State

                public init(event: Event, state: State) {
                    self.event = event
                    self.state = state
                }

                public var description: String { "\(machineTN) doesn't handle '\\(event)' in '\\(state)'" }
            }

            extension \(stateEnumTypeName(for: file.machineName)) {
                fileprivate \(file.isPure ? "" : "borrowing ")func _refusal(of event: \(refusal).Event) -> \(refusal) {
                    let state: \(refusal).State = switch self {
            \(arms.joined(separator: "\n"))
                    }
                    return \(refusal)(event: event, state: state)
                }
            }
            """
    }

    /// A method of the combined state.
    struct CombinedMethod {
        let name: String
        let doc: String
        let list: [Parameter]
        let moves: Bool
        /// `async throws`, or empty.
        let effects: String
        let body: String
    }

    func emitStateEnumEvents(for file: EmitPlan) -> String {
        (combinedMethods(in: file).map(emitCombinedMethod) + combinedOutputs(in: file).map(emitCombinedOutput))
            .joined(separator: "\n\n")
    }

    private func emitCombinedMethod(_ method: CombinedMethod) -> String {
        """
            /// \(method.doc)
            public \(method.moves ? "mutating" : "borrowing") func \(method.name)(\(parameterList(method.list)))\(method.effects.isEmpty ? "" : " \(method.effects)") {
        \(method.body)
            }
        """
    }

    /// One method per event on the combined state: it moves the phase that handles the event, and throws in the others.
    func combinedMethods(in file: EmitPlan) -> [CombinedMethod] {
        var handledByMoving: [EventDecl] = []
        for (state, children) in erasedOrigins(in: file) {
            for transition in children.flatMap({ candidates(state, $0.0, in: file) }) where transition.arrow == .standard {
                if case .event(let event) = transition.event, !handledByMoving.contains(event) { handledByMoving.append(event) }
            }
        }
        let sent = combinedEvents(in: file).map { events -> CombinedMethod in
            var list = events[0].params
            let name = events[0].name
            let moves = events.contains(where: handledByMoving.contains)
            let arms = erasedSwitch(fallback: "throw _refusal(of: .\(name))", in: file) { state, child, origin in
                let candidates = candidates(state, child, in: file)
                let event = events.count == 1
                    ? events[0] : events.first { event in candidates.contains { $0.event == .event(event) } } ?? events[0]
                let handlers = candidates.filter { $0.event == .event(event) }
                let group = handlers.filter { $0.arrow == .standard }
                if !group.isEmpty {
                    return sending(event.name, params: event.params, group: group, from: origin, list: &list, in: file)
                }
                guard handlers.contains(where: \.isInPlaceHandler) else { return nil }
                return ["await _machine.\(event.name)(\(forwarded(event.params)))"] + (moves ? ["return"] : [])
            }
            return combinedMethod(name, list: list, moves: moves, arms: arms, in: file)
        }
        return sent + automaticMoves(in: file)
    }

    /// Runs a phase's own method on a duplicate, so that a failure leaves the original.
    private func sending(
        _ method: String, params: [Parameter], group: [TransitionStmt], from origin: Origin, list: inout [Parameter],
        in file: EmitPlan
    ) -> [String] {
        let moves = Self.reachable(group).compactMap { $0.destination.map { Move(destination: $0.name, params: params) } }
        let params = signature(moves, params: params, from: origin, in: file)
        for param in params where !list.contains(where: { $0.label == param.label }) { list.append(param) }
        let call = "try await _machine._copy().\(method)(\(forwarded(params)))"
        guard group.first?.guard == nil, let first = moves.first,
            let destination = knownDestination(first, from: origin, in: file)
        else { return ["_next = \(call)"] }
        return ["_next = \(destination.wrap(call))"]
    }

    private func combinedMethod(
        _ name: String, list: [Parameter], moves: Bool, arms: String, doc: String? = nil,
        effects: String = "async throws", in file: EmitPlan
    ) -> CombinedMethod {
        let doc = doc ?? """
            Sends `\(name)`\(moves ? "" : ", which never changes the phase"). Throws `\(refusalTypeName(for: file.machineName))` in a phase that doesn't handle it.
            """
        let body = moves
            ? ["        let _next: \(stateEnumTypeName(for: file.machineName))", arms, "        self = _next"] : [arms]
        return CombinedMethod(
            name: name, doc: doc, list: list, moves: moves, effects: effects, body: body.joined(separator: "\n"))
    }

    /// `autoTransition()`, `startTimer(onFire:)` and the timed transitions, for whichever phase the machine is in.
    private func automaticMoves(in file: EmitPlan) -> [CombinedMethod] {
        let all = file.transitionStmts + file.compoundStates.flatMap(\.innerTransitions)
        var methods: [CombinedMethod] = []

        if all.contains(where: { $0.event == .always }) {
            var list: [Parameter] = []
            let arms = erasedSwitch(fallback: "return", in: file) { state, child, origin in
                let always = candidates(state, child, in: file).filter { $0.event == .always }
                guard !always.isEmpty else { return nil }
                let group = always.filter { $0.arrow == .standard && $0.destination != nil }
                return sending("autoTransition", params: [], group: group, from: origin, list: &list, in: file)
            }
            methods.append(combinedMethod(
                "autoTransition", list: list, moves: true, arms: arms,
                doc: "Evaluates the `always` transitions of the current phase. Does nothing in a phase without any.", in: file))
        }

        let (starts, moves) = timers(in: file)
        for timer in starts {
            let arms = erasedSwitch(fallback: "return", in: file) { state, child, origin in
                timers(candidates(state, child, in: file), of: origin, in: file).contains { $0.name == timer.name }
                    ? ["_next = \(origin.wrap("_machine._copy().\(timer.start)(onFire: onFire)"))"] : nil
            }
            let owner = timer.name == "timer" ? "the current phase" : "`\(timer.owner)`"
            methods.append(combinedMethod(
                timer.start, list: [Parameter(label: "onFire", typeExpr: "@escaping @Sendable () async -> Void")],
                moves: true, arms: arms, doc: "Starts the timer of \(owner). Does nothing in a phase without \(timer.name == "timer" ? "one" : "it").",
                effects: "", in: file))
        }
        for method in moves {
            var list: [Parameter] = []
            var destination: String?
            let arms = erasedSwitch(fallback: "throw _refusal(of: .\(method))", in: file) { state, child, origin in
                let candidates = timers(candidates(state, child, in: file), of: origin, in: file).flatMap(\.moves)
                guard let move = candidates.first(where: { $0.method == method }) else { return nil }
                if move.group.first?.guard == nil { destination = move.group.first?.destination?.name }
                return sending(method, params: [], group: move.group, from: origin, list: &list, in: file)
            }
            methods.append(combinedMethod(
                method, list: list, moves: true, arms: arms,
                doc: "Performs the timed transition\(destination.map { " to `\($0)`" } ?? " that the guards choose"). Throws `\(refusalTypeName(for: file.machineName))` in a phase without it.",
                in: file))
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

        let methods = order.map { method -> CombinedMethod in
            let reactions = groups[method] ?? []
            func reaction(_ state: StateDecl, _ child: SimpleStateDecl, _ origin: Origin) -> ReactiveStmt? {
                guard child.kind != .final else { return nil }
                return reactions.first { $0.ownState == child.name || $0.ownState == origin.name }
                    ?? reactions.first { $0.ownState == state.name }
                    ?? reactions.first { $0.ownState == nil }
            }
            // One that names a final state never moves anything.
            let moves = erasedOrigins(in: file).contains { state, children in
                children.contains { child, origin in
                    reaction(state, child, origin).map { $0.arrow == .standard && $0.destination != nil } ?? false
                }
            }
            var list: [Parameter] = []
            let arms = erasedSwitch(fallback: "return", in: file) { state, child, origin in
                guard let reaction = reaction(state, child, origin) else { return nil }
                let actions = reaction.action?.actions ?? []
                guard reaction.arrow == .standard, let destination = reaction.destination?.name else {
                    guard !actions.isEmpty else { return nil }
                    let context = file.contextType.map { _ in "_machine._context" }
                    return actions.map { actionCall($0, context: context, receiver: "_machine.", in: file) }
                        + (moves ? ["return"] : [])
                }
                let next = Move(destination: destination, actions: actions)
                for param in signature([next], params: [], from: origin, in: file)
                where !list.contains(where: { $0.label == param.label }) {
                    list.append(param)
                }
                let body = performing(next, from: origin, indent: 0, in: file) { "_next = \($0)" }
                return body.isEmpty ? nil : body
            }
            return combinedMethod(
                method, list: list, moves: moves, arms: arms,
                doc: "Reacts to the sub-machine. Does nothing in a phase without a reaction.", effects: "async", in: file)
        }
        return """
            extension \(stateEnumTypeName(for: file.machineName)) {
            \(methods.map(emitCombinedMethod).joined(separator: "\n\n"))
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
