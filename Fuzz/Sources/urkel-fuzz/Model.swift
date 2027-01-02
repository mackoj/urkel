import UrkelAST

/// What a machine does, read straight from its file.
///
/// It follows the documented rules and shares no code with the emitter, not even to name things: a mistake in one shows up
/// as a difference with the other.
struct Model {
    struct Phase: Equatable {
        /// `Active.Playing`, or `Idle`.
        let path: String
        let name: String
        let parent: String?
        let isFinal: Bool
        let data: [Parameter]
        /// What a nested state carries besides its parent's data.
        let own: [Parameter]
    }

    /// Something that can be sent to the combined state.
    struct Method {
        let name: String
        /// The event's values, then what some destination needs besides.
        var params: [Parameter]
        /// Several when events with the same name end up with the same values: each phase handles one.
        var triggers: [Trigger]
    }

    enum Trigger: Equatable {
        /// The same event with other values is another one.
        case event(EventDecl)
        case always
        case timer(String)
        /// The sub-machine entered this state.
        case reaction(ReactiveState)
    }

    struct Effect {
        enum Kind { case transition, output, guardian, action }
        let name: String
        let kind: Kind
        let params: [Parameter]
        /// The name of the action or of the guard in the file.
        var source = ""
    }

    private struct Branch {
        /// The state as written, without its parent's name.
        let source: String
        let transition: TransitionStmt
        /// Written on `*`.
        var isMachines = false
    }

    let file: UrkelFile
    let phases: [Phase]
    private let branches: [Branch]

    init(_ file: UrkelFile) {
        self.file = file
        var phases: [Phase] = []
        var ownNames: [String: String] = [:]
        for state in file.states {
            switch state {
            case .simple(let simple):
                phases.append(Phase(
                    path: simple.name, name: simple.name, parent: nil, isFinal: simple.kind == .final, data: simple.params, own: []))
            case .compound(let compound):
                for child in compound.children {
                    let path = "\(compound.name).\(child.name)"
                    ownNames[path] = child.name
                    phases.append(Phase(
                        path: path, name: child.name, parent: compound.name, isFinal: child.kind == .final,
                        data: compound.params + child.params, own: child.params))
                }
            }
        }
        self.phases = phases

        var written = file.transitionStmts
        for case .compound(let compound) in file.states { written += compound.innerTransitions }
        var handled: [String: Set<String>] = [:]
        for transition in written {
            if case .state(let ref) = transition.source, case .event(let event) = transition.event {
                handled[ref.name, default: []].insert(event.name)
            }
        }
        branches = written.flatMap { transition -> [Branch] in
            if case .state(let ref) = transition.source {
                return [Branch(source: ownNames[ref.name] ?? ref.name, transition: transition)]
            }
            // `*`: every state that can be left, unless it handles the event itself.
            return file.states.compactMap { state in
                if case .simple(let simple) = state, simple.kind == .final { return nil }
                if case .event(let event) = transition.event, handled[state.name]?.contains(event.name) == true { return nil }
                return Branch(source: state.name, transition: transition, isMachines: true)
            }
        }
    }

    // MARK: - Who handles what

    private func timerMethod(_ group: [Branch], in phase: Phase) -> String? {
        guard let first = group.first else { return nil }
        guard first.transition.guard != nil else { return "to\(Self.type(first.transition.destination?.name ?? ""))" }
        return first.source == phase.parent ? "\(Self.lower(first.source))TimerFired" : "timerFired"
    }

    /// The branches that answer `trigger` in `phase`, in the order in which they are tried.
    private func branches(for trigger: Trigger, in phase: Phase) -> [Branch] {
        guard !phase.isFinal else { return [] }
        let own = branches.filter { $0.source == phase.name }
        let parents = phase.parent.map { parent in branches.filter { $0.source == parent } } ?? []
        switch trigger {
        case .event(let sent):
            func isHandler(_ branch: Branch) -> Bool {
                if case .event(let event) = branch.transition.event { event.name == sent.name } else { false }
            }
            let mine = own.filter(isHandler)
            return (mine.isEmpty ? parents.filter(isHandler) : mine).filter { $0.transition.event == .event(sent) }
        case .always:
            // What stays in place waits for the guards to refuse the rest.
            let all = (own + parents).filter { $0.transition.event == .always }
            return all.filter { $0.transition.arrow == .standard } + all.filter { $0.transition.arrow == .internal }
        case .reaction:
            return []
        case .timer(let method):
            func isTimer(_ branch: Branch) -> Bool { if case .timer = branch.transition.event { true } else { false } }
            return [own, parents].map { $0.filter(isTimer) }.first { timerMethod($0, in: phase) == method } ?? []
        }
    }

