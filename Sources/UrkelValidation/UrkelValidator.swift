public import Foundation
public import UrkelAST

/// Thrown by `UrkelValidator.validateThrowing` when error-severity diagnostics exist.
public struct UrkelValidationError: Error, LocalizedError, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

// MARK: - Validator

/// v2 semantic validator — operates on a `UrkelFile` and returns `[Diagnostic]`.
public struct UrkelValidator: Sendable {

    /// Validate a UrkelFile. Returns all diagnostics (empty = valid).
    public static func validate(_ file: UrkelFile) -> [Diagnostic] {
        var diagnostics: [Diagnostic] = []

        // Collect state names and check for duplicates
        var stateNames: [String] = []
        var seenNames: Set<String> = []
        collectStateNames(from: file.states, into: &stateNames, seen: &seenNames, diagnostics: &diagnostics)
        let stateSet = Set(stateNames)

        // 1. Exactly one init state (outer machine only — parallel regions have their own scopes)
        let outerSimpleStates = file.states.compactMap { if case .simple(let s) = $0 { return s } else { return nil } }
        let initStates = outerSimpleStates.filter { $0.kind == .`init` }
        if initStates.isEmpty {
            diagnostics.append(Diagnostic(
                severity: .error,
                code: .missingInitState,
                message: "Machine is missing exactly one initial state."
            ))
        } else if initStates.count > 1 {
            diagnostics.append(Diagnostic(
                severity: .error,
                code: .multipleInitStates,
                message: "Machine has multiple initial states."
            ))
        }

        // 2. At least one final state (warning - optional, skip for now to avoid noise)
        // finalStateCheck is intentionally omitted to keep diagnostics clean

        // 3. Transition state reference checks
        let transitionStmts = file.transitionStmts
        // Each nested state's own name, by every way to write it: `Playing` and `Active.Playing`.
        var children: [String: String] = [:]
        for case .compound(let compound) in file.states {
            for child in compound.children { children["\(compound.name).\(child.name)"] = child.name }
        }
        var history: Set<String> = []
        for state in file.states {
            switch state {
            case .compound(let compound): if compound.history != nil { history.insert(compound.name) }
            case .simple(let simple):
                guard simple.history != nil else { continue }
                diagnostics.append(Diagnostic(
                    severity: .error, code: .undefinedStateReference,
                    message: "'\(simple.name)' has no nested states to remember. Remove '@history'"))
            }
        }
        func check(_ ref: StateRef, isDestination: Bool = false) {
            let isKnown = ref.components.count == 1
                ? stateSet.contains(ref.components[0]) : children[ref.name] != nil
            guard !isKnown else { return }
            if isDestination, ref.components.count == 2, ref.components[1] == "History", stateSet.contains(ref.components[0]) {
                guard !history.contains(ref.components[0]) else { return }
                diagnostics.append(Diagnostic(
                    severity: .error, code: .undefinedStateReference,
                    message: "State '\(ref.components[0])' does not declare '@history', so '\(ref.name)' has nothing to come back to"))
                return
            }
            var message = "Unresolved state reference: \(ref.name)"
            if ref.components.count == 2, stateSet.contains(ref.components[0]) {
                message += ". '\(ref.components[1])' isn't a nested state of '\(ref.components[0])'"
            }
            diagnostics.append(Diagnostic(severity: .error, code: .undefinedStateReference, message: message))
        }
        func checkReferences(_ transitions: [TransitionStmt]) {
            for t in transitions {
                if case .state(let ref) = t.source { check(ref) }
                if let destination = t.destination { check(destination, isDestination: true) }
            }
        }
        checkReferences(transitionStmts)
        for case .compound(let compound) in file.states where !compound.params.isEmpty {
            for child in compound.children {
                for param in child.params where compound.params.contains(where: { $0.label == param.label }) {
                    diagnostics.append(Diagnostic(
                        severity: .error, code: .duplicateStateData,
                        message: "'\(compound.name).\(child.name)' already has the '\(param.label)' of '\(compound.name)'. Remove one"))
                }
            }
        }
        for case .compound(let compound) in file.states {
            checkReferences(compound.innerTransitions)
            guard compound.children.isEmpty else { continue }
            diagnostics.append(Diagnostic(
                severity: .error, code: .missingInitState,
                message: "'\(compound.name)' has no nested states. Add one, or remove the braces"))
        }
        for reaction in file.reactiveStmts {
            if let source = reaction.ownState { check(StateRef(source.components(separatedBy: "."))) }
            if let destination = reaction.destination { check(destination, isDestination: true) }
        }

        func checkDestinations(_ transitions: [TransitionStmt]) {
            for t in transitions where t.destination == nil && t.arrow == .standard {
                diagnostics.append(Diagnostic(
                    severity: .error,
                    code: .missingDestination,
                    message: "Transition '\(t.event.summary)' has no destination. Write '-> State', or '-*>' to stay"
                ))
            }
        }
        checkDestinations(transitionStmts)
        for case .compound(let compound) in file.states { checkDestinations(compound.innerTransitions) }

        if file.isPure { checkPurity(of: file, diagnostics: &diagnostics) }
        if file.hasSnapshot || file.isObservable { checkModifiers(of: file, diagnostics: &diagnostics) }

        // 4. Entry/exit hook reference checks
        for hook in file.entryExitHooks {
            let name = hook.state.name
            if !stateSet.contains(name), children[name] == nil {
                diagnostics.append(Diagnostic(
                    severity: .error,
                    code: .undefinedEntryExitState,
                    message: "Unresolved state reference in @\(hook.hook.rawValue): \(name)"
                ))
            }
        }

        // 5. Fork import check
        let importedNames = Set(file.imports.map(\.name))
        func checkForks(_ transitions: [TransitionStmt]) {
            for t in transitions {
                guard let fork = t.fork, !importedNames.contains(fork.machine) else { continue }
                diagnostics.append(Diagnostic(
                    severity: .error,
                    code: .undeclaredImportInFork,
                    message: "Fork references '\(fork.machine)' which is not declared with @import"
                ))
            }
        }
        checkForks(transitionStmts)
        for case .compound(let compound) in file.states { checkForks(compound.innerTransitions) }

        // What an `@on` listens to. Otherwise, it would become a method that nothing calls.
        for reaction in file.reactiveStmts {
            let message: String
            switch reaction.source.target {
            case .machine(let name):
                guard !importedNames.contains(name), !file.parallels.contains(where: { $0.name == name }) else { continue }
                message = "'@on \(name)::…' needs a sub-machine or a '@parallel' named '\(name)'. Add '@import \(name)'"
            case .region(let parallel, let region):
                let isDeclared = file.parallels.contains { $0.name == parallel && $0.regions.contains { $0.name == region } }
                guard !isDeclared else { continue }
                message = "'@on \(parallel).\(region)::…' needs a '@parallel \(parallel)' with a region named '\(region)'"
            }
            diagnostics.append(Diagnostic(severity: .error, code: .undeclaredReactionTarget, message: message))
        }

        // 6. Unreachable states (BFS from init)
        if let initState = file.initState, !stateNames.isEmpty {
            // Each state's successors, so the search visits every transition once rather than once per state.
            var successors: [String: [String]] = [:]
            func own(_ name: String) -> String {
                guard !children.isEmpty else { return name }
                if let child = children[name] { return child }
                return name.hasSuffix(".History") ? String(name.dropLast(".History".count)) : name
            }
            var wildcardDestinations: [String] = []
            for t in transitionStmts {
                guard let dest = t.destination else { continue }
                switch t.source {
                case .state(let ref): successors[own(ref.name), default: []].append(own(dest.name))
                case .wildcard: wildcardDestinations.append(own(dest.name))
                }
            }
            for reaction in file.reactiveStmts {
                guard let dest = reaction.destination else { continue }
                if let source = reaction.ownState {
                    successors[own(source), default: []].append(own(dest.name))
                } else {
                    wildcardDestinations.append(own(dest.name))
                }
            }
            // Entering a compound state enters its initial child; being in a child is being in its parent.
            for case .compound(let compound) in file.states {
                let first = compound.children.first { $0.kind == .`init` } ?? compound.children.first
                successors[compound.name, default: []].append(contentsOf: [first?.name].compactMap { $0 })
                for child in compound.children {
                    successors[child.name, default: []].append(compound.name)
                }
                for t in compound.innerTransitions {
                    guard case .state(let ref) = t.source, let dest = t.destination else { continue }
                    successors[own(ref.name), default: []].append(own(dest.name))
                }
            }

            // A wildcard transition leaves every state, the initial one included, so its destination is reachable.
            var reachable: Set<String> = [initState.name]
            var queue = [initState.name]
            for destName in wildcardDestinations where reachable.insert(destName).inserted {
                queue.append(destName)
            }
            var next = 0
            while next < queue.count {
                let current = queue[next]
                next += 1
                for destName in successors[current, default: []] where reachable.insert(destName).inserted {
                    queue.append(destName)
                }
            }

            for name in stateNames where !reachable.contains(name) {
                diagnostics.append(Diagnostic(
                    severity: .warning,
                    code: .unreachableState,
                    message: "Unreachable state: \(name)"
                ))
            }
        }

        // 7. Dead states intentionally omitted to keep diagnostics clean

        return diagnostics
    }

