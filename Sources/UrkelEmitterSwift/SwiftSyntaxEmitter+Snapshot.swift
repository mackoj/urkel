import UrkelAST

// What `@snapshot` and `@observable` add to a machine with effects: its state as a value, and a class that owns it.
// `UrkelValidator` rejects `@snapshot` on a machine with sub-machines, and `@observable` without `@snapshot`.

extension SwiftSyntaxEmitter {
    // MARK: - @snapshot

    func emitSnapshot(for file: EmitPlan) -> String {
        let machineTN = typeName(from: file.machineName)
        let snapshotT = snapshotTypeName(for: file.machineName)
        let stateT = stateEnumTypeName(for: file.machineName)
        let states = erasedOrigins(in: file).flatMap(\.children)
        let cases = states.map { state, _ in
            "        case \(stateCaseName(for: state.name))\(state.params.isEmpty ? "" : "(\(parameterList(state.params)))")"
        }
        let fields = [Parameter(label: "state", typeExpr: "State")]
            + [file.contextType].compactMap { $0 }.map { Parameter(label: "context", typeExpr: $0) }
            + file.historyStates.map { Parameter(label: historyProperty($0), typeExpr: historyTypeName($0, in: file)) }
        let defaults = Dictionary(
            file.historyStates.map { (historyProperty($0), " = \(initialHistory($0))") }, uniquingKeysWith: { first, _ in first })
        let inputs = fields.map { "\(argument($0)): \($0.typeExpr)\(defaults[$0.label] ?? "")" }.joined(separator: ", ")
        return """
            // MARK: - \(machineTN) Snapshot

            /// The state of a \(machineTN) machine as a value, to show, compare or save.
            ///
            /// `\(stateT).snapshot` takes one, and `\(clientTypeName(for: file.machineName)).restore(_:)` restarts a machine from it.
            public struct \(snapshotT): Codable, Equatable, Sendable {
                /// A state, with its data. A nested state has its own name only.
                public enum State: Codable, Equatable, Sendable {
            \(cases.joined(separator: "\n"))
                }

            \(fields.map { "    public var \($0.label): \($0.typeExpr)" }.joined(separator: "\n"))

                public init(\(inputs)) {
            \(fields.map { "        self.\($0.label) = \($0.label)" }.joined(separator: "\n"))
                }
            }

            extension \(stateT) {
                /// Where the machine is, as a value.
                public var snapshot: \(snapshotT) {
            \(snapshotSwitch(for: file))
                }
            }

            extension \(clientTypeName(for: file.machineName)) {
                /// A machine where `snapshot` left it. No effect, hook or action runs, and no timer is started.
                public func restore(_ snapshot: \(snapshotT)) -> \(stateT) {
                    switch snapshot.state {
            \(states.map { restoreArm($0, origin: $1, in: file) }.joined(separator: "\n"))
                    }
                }
            }
            """
    }

    private func snapshotSwitch(for file: EmitPlan) -> String {
        func arm(_ state: SimpleStateDecl, pad: String) -> String {
            let name = stateCaseName(for: state.name)
            let data = state.params.map { "\(argument($0)): _machine.\($0.label)" }.joined(separator: ", ")
            let value = ".\(name)\(data.isEmpty ? "" : "(\(data))")"
            let context = (file.contextType == nil ? "" : ", context: _machine._context")
                + file.historyStates.map(historyProperty).map { ", \($0): _machine._\($0)" }.joined()
            // An unused binding is a warning.
            let binding = data.isEmpty && context.isEmpty ? "" : "(let _machine)"
            return """
                \(pad)case .\(name)\(binding):
                \(pad)    return \(snapshotTypeName(for: file.machineName))(state: \(value)\(context))
                """
        }
        let arms = file.states.map { state -> String in
            switch state {
            case .simple(let simple): return arm(simple, pad: "        ")
            case .compound(let compound):
                return """
                            case .\(stateCaseName(for: compound.name))(let _inner):
                                switch _inner {
                    \(compound.children.map { arm($0, pad: "            ") }.joined(separator: "\n"))
                                }
                    """
            }
        }
        return """
                    switch self {
            \(arms.joined(separator: "\n"))
                    }
            """
    }

    private func restoreArm(_ state: SimpleStateDecl, origin: Origin, in file: EmitPlan) -> String {
        // Bound by position to names of our own: a label could hide `snapshot`.
        let values = state.params.indices.map { "_value\($0)" }
        let binding = values.isEmpty ? "" : "(\(values.map { "let \($0)" }.joined(separator: ", ")))"
        var arguments: [String] = []
        if file.contextType != nil { arguments.append("_context: snapshot.context") }
        if !file.statesWithData.isEmpty {
            let data = zip(state.params, values).map { "\(argument($0)): \($1)" }.joined(separator: ", ")
            arguments.append("_stateData: \(data.isEmpty ? ".none" : ".\(stateDataCaseName(for: state.name))(\(data))")")
        }
        arguments += file.historyStates.map(historyProperty).map { "_\($0): snapshot.\($0)" }
        arguments.append("_effects: effects")
        if state.kind != .final { arguments += outputArguments(entering: origin, in: file) }
        return """
                    case .\(stateCaseName(for: state.name))\(binding):
                        return \(origin.wrap("\(machineType(origin, in: file))(\(arguments.joined(separator: ", ")))"))
            """
    }

    // MARK: - @observable

    func emitModel(for file: EmitPlan) -> String {
        let machineTN = typeName(from: file.machineName)
        let modelT = modelTypeName(for: file.machineName)
        let stateT = stateEnumTypeName(for: file.machineName)
        let snapshotT = snapshotTypeName(for: file.machineName)
        let events = combinedMethods(in: file).map { method in
            """
                /// \(method.doc)
                public func \(method.name)(\(parameterList(method.list))) async throws {
                    try await _run { \(method.effects.isEmpty ? "" : "try await ")$0.\(method.name)(\(forwarded(method.list))) }
                }
            """
        }
        let outputs = combinedOutputs(in: file).map { output in
            """
                /// \(output.doc) While an event runs, throws `Busy`.
                public func \(output.name)() throws -> \(output.type) {
                    guard let stream = try _state?.\(output.name)() else { throw Busy() }
                    return stream
                }
            """
        }
        return """
            // MARK: - \(machineTN) Model

            /// Owns a \(machineTN) machine for SwiftUI: a view shows `snapshot` and sends events.
            ///
            /// One event runs at a time. Another one sent in the meantime throws `Busy` and does nothing.
            @available(macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, *)
            @MainActor
            @Observable
            public final class \(modelT) {
                /// Another event was still running. This one did nothing.
                public struct Busy: Error, Hashable, Sendable {}

                /// Where the machine is. While an event runs, where it was before.
                public private(set) var snapshot: \(snapshotT)
                /// Whether an event is running.
                public private(set) var isBusy = false

                /// Nil while an event runs.
                @ObservationIgnored private var _state: \(stateT)?

                public init(_ state: consuming \(stateT)) {
                    snapshot = state.snapshot
                    _state = consume state
                }

            \((events + outputs).joined(separator: "\n\n"))

                private func _run(_ event: (inout \(stateT)) async throws -> Void) async throws {
                    guard var current = _state.take() else { throw Busy() }
                    isBusy = true
                    let result: Result<Void, any Error>
                    do {
                        try await event(&current)
                        result = .success(())
                    } catch {
                        result = .failure(error)
                    }
                    snapshot = current.snapshot
                    _state = consume current
                    isBusy = false
                    try result.get()
                }
            }
            """
    }
}