    /// The reaction to a sub-machine: the one of the nested state, of its parent, or of any state.
    private func reaction(to state: ReactiveState, in phase: Phase) -> ReactiveStmt? {
        guard !phase.isFinal else { return nil }
        let reactions = file.reactiveStmts.filter { $0.source.state == state }
        return reactions.first { $0.ownState == phase.name || $0.ownState == phase.path }
            ?? reactions.first { $0.ownState != nil && $0.ownState == phase.parent }
            ?? reactions.first { $0.ownState == nil }
    }

    // MARK: - Destinations

    private func phase(at path: String) -> Phase? { phases.first { $0.path == path || $0.name == path } }

    /// The phases that `destination` may be, seen from `origin`. Only history has more than one.
    private func candidates(_ destination: String, from origin: Phase) -> [Phase] {
        if destination.hasSuffix(".History") {
            let parent = String(destination.dropLast(".History".count))
            return origin.parent == parent ? [origin] : phases.filter { $0.parent == parent }
        }
        if let phase = phase(at: destination) { return [phase] }
        guard case .compound(let compound)? = file.states.first(where: { $0.name == destination }) else { return [] }
        let initial = compound.children.first { $0.kind == .`init` } ?? compound.children.first
        return phases.filter { $0.parent == destination && $0.name == initial?.name }
    }

    /// Data that neither the event, nor the phase it leaves, nor history has.
    private func missing(_ destination: String?, given: [String], from origin: Phase) -> [Parameter] {
        guard let destination else { return [] }
        let isHistory = destination.hasSuffix(".History")
        return candidates(destination, from: origin).flatMap { target in
            target.data.filter { param in
                !given.contains(param.label) && !origin.data.contains(param) && !(isHistory && target.own.contains(param))
            }
        }
    }

    // MARK: - The methods and the effects

    func methods() -> [Method] {
        var methods: [Method] = []
        func add(_ name: String, _ trigger: Trigger, _ params: [Parameter]) {
            if !methods.contains(where: { $0.name == name }) { methods.append(Method(name: name, params: params, triggers: [trigger])) }
        }
        for branch in branches where !Self.isOutput(branch.transition) {
            switch branch.transition.event {
            case .event(let event):
                if !methods.contains(where: { $0.triggers == [.event(event)] }) {
                    methods.append(Method(name: event.name, params: event.params, triggers: [.event(event)]))
                }
            case .always: add("autoTransition", .always, [])
            case .timer: break
            }
        }
        for phase in phases where !phase.isFinal {
            for source in [phase.name, phase.parent].compactMap({ $0 }) {
                let timed = branches.filter {
                    guard case .timer = $0.transition.event else { return false }
                    return $0.source == source
                }
                if let method = timerMethod(timed, in: phase) { add(method, .timer(method), []) }
            }
        }
        for reaction in file.reactiveStmts {
            guard case .machine(let machine) = reaction.source.target else { continue }
            let state = switch reaction.source.state {
            case .named(let name): name
            case .`init`: "Init"
            case .final: "Final"
            case .any: "Any"
            }
            add("on\(machine)\(state)", .reaction(reaction.source.state), [])
        }
        for index in methods.indices {
            for phase in phases {
                var needed = reached(branches(for: methods[index].triggers[0], in: phase))
                    .filter { $0.transition.arrow == .standard }
                    .flatMap { missing($0.transition.destination?.name, given: Self.values($0.transition).map(\.label), from: phase) }
                if case .reaction(let state) = methods[index].triggers[0], let reaction = reaction(to: state, in: phase) {
                    needed += missing(reaction.destination?.name, given: [], from: phase)
                }
                for param in needed where !methods[index].params.contains(where: { $0.label == param.label }) {
                    methods[index].params.append(param)
                }
            }
        }
        return methods.reduce(into: []) { merged, method in
            if let same = merged.firstIndex(where: { $0.name == method.name && $0.params == method.params }) {
                merged[same].triggers += method.triggers
            } else {
                merged.append(method)
            }
        }
    }