    /// Throws if any error-severity diagnostics are present.
    ///
    /// - Throws: `UrkelValidationError` for the first error-severity diagnostic (typed throws, SE-0413).
    public static func validateThrowing(_ file: UrkelFile) throws(UrkelValidationError) {
        let errors = validate(file).filter { $0.severity == .error }
        if let first = errors.first {
            throw UrkelValidationError(first.message)
        }
    }

    // MARK: - Private helpers

    /// What `@snapshot` and `@observable` need from the rest of the machine.
    private static func checkModifiers(of file: UrkelFile, diagnostics: inout [Diagnostic]) {
        func report(_ message: String) {
            diagnostics.append(Diagnostic(severity: .error, code: .invalidModifier, message: message))
        }

        if file.isPure {
            if file.isObservable {
                report("A @pure machine is already a value that SwiftUI can hold in '@State'. Remove '@observable'")
            }
            return
        }
        if !file.hasSnapshot { report("'@observable' shows the machine's snapshot. Add '@snapshot'") }

        var transitions = file.transitionStmts
        for case .compound(let compound) in file.states { transitions += compound.innerTransitions }
        var machines = transitions.compactMap { $0.fork?.machine }
        for case .machine(let name) in file.reactiveStmts.map(\.source.target) { machines.append(name) }
        if let machine = machines.first {
            report("A snapshot can't hold the sub-machine '\(machine)'. Remove '@snapshot', or the sub-machine")
        }

        // The names that the modifiers add next to the events.
        let reserved = ["snapshot"] + (file.isObservable ? ["isBusy"] : [])
        for name in reserved where transitions.contains(where: { $0.event.summary == name }) {
            report("The event '\(name)' has the name of a generated property. Rename it")
        }
    }

