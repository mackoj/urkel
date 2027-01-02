import UrkelAST

extension SwiftSyntaxEmitter {
    /// What the language has and the Swift emitter doesn't generate yet. Leaving it out silently would give the user a
    /// machine that isn't the one they wrote, so each is an error that says what to write instead.
    func checkSupport(of file: UrkelFile, plan: EmitPlan) throws(SwiftSyntaxEmitterError) {
        if let parallel = file.parallels.first {
            throw .unsupported("'@parallel \(parallel.name)'. Write one machine per region")
        }
        if plan.isPure, let compound = plan.historyStates.first {
            throw .unsupported("'\(compound.name).History' in a @pure machine. Keep the state to come back to in an event")
        }
        let transitions = file.transitionStmts + plan.compoundStates.flatMap(\.innerTransitions)
        for transition in transitions where transition.fork?.bindings.isEmpty == false {
            let machine = transition.fork?.machine ?? ""
            throw .unsupported(
                "the arguments of '=> \(machine).init(…)'. Write '=> \(machine).init' and pass them in make\(typeName(from: machine))")
        }
        for compound in plan.compoundStates {
            if let initial = compound.children.first(where: { $0.kind == .`init` }) ?? compound.children.first,
                plan.historyStates.contains(where: { $0.name == compound.name }), initial.params.count > compound.params.count
            {
                throw .unsupported(
                    "'\(compound.name).History' when '\(initial.name)' has data: on the first visit, there is none to come back to. Keep it in '\(compound.name)'")
            }
            for transition in compound.innerTransitions {
                try checkSupport(of: transition)
            }
        }
        for transition in file.transitionStmts { try checkSupport(of: transition) }
        try checkOutputs(in: plan)
        try checkNames(in: plan)
        try checkOverloads(in: plan)
        var timers: [String: [TransitionStmt]] = [:]
        for transition in plan.transitionStmts + plan.compoundStates.flatMap(\.innerTransitions) {
            guard case .timer = transition.event, case .state(let ref) = transition.source else { continue }
            timers[ref.name, default: []].append(transition)
        }
        for state in plan.states.flatMap(Self.names) {
            guard let timed = timers[state], let first = timed.first else { continue }
            guard timed.allSatisfy({ $0.event == first.event }) else {
                throw .unsupported("different 'after(…)' in '\(state)'. Keep one duration")
            }
            // Each needs a guard, except the last.
            if timed.dropLast().contains(where: { $0.guard == nil || $0.guard == .else }) {
                throw .unsupported("several 'after(…)' in '\(state)' without a guard to choose. Add guards, or keep one")
            }
        }
    }

    /// An output event becomes a method without parameters, so nothing else can have its name.
    private func checkOutputs(in plan: EmitPlan) throws(SwiftSyntaxEmitterError) {
        let labels = Set(plan.statesWithData.flatMap(\.params).map(\.label))
        for (index, output) in plan.outputs.enumerated() {
            let name = unescaped(output.name)
            if plan.outputs[..<index].contains(where: { $0.name == output.name }) {
                throw .unsupported("two output events named '\(name)' with different values. Rename one")
            }
            if plan.sentEvents.contains(where: { $0.name == output.name }) {
                throw .unsupported("'\(name)' as an output event and as an event that is sent. Rename one")
            }
            if labels.contains(output.name) {
                throw .unsupported("the output event '\(name)' and data with the same name. Rename one")
            }
        }
    }

    /// Names that Swift can't tell apart.
    private func checkNames(in plan: EmitPlan) throws(SwiftSyntaxEmitterError) {
        if plan.isPure {
            for name in plan.states.flatMap(Self.names) where ["Type", "Protocol"].contains(typeName(from: name)) {
                throw .unsupported("a state named '\(name)' in a @pure machine: Swift reserves it. Rename it")
            }
        }
        let labels = Set(plan.statesWithData.flatMap(\.params).map(\.label))
        guard labels.contains(escaped("self")) || plan.sentEvents.contains(where: { $0.params.isEmpty && labels.contains($0.name) })
        else { return }
        for (state, children) in erasedOrigins(in: plan) {
            for (child, origin) in children where !child.params.isEmpty {
                if child.params.contains(where: { unescaped($0.label) == "self" }) {
                    throw .unsupported("data named 'self' in '\(origin.name)'. Rename it")
                }
                let transitions = candidates(state, child, in: plan)
                for case .event(let event) in transitions.map(\.event)
                where event.params.isEmpty && child.params.contains(where: { $0.label == event.name })
                    && parameters(of: event, transitions, from: origin, in: plan).isEmpty
                {
                    throw .unsupported(
                        "the event '\(unescaped(event.name))' of '\(origin.name)', which has data with the same name. Rename one")
                }
            }
        }
    }

    /// Two events of one phase that become the same Swift method, once each has the data that its destination needs.
    private func checkOverloads(in plan: EmitPlan) throws(SwiftSyntaxEmitterError) {
        let repeated = plan.repeatedEventNames
        guard !repeated.isEmpty else { return }
        for (state, children) in erasedOrigins(in: plan) {
            for (child, origin) in children {
                let transitions = candidates(state, child, in: plan)
                var seen: [EventDecl] = []
                for case .event(let event) in transitions.map(\.event) where repeated.contains(event.name) && !seen.contains(event) {
                    let signature = parameters(of: event, transitions, from: origin, in: plan)
                    if seen.contains(where: { $0.name == event.name && parameters(of: $0, transitions, from: origin, in: plan) == signature }) {
                        throw .unsupported(
                            "two '\(event.name)' events in '\(origin.name)' that both need (\(parameterList(signature))). Rename one")
                    }
                    seen.append(event)
                }
            }
        }
    }

    /// The state's name, then its children's.
    private static func names(_ state: StateDecl) -> [String] {
        guard case .compound(let compound) = state else { return [state.name] }
        return [compound.name] + compound.children.map(\.name)
    }

    private func checkSupport(of transition: TransitionStmt) throws(SwiftSyntaxEmitterError) {
        let source =
            switch transition.source {
            case .state(let ref): ref.name
            case .wildcard: "*"
            }
        let isInPlace = transition.arrow == .internal
        switch transition.event {
        case .timer where isInPlace:
            throw .unsupported("'\(source) -*> after(…)'. Use '->' to a state")
        case .event(let event) where transition.isOutputEvent && transition.guard != nil:
            throw .unsupported("a guard on the output event '\(source) -*> \(event.name)'. Decide in its effect")
        case .always where transition.isOutputEvent:
            throw .unsupported("'\(source) -*> always' without an action. Add one ('/ name'), or remove it")
        case .event, .always, .timer:
            if isInPlace, transition.guard != nil {
                throw .unsupported("a guard on an in-place '-*>' of '\(source)'. Decide in the action")
            }
        }
    }
}
