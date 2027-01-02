import UrkelAST

// Output events: `Active -*> progress(pct: Float)`, without an action, is a stream of values for whoever listens.
//
// The user's effect makes each stream. The machine only says how long it lasts: an object that it holds while it is in the
// state ends the streams when the machine leaves, or goes away.
// Those of `* -*> progress(…)` belong to the whole machine: each transition hands them on, until a final state.

extension SwiftSyntaxEmitter {
    /// What a listener receives: the value, several ones as a tuple, or `Void`.
    func outputType(_ params: [Parameter]) -> String {
        params.count == 1 ? "AsyncStream<\(params[0].typeExpr)>" : "AsyncStream<(\(parameterList(params)))>"
    }

    func outputsTypeName(for file: EmitPlan) -> String { "_\(typeName(from: file.machineName))Outputs" }

    /// `activeOutputs`, for the compound state `Active`.
    func outputsName(of compound: String) -> String { "\(UrkelAST.stateCaseName(for: compound))Outputs" }

    /// The streams of `*`. The name can't be the one of a compound state, which ends with `Outputs`.
    var machineOutputsProperty: String { "_outputsUntilFinal" }

    /// The machine's properties: one per compound state with output events, one for the other states, and one for `*`.
    func outputProperties(in file: EmitPlan) -> [String] {
        file.compoundStatesWithOutputs.map { "_\(outputsName(of: $0.name))" } + (file.hasSimpleOutputs ? ["_outputs"] : [])
            + (file.hasMachineOutputs ? [machineOutputsProperty] : [])
    }

    /// The arguments that start the streams of `phase`. Those of `*` go on, and so do those of the parent between two nested
    /// states: `receiver` is where to read them from, or nil for a new machine.
    func outputArguments(
        entering phase: Origin, from receiver: String? = nil, stayingInParent: Bool = false, in file: EmitPlan
    ) -> [String] {
        var arguments: [String] = []
        if let parent = phase.parent, file.outputStateNames.contains(parent) {
            let name = "_\(outputsName(of: parent))"
            arguments.append("\(name): \(stayingInParent ? "\(receiver ?? "")\(name)" : "\(outputsTypeName(for: file))()")")
        }
        if let own = phase.hookNames.last, file.outputStateNames.contains(own) {
            arguments.append("_outputs: \(outputsTypeName(for: file))()")
        }
        if file.hasMachineOutputs, !phase.isFinal {
            let name = machineOutputsProperty
            arguments.append("\(name): \(receiver.map { "\($0)\(name)" } ?? "\(outputsTypeName(for: file))()")")
        }
        return arguments
    }

    func outputsType(for file: EmitPlan) -> String {
        """
        /// The output streams of a state, or of the whole machine. They end when the machine leaves it, or is released.
        actor \(outputsTypeName(for: file)) {
            private var pumps: [Int: Task<Void, Never>] = [:]
            private var count = 0
            private var isFinished = false

            /// The values of `source`, until the state is over.
            nonisolated func stream<Value: Sendable>(_ source: AsyncStream<Value>) -> AsyncStream<Value> {
                let (stream, continuation) = AsyncStream<Value>.makeStream()
                let pump = Task {
                    for await value in source { continuation.yield(value) }
                    continuation.finish()
                }
                continuation.onTermination = { _ in pump.cancel() }
                Task { [weak self] in
                    guard let id = await self?.add(pump) else { return pump.cancel() }
                    await pump.value
                    await self?.remove(id)
                }
                return stream
            }

            nonisolated func finish() { Task { await end() } }

            deinit { for pump in pumps.values { pump.cancel() } }

            private func add(_ pump: Task<Void, Never>) -> Int? {
                guard !isFinished else { return nil }
                count += 1
                pumps[count] = pump
                return count
            }

            private func remove(_ id: Int) { pumps[id] = nil }

            private func end() {
                isFinished = true
                for pump in pumps.values { pump.cancel() }
            }
        }

        """
    }

    /// The methods of one phase.
    func outputMethods(_ transitions: [TransitionStmt], from origin: Origin, in file: EmitPlan) -> [String] {
        guard !file.outputs.isEmpty else { return [] }
        var seen: [EventDecl] = []
        return transitions.compactMap { transition in
            guard transition.isOutputEvent, case .event(let event) = transition.event, !seen.contains(event),
                case .state(let ref) = transition.source
            else { return nil }
            seen.append(event)
            let isParents = ref.name == origin.parent
            let isMachines = file.isMachineOutput(event, of: ref.name)
            let property = isMachines ? machineOutputsProperty : isParents ? "_\(outputsName(of: ref.name))" : "_outputs"
            let end = isMachines ? "reaches a final state" : "leaves `\(isParents ? ref.name : origin.name)`"
            let doc = transition.docComments.isEmpty
                ? ["The `\(unescaped(event.name))` values, until the machine \(end)."]
                : transition.docComments.map(\.text)
            let source = "_effects.\(event.name)(\(file.contextType == nil ? "" : "_context"))"
            return """
                \(doc.map { "    /// \($0)" }.joined(separator: "\n"))
                    public borrowing func \(event.name)() -> \(outputType(event.params)) {
                        \(property)?.stream(\(source)) ?? AsyncStream { $0.finish() }
                    }
                """
        }
    }

    /// An output event, for whichever phase the machine is in.
    struct CombinedOutput {
        let name: String
        let type: String
        let doc: String
        let body: String
    }

    func combinedOutputs(in file: EmitPlan) -> [CombinedOutput] {
        file.outputs.map { event in
            CombinedOutput(
                name: event.name, type: outputType(event.params),
                doc: """
                    The `\(unescaped(event.name))` values, until the machine \(file.isMachineOutput(event) ? "reaches a final state" : "leaves the state that sends them"). Throws `\(refusalTypeName(for: file.machineName))` in a phase that doesn't.
                    """,
                body: erasedSwitch(fallback: "throw _refusal(of: .\(event.name))", in: file) { state, child, _ in
                    candidates(state, child, in: file).contains { $0.isOutputEvent && $0.event == .event(event) }
                        ? ["return _machine.\(event.name)()"] : nil
                })
        }
    }

    func emitCombinedOutput(_ output: CombinedOutput) -> String {
        """
            /// \(output.doc)
            public borrowing func \(output.name)() throws -> \(output.type) {
        \(output.body)
            }
        """
    }
}