    /// `-*>` without an action: what the machine sends.
    private static func isOutput(_ transition: TransitionStmt) -> Bool {
        guard case .event = transition.event else { return false }
        return transition.arrow == .internal && transition.action == nil
    }

    /// The output events, each once.
    func outputs() -> [EventDecl] {
        branches.reduce(into: []) { outputs, branch in
            guard Self.isOutput(branch.transition), case .event(let event) = branch.transition.event, !outputs.contains(event) else { return }
            outputs.append(event)
        }
    }

    /// What starts the timers: of a state, or of the state around it.
    func timerStarts() -> [String] {
        let timed = branches.filter { if case .timer = $0.transition.event { true } else { false } }.map(\.source)
        let leavable = phases.filter { !$0.isFinal }
        let parents = Set(leavable.compactMap(\.parent)).sorted().filter(timed.contains)
        return (leavable.contains { timed.contains($0.name) } ? ["startTimer"] : []) + parents.map { "start\($0)Timer" }
    }

    /// Nothing is tried after a branch without a guard, or with `[else]`.
    private func reached(_ branches: [Branch]) -> [Branch] {
        let last = branches.firstIndex { $0.transition.guard == nil || $0.transition.guard == .else }
        return last.map { Array(branches[...$0]) } ?? branches
    }

    /// `fail` and `fail(reason: String)` in one machine are `fail` and `failReason`.
    private func sentName(_ event: EventDecl) -> String {
        let isOverloaded = branches.contains { other in
            guard other.transition.arrow == .standard, case .event(let sent) = other.transition.event else { return false }
            return sent.name == event.name && sent != event
        }
        return event.name + (isOverloaded ? event.params.map { $0.label.prefix(1).uppercased() + $0.label.dropFirst() }.joined() : "")
    }

    private func effectName(_ branch: Branch) -> String {
        let destination = Self.type(branch.transition.destination?.name ?? "")
        switch branch.transition.event {
        case .always: return "alwaysTo\(destination)"
        case .timer: return "timerTo\(destination)"
        case .event(let event):
            let isGuarded = branches.contains { other in
                guard case .event(let sent) = other.transition.event else { return false }
                return other.source == branch.source && sent.name == event.name && other.transition.guard != nil
            }
            return isGuarded ? "\(sentName(event))To\(destination)" : sentName(event)
        }
    }

    func effects() -> [Effect] {
        var effects: [Effect] = []
        var actions: [String: [Parameter]] = [:]
        var guards: [String: [Parameter]] = [:]
        func use(_ name: String, _ kind: Effect.Kind, _ params: [Parameter]) {
            if kind == .action {
                actions[name] = actions[name].map { $0.filter(params.contains) } ?? params
            } else {
                guards[name] = guards[name].map { $0.filter(params.contains) } ?? params
            }
        }
        for branch in branches {
            let values = Self.values(branch.transition)
            if branch.transition.arrow == .standard, !effects.contains(where: { $0.name == effectName(branch) }) {
                effects.append(Effect(name: effectName(branch), kind: .transition, params: values))
            }
            if Self.isOutput(branch.transition), case .event(let event) = branch.transition.event,
                !effects.contains(where: { $0.name == event.name })
            {
                effects.append(Effect(name: event.name, kind: .output, params: values))
            }
            if let name = Self.guardName(branch.transition) { use(name, .guardian, values) }
            for action in branch.transition.action?.actions ?? [] { use(action, .action, values) }
        }
        for reaction in file.reactiveStmts { for action in reaction.action?.actions ?? [] { use(action, .action, []) } }
        for hook in file.entryExitHooks { for action in hook.actions { use(action, .action, []) } }
        // An event, an action and a guard may share a name: the first one keeps it.
        for kind in [Effect.Kind.action, .guardian] {
            for (name, params) in (kind == .action ? actions : guards).sorted(by: { $0.key < $1.key }) {
                let isTaken = effects.contains { $0.name == name }
                effects.append(Effect(
                    name: name + (isTaken ? kind == .action ? "Action" : "Guard" : ""), kind: kind, params: params, source: name))
            }
        }
        return effects
    }

    // MARK: - Running it