    /// A `@pure` machine only moves between states. What it would otherwise ignore is an error.
    private static func checkPurity(of file: UrkelFile, diagnostics: inout [Diagnostic]) {
        func report(_ message: String) {
            diagnostics.append(Diagnostic(severity: .error, code: .impureMachine, message: message))
        }
        func reject(_ feature: String) {
            report("A @pure machine can't have \(feature). Remove it, or remove '@pure'")
        }

        if let context = file.contextType {
            report("A @pure machine has no context. Keep the data of '\(context)' in the states, or remove '@pure'")
        }
        for hook in file.entryExitHooks { reject("a hook: '@\(hook.hook.rawValue) \(hook.state.name)'") }
        for reaction in file.reactiveStmts {
            let target = switch reaction.source.target {
            case .machine(let name): name
            case .region(let parallel, let region): "\(parallel).\(region)"
            }
            reject("a reaction: '@on \(target)'")
        }

        var params = Dictionary(file.simpleStates.map { ($0.name, $0.params) }, uniquingKeysWith: { first, _ in first })
        var transitions = file.transitionStmts
        for case .compound(let compound) in file.states {
            transitions += compound.innerTransitions
            for child in compound.children {
                params[child.name] = compound.params + child.params
                params["\(compound.name).\(child.name)"] = compound.params + child.params
            }
            let initial = compound.children.first { $0.kind == .`init` } ?? compound.children.first
            params[compound.name] = initial.flatMap { params[$0.name] } ?? []
        }
        for transition in transitions {
            let source = switch transition.source {
            case .state(let ref): ref.name
            case .wildcard: "*"
            }
            let name = "'\(source) \(transition.arrow == .internal ? "-*>" : "->") \(transition.event.summary)'"
            if transition.arrow == .internal {
                reject("an in-place transition: \(name)")
                continue
            }
            if transition.guard != nil { reject("a guard: \(name)") }
            if transition.action != nil { reject("an action: \(name)") }
            if transition.fork != nil { reject("a sub-machine: \(name)") }
            switch transition.event {
            case .timer: reject("a timer: \(name)")
            case .always: reject("'always': \(name)")
            case .event(let event):
                guard let destination = transition.destination?.name, let kept = params[destination] else { continue }
                for param in event.params where !kept.contains(where: { $0.label == param.label && $0.typeExpr == param.typeExpr }) {
                    report(
                        "\(name) loses '\(param.label)'. Add '\(param.label): \(param.typeExpr)' to '\(destination)', or remove it from the event")
                }
            }
        }
    }

    private static func collectStateNames(
        from states: [StateDecl],
        into names: inout [String],
        seen: inout Set<String>,
        diagnostics: inout [Diagnostic]
    ) {
        for decl in states {
            let name: String
            switch decl {
            case .simple(let s):
                name = s.name
                if seen.contains(name) {
                    diagnostics.append(Diagnostic(
                        severity: .error,
                        code: .duplicateStateName,
                        message: "Duplicate state declaration: \(name)"
                    ))
                } else {
                    seen.insert(name)
                    names.append(name)
                }
            case .compound(let c):
                name = c.name
                if seen.contains(name) {
                    diagnostics.append(Diagnostic(
                        severity: .error,
                        code: .duplicateStateName,
                        message: "Duplicate state declaration: \(name)"
                    ))
                } else {
                    seen.insert(name)
                    names.append(name)
                }
                // Also collect children
                for child in c.children {
                    let childName = child.name
                    if seen.contains(childName) {
                        diagnostics.append(Diagnostic(
                            severity: .error,
                            code: .duplicateStateName,
                            message: "Duplicate state declaration: \(childName)"
                        ))
                    } else {
                        seen.insert(childName)
                        names.append(childName)
                    }
                }
            }
        }
    }
}

extension EventOrTimer {
    fileprivate var summary: String {
        switch self {
        case .event(let event): event.name
        case .timer: "after"
        case .always: "always"
        }
    }
}
