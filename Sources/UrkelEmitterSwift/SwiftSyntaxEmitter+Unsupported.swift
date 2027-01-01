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
        for transition in file.transitionStmts where transition.fork?.bindings.isEmpty == false {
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
        case .event(let event) where transition.isOutputEvent:
            throw .unsupported("output event '\(source) -*> \(event.name)'. Add an action ('/ name'), or remove it")
        case .always where transition.isOutputEvent:
            throw .unsupported("'\(source) -*> always' without an action. Add one ('/ name'), or remove it")
        case .event, .always, .timer:
            if isInPlace, transition.guard != nil {
                throw .unsupported("a guard on an in-place '-*>' of '\(source)'. Decide in the action")
            }
        }
    }
}