    /// A machine that runs, and the trace it leaves.
    struct Run {
        let model: Model
        let decide: Decisions
        private let effects: [Effect]
        private(set) var phase: Phase
        private(set) var data: [String: String]
        private(set) var context = 0
        private var remembered: [String: (phase: Phase, data: [String: String])] = [:]
        private(set) var trace: [String] = []
        /// The output event that the app listens to, the state that sends it or nil for `*`, and whether the machine is still there.
        private(set) var listening: (event: EventDecl, state: String?, isOver: Bool)?

        init?(_ model: Model, decide: Decisions, arguments: [String: String]) {
            guard let initial = model.file.initState, let phase = model.phase(at: initial.name) else { return nil }
            self.model = model
            self.decide = decide
            self.phase = phase
            effects = model.effects()
            data = arguments.filter { argument in phase.data.contains { $0.label == argument.key } }
        }

        func handles(_ method: Method) -> Bool {
            if case .reaction(let state) = method.triggers[0] { return model.reaction(to: state, in: phase) != nil }
            return method.triggers.contains { !model.branches(for: $0, in: phase).isEmpty }
        }

        /// `broken(p1: "x") 3`, as the harness prints a snapshot.
        var position: String {
            let values = phase.data.map { "\($0.label): \(data[$0.label] ?? "?")" }.joined(separator: ", ")
            return "@ \(Model.lower(phase.name))(\(values))" + (model.file.contextType == nil ? "" : " \(context)")
        }

        /// Another machine takes over.
        mutating func restore() {
            trace.append("= restored")
            listening?.isOver = true
        }

        func sends(_ event: EventDecl) -> Bool { !model.branches(for: .event(event), in: phase).isEmpty }

        mutating func listen(to event: EventDecl) {
            guard let branch = model.branches(for: .event(event), in: phase).first else {
                trace.append("= refused \(event.name) \(Model.lower(phase.name))")
                return
            }
            trace.append("\(event.name)(\(model.file.contextType == nil ? "" : "\(context)"))")
            decide.calls += 1
            listening = (event, branch.isMachines ? nil : branch.source, false)
        }

        /// The app reads what it listens to: a value that was just sent, or the end.
        mutating func hear(_ arguments: [String: String]) {
            guard let listening else { return }
            trace.append(listening.isOver
                ? "= the end" : "= heard \(listening.event.params.map { arguments[$0.label] ?? "?" }.joined(separator: ", "))")
            if listening.isOver { self.listening = nil }
        }

        mutating func note(_ line: String) { trace.append(line) }

        /// Calls something that the app provides.
        private mutating func call(_ kind: Effect.Kind, _ name: String, context: Int, _ arguments: [String: String]) -> Int {
            let effect = effects.first { $0.kind == kind && (kind == .transition ? $0.name : $0.source) == name }
            let values = (effect?.params ?? []).map { arguments[$0.label] ?? "?" }
            let all = (model.file.contextType == nil ? [] : ["\(context)"]) + values
            trace.append("\(effect?.name ?? name)(\(all.joined(separator: ", ")))")
            decide.calls += 1
            return decide.calls
        }

        mutating func send(_ method: Method, _ arguments: [String: String]) {
            if case .reaction(let state) = method.triggers[0] {
                react(to: state, arguments)
                trace.append("= ok")
                return
            }
            let branches = method.triggers.map { model.branches(for: $0, in: phase) }.first { !$0.isEmpty } ?? []
            guard !branches.isEmpty else {
                trace.append(method.triggers == [.always]
                    ? "= ok" : "= refused \(method.name) \(Model.lower(phase.name))")
                return
            }
            for branch in branches {
                let transition = branch.transition
                if transition.arrow == .internal {
                    for action in transition.action?.actions ?? [] { _ = call(.action, action, context: context, arguments) }
                    // Each `-*> always` runs, when no guard has moved the machine.
                    if method.triggers == [.always] { continue }
                    break
                }
                switch transition.guard {
                case .named(let name):
                    let call = call(.guardian, name, context: context, arguments)
                    guard decide.allows(call) else { continue }
                case .negated(let name):
                    let call = call(.guardian, name, context: context, arguments)
                    guard !decide.allows(call) else { continue }
                case .else, nil: break
                }
                guard move(branch, arguments) else {
                    trace.append("= threw")
                    return
                }
                break
            }
            trace.append("= ok")
        }

