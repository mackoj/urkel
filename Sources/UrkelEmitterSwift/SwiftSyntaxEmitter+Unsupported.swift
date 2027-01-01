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
            if let child = compound.children.first(where: { !$0.params.isEmpty }) {
                throw .unsupported("the data of nested state '\(compound.name).\(child.name)'. Keep it in the context")
            }
            for transition in compound.innerTransitions {
                try checkSupport(of: transition)
                try checkNotTimed(transition, state: compound.name)
            }
            for transition in plan.outgoing[compound.name] ?? [] { try checkNotTimed(transition, state: compound.name) }
        }
        for transition in file.transitionStmts { try checkSupport(of: transition) }
        for state in plan.statesWithTimers {
            let timers = (plan.outgoing[state.name] ?? []).filter { if case .timer = $0.event { true } else { false } }
            if timers.count > 1 {
                throw .unsupported("several 'after(…)' in '\(state.name)'. Keep one, and choose the next state with an event")
            }
        }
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
        case .timer where transition.guard != nil:
            throw .unsupported("a guard on '\(source) -> after(…)'. Decide in an event sent when the timer fires")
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

    private func checkNotTimed(_ transition: TransitionStmt, state: String) throws(SwiftSyntaxEmitterError) {
        if case .timer = transition.event {
            throw .unsupported("'after(…)' in '\(state)', which has nested states. Use a state without any")
        }
    }
}
