import UrkelAST

// A `@pure` machine: its phases carry their data, its transitions are synchronous, and its combined state can be copied.
// `UrkelValidator` rejects everything that would need an effect, so nothing here looks for one.

extension SwiftSyntaxEmitter {
    func emitPureMachine(for file: EmitPlan) -> String {
        [
            emitPurePhases(for: file), emitPureInnerStates(for: file), emitPureStruct(for: file),
            emitPureTransitions(for: file), emitRefusal(for: file), emitPureState(for: file),
        ].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    func pureClientNote(for file: EmitPlan) -> String {
        """
        //
        // `\(typeName(from: file.machineName))` is `@pure`: it has no effects, so it needs no client. Start with
        // `\(stateEnumTypeName(for: file.machineName))(…)` or `\(machineTypeName(for: file.machineName))(…)`.

        """
    }

    /// A `@snapshot` of a value is the value itself: it only has to be `Codable`.
    private func valueConformances(in file: EmitPlan) -> String {
        file.hasSnapshot ? "Codable, Equatable, Sendable" : "Equatable, Sendable"
    }

    // MARK: - Phases

    private func emitPurePhases(for file: EmitPlan) -> String {
        func phase(_ state: SimpleStateDecl, indent: Int) -> String {
            let pad = String(repeating: " ", count: indent)
            let properties = state.params.map { "\(pad)    public let \($0.label): \($0.typeExpr)\n" }.joined()
            let assignments = state.params.map { "self.\($0.label) = \($0.label)" }.joined(separator: "; ")
            return """
                \(docLines(state.docComments.map(\.text) + phaseDoc(for: state.kind), indent: indent))\(pad)public struct \(phaseName(state.name)): \(valueConformances(in: file)) {
                \(properties)\(pad)    fileprivate init(\(parameterList(state.params))) {\(assignments.isEmpty ? "" : " \(assignments) ")}
                \(pad)}
                """
        }
        let phases = file.states.map { state -> String in
            switch state {
            case .simple(let state):
                return phase(state, indent: 4)
            case .compound(let compound):
                return """
                    \(docLines(compound.docComments.map(\.text), indent: 4))    public enum \(phaseName(compound.name)) {
                    \(compound.children.map { phase($0, indent: 8) }.joined(separator: "\n"))
                        }
                    """
            }
        }
        let machineTN = typeName(from: file.machineName)
        return """
            // MARK: - \(machineTN) Phases

            /// The phases of a \(machineTN) machine, with the data that each one carries. Only the machine\(file.hasSnapshot ? " or a decoder" : "") creates them.
            public enum \(phaseNamespaceName(for: file.machineName)) {
            \(phases.joined(separator: "\n"))
            }
            """
    }

    // MARK: - Typed machine

    private func emitPureStruct(for file: EmitPlan) -> String {
        let machineTN = typeName(from: file.machineName)
        let machineT = machineTypeName(for: file.machineName)
        let documentation = file.docComments.isEmpty ? [] : file.docComments.map(\.text) + [""]
        var parts = ["""
            // MARK: - \(machineTN) State Machine

            \(docLines(documentation, indent: 0))/// A type-safe, move-only \(machineTN) state machine, without effects.
            ///
            /// The phase is the `Phase` type parameter, and each phase has only its own transitions: an invalid one doesn't
            /// compile. To store a machine or to copy it, use `\(stateEnumTypeName(for: file.machineName))`.
            public struct \(machineT)<Phase: Sendable>: ~Copyable, Sendable {
                fileprivate let _data: Phase

                fileprivate init(_data: Phase) { self._data = _data }
            }
            """]
        if let state = file.initState {
            let phase = phasePath(for: state.name, in: file)
            parts.append("""
                extension \(machineT) where Phase == \(phase) {
                    /// A new machine, in `\(state.name)`.
                    public init(\(parameterList(state.params))) {
                        self.init(_data: \(phase)(\(forwarded(state.params))))
                    }
                }
                """)
        }
        for state in file.statesWithData {
            let properties = state.params.map {
                "    public var \($0.label): \($0.typeExpr) { _data.\($0.label) }"
            }
            parts.append("""
                extension \(machineT) where Phase == \(phasePath(for: state.name, in: file)) {
                \(properties.joined(separator: "\n"))
                }
                """)
        }
        return parts.joined(separator: "\n\n")
    }

    private func emitPureTransitions(for file: EmitPlan) -> String {
        erasedOrigins(in: file).flatMap { state, children in
            children.compactMap { child, origin -> String? in
                var seen: [EventDecl] = []
                let methods = candidates(state, child, in: file).compactMap { transition -> String? in
                    guard case .event(let event) = transition.event, !seen.contains(event) else { return nil }
                    seen.append(event)
                    return pureTransition(transition, event: event, from: origin, in: file)
                }
                guard !methods.isEmpty else { return nil }
                return """
                    extension \(machineTypeName(for: file.machineName)) where Phase == \(origin.phase) {
                    \(methods.joined(separator: "\n\n"))
                    }
                    """
            }
        }.joined(separator: "\n\n")
    }

    private func pureTransition(_ transition: TransitionStmt, event: EventDecl, from origin: Origin, in file: EmitPlan)
        -> String?
    {
        guard let name = transition.destination?.name, let next = destination(name, in: file) else { return nil }
        let params = pureParameters(of: event, to: name, from: origin, in: file)
        let data = next.params.map { param in
            "\(argument(param)): \(params.contains { $0.label == param.label } ? "" : "_data.")\(param.label)"
        }
        let doc = transition.docComments.isEmpty
            ? ["Transitions from `\(origin.name)` to `\(name)`."] : transition.docComments.map(\.text)
        return """
            \(docLines(doc, indent: 4))    public consuming func \(event.name)(\(parameterList(params))) -> \(machineType(next, in: file)) {
                    .init(_data: \(next.phase)(\(data.joined(separator: ", "))))
                }
            """
    }

    /// The event's own values, then the data of the destination that the phase doesn't have either.
    private func pureParameters(of event: EventDecl, to destination: String, from origin: Origin, in file: EmitPlan)
        -> [Parameter]
    {
        signature([Move(destination: destination, params: event.params)], params: event.params, from: origin, in: file)
    }

    // MARK: - Combined state

    private func emitPureInnerStates(for file: EmitPlan) -> String {
        file.compoundStates.map { compound in
            let cases = compound.children.map {
                "    case \(stateCaseName(for: $0.name))(\(phasePath(for: "\(compound.name).\($0.name)", in: file)))"
            }
            return """
                // MARK: - \(typeName(from: file.machineName)) \(typeName(from: compound.name)) Inner State

                public enum \(innerStateEnumName(for: compound.name, machineName: file.machineName)): \(valueConformances(in: file)) {
                \(cases.joined(separator: "\n"))
                }
                """
        }.joined(separator: "\n\n")
    }

    private func emitPureState(for file: EmitPlan) -> String {
        let machineTN = typeName(from: file.machineName)
        let stateT = stateEnumTypeName(for: file.machineName)
        let cases = file.states.map { state in
            let data = switch state {
            case .simple(let simple): phasePath(for: simple.name, in: file)
            case .compound(let compound): innerStateEnumName(for: compound.name, machineName: file.machineName)
            }
            return "    case \(stateCaseName(for: state.name))(\(data))"
        }
        var members: [String] = []
        if let state = file.initState {
            let wrapped = origin(state, in: file).wrap("\(phasePath(for: state.name, in: file))(\(forwarded(state.params)))")
            members.append("""
                    /// A new machine, in `\(state.name)`.
                    public init(\(parameterList(state.params))) { self = \(wrapped) }
                """)
        }
        for (_, origin) in erasedOrigins(in: file).flatMap({ $0.children }) {
            members.append("""
                    public init(_ machine: consuming \(machineType(origin, in: file))) { self = \(origin.wrap("machine._data")) }
                """)
        }
        members += combinedEvents(in: file).map { pureEvent($0, in: file) }
        return """
            // MARK: - \(machineTN) Combined State

            /// A \(machineTN) machine whose phase is known only at run time: a value to store, copy and compare.
            ///
            /// Each event changes it in place. One that the phase doesn't handle throws `\(refusalTypeName(for: file.machineName))` and changes nothing.
            public enum \(stateT): \(valueConformances(in: file)) {
            \(cases.joined(separator: "\n"))

            \(members.joined(separator: "\n\n"))
            }
            """
    }

    private func pureEvent(_ events: [EventDecl], in file: EmitPlan) -> String {
        var list = events[0].params
        let eventName = events[0].name
        let machineT = machineTypeName(for: file.machineName)
        let arms = erasedSwitch(binding: "_data", fallback: "throw _refusal(of: .\(eventName))", in: file) { state, child, origin in
            let transition = candidates(state, child, in: file).first { transition in events.contains { transition.event == .event($0) } }
            guard case .event(let event)? = transition?.event, let name = transition?.destination?.name, let next = destination(name, in: file) else { return nil }
            let params = pureParameters(of: event, to: name, from: origin, in: file)
            for param in params where !list.contains(where: { $0.label == param.label }) { list.append(param) }
            return ["self = \(next.wrap("\(machineT)(_data: _data).\(event.name)(\(forwarded(params)))._data"))"]
        }
        let refusal = refusalTypeName(for: file.machineName)
        return """
                /// Sends `\(eventName)`. Throws `\(refusal)` in a phase that doesn't handle it.
                public mutating func \(eventName)(\(parameterList(list))) throws(\(refusal)) {
            \(arms)
                }
            """
    }
}