        private mutating func react(to state: ReactiveState, _ arguments: [String: String]) {
            guard let reaction = model.reaction(to: state, in: phase) else { return }
            let actions = reaction.action?.actions ?? []
            if reaction.arrow == .standard, let destination = reaction.destination?.name {
                _ = move(to: destination, effect: nil, given: [], actions: actions, makes: nil, arguments)
            } else {
                for action in actions { _ = call(.action, action, context: context, [:]) }
            }
        }

        /// False when the effect throws: then nothing has changed.
        private mutating func move(_ branch: Branch, _ arguments: [String: String]) -> Bool {
            move(
                to: branch.transition.destination?.name ?? "", effect: model.file.isPure ? nil : model.effectName(branch),
                given: Set(Model.values(branch.transition).map(\.label)), actions: branch.transition.action?.actions ?? [],
                makes: branch.transition.fork?.machine, arguments)
        }

        private mutating func move(
            to destination: String, effect: String?, given: Set<String>, actions: [String], makes machine: String?,
            _ arguments: [String: String]
        ) -> Bool {
            let origin = phase
            let candidates = model.candidates(destination, from: origin)
            guard var target = candidates.first else { return true }
            var restored: [String: String] = [:]
            if destination.hasSuffix(".History"), origin.parent != target.parent {
                let parent = target.parent ?? ""
                if let last = remembered[parent] { (target, restored) = last } else if let initial = model.candidates(parent, from: origin).first {
                    target = initial
                }
            }

            if let effect {
                let call = call(.transition, effect, context: context, arguments)
                if decide.fails(call) { return false }
            }
            // A reaction has no effect to make the next context.
            let next = model.file.contextType == nil || effect == nil ? context : context + 1
            let staysInParent = origin.parent != nil && origin.parent == target.parent && destination != origin.parent
            if let state = listening?.state {
                if !staysInParent || state == origin.name { listening?.isOver = true }
            } else if target.isFinal {
                // What `*` sends is the machine's.
                listening?.isOver = true
            }
            run(.exit, origin, border: !staysInParent, context: context)
            if let machine { trace.append("make\(machine)()") }
            for action in actions { _ = call(.action, action, context: next, arguments) }

            // The event's own value, then the remembered one, then the one of the phase it leaves, then an extra one.
            var values: [String: String] = [:]
            for param in target.data {
                let label = param.label
                values[label] = given.contains(label) ? arguments[label] : restored[label] ?? data[label] ?? arguments[label]
            }
            if let parent = origin.parent {
                remembered[parent] = (origin, data.filter { entry in origin.own.contains { $0.label == entry.key } })
            }
            (phase, data, context) = (target, values, next)
            run(.entry, target, border: !staysInParent, context: next)
            return true
        }

        /// Leaving goes from the inside out, and entering from the outside in.
        private mutating func run(_ kind: HookKind, _ phase: Phase, border: Bool, context: Int) {
            func actions(_ state: String) -> [String] {
                model.file.entryExitHooks.filter { $0.hook == kind && $0.state.name == state }.flatMap(\.actions)
            }
            let own = actions(phase.path)
            let parents = border ? phase.parent.map(actions) ?? [] : []
            for action in kind == .exit ? own + parents : parents + own { _ = call(.action, action, context: context, [:]) }
        }
    }

    // MARK: - Names

    private static func values(_ transition: TransitionStmt) -> [Parameter] {
        if case .event(let event) = transition.event { event.params } else { [] }
    }

    private static func guardName(_ transition: TransitionStmt) -> String? {
        switch transition.guard {
        case .named(let name), .negated(let name): name
        case .else, nil: nil
        }
    }

    /// `Active.Playing` as part of a name.
    private static func type(_ path: String) -> String { path.split(separator: ".").joined() }

    static func lower(_ name: String) -> String { name.prefix(1).lowercased() + name.dropFirst() }
}

/// What guards answer and which effects throw: decided by the seed and the number of calls so far, here and in the harness.
final class Decisions {
    let seed: UInt64
    var calls = 0

    init(seed: UInt64) { self.seed = seed }

    func allows(_ call: Int) -> Bool { SeededRandom.mix(seed &+ UInt64(call)) % 2 == 0 }
    func fails(_ call: Int) -> Bool { SeededRandom.mix(seed &+ UInt64(call)) % 7 == 0 }
}
