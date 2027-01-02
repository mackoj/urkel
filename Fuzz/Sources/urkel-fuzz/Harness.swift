import UrkelAST

/// Writes the Swift that drives a generated machine and returns the same trace as `Model.Run`.
struct Harness {
    let model: Model

    private var name: String { model.file.machineName }
    private var hasContext: Bool { model.file.contextType != nil }
    private var initial: Model.Phase? { model.phases.first { $0.path == model.file.initState?.name } }

    /// The ways to run the machine: through its combined state and, with `@observable`, through its model.
    static func modes(of file: UrkelFile) -> [String] { file.isObservable ? ["state", "model"] : ["state"] }

    func source() -> String {
        """
        import Foundation

        \(position)

        \(Self.modes(of: model.file).map(run).joined(separator: "\n\n"))

        """
    }

    /// `name` in Swift code: some of `MachineWriter.oddNames` are keywords.
    private func code(_ name: String) -> String {
        ["in", "defer", "default", "continue", "init", "repeat", "return", "is", "self", "where"].contains(name) ? "`\(name)`" : name
    }

    // MARK: - Running

    private func run(_ mode: String) -> String {
        let start = (initial?.data ?? []).map { "\($0.label): first.\(code($0.label))" }.joined(separator: ", ")
        let isModel = mode == "model"
        var lines: [String] = []
        if model.file.isPure {
            lines.append("var state = \(name)State(\(start))")
        } else {
            let ignored = (initial?.data ?? []).map { _ in "_" }.joined(separator: ", ")
            let context = "context: { \(ignored.isEmpty ? "" : "\(ignored) in ")FuzzContext() }, "
            let sub = MachineWriter.subMachine
            let machines = model.file.imports.contains { $0.name == sub }
                && (model.file.transitionStmts + innerTransitions).contains { $0.fork != nil } || !model.file.reactiveStmts.isEmpty
                ? ["make\(sub): { log.note(\"make\(sub)()\"); return \(sub)State(\(sub)Client().start()) }"] : []
            let arguments = ([start].filter { !$0.isEmpty } + machines).joined(separator: ", ")
            lines.append("var effects = \(name)Effects()")
            lines += model.effects().map(assignment)
            lines.append("let client = \(name)Client(\(hasContext ? context : "")effects: effects)")
            let state = "\(name)State(client.start(\(arguments)))"
            lines.append("var state = \(isModel ? "\(name)Model(\(state))" : state)")
        }
        lines.append("log.note(position\(name)(state\(isModel ? ".snapshot" : "")))")
        if !model.outputs().isEmpty { lines.append("var hear: () async -> String = { \"nothing\" }") }
        lines.append("for step in script.split(separator: \" \") {")
        lines += body(isModel: isModel).map { "    \($0)" }
        lines.append("    log.note(position\(name)(state\(isModel ? ".snapshot" : "")))")
        lines.append("}")
        lines.append("return log.lines")
        return """
            @MainActor
            func run\(name)\(mode)(_ seed: UInt64, _ first: Values, _ script: String) async -> [String] {
                let log = Recorder(seed: seed)
            \(lines.map { "    \($0)" }.joined(separator: "\n"))
            }
            """
    }

    private var innerTransitions: [TransitionStmt] {
        model.file.states.flatMap { state -> [TransitionStmt] in if case .compound(let compound) = state { compound.innerTransitions } else { [] } }
    }

    private func body(isModel: Bool) -> [String] {
        var lines: [String] = []
        if model.file.hasSnapshot {
            lines += ["if step == \"restore\" {", "    do {"]
            if model.file.isPure {
                lines += ["        let copy = try reread(state)", "        if copy != state { log.note(\"= restored another\") }", "        state = copy"]
            } else {
                lines += [
                    "        let snapshot = state.snapshot", "        let copy = try reread(snapshot)",
                    "        if copy != snapshot { log.note(\"= restored another\") }",
                    "        state = \(isModel ? "\(name)Model(client.restore(copy))" : "client.restore(copy)")",
                ]
            }
            lines += ["        log.note(\"= restored\")", "    } catch { log.note(\"= not restored: \\(error)\") }"]
            lines += ["    log.note(position\(name)(state\(isModel ? ".snapshot" : "")))", "    continue", "}"]
        }
        let timers = model.timerStarts()
        if !timers.isEmpty {
            lines.append("if step == \"timers\" {")
            lines += timers.map { isModel ? "    try? await state.\($0) {}" : "    state.\($0) {}" }
            lines += ["    log.note(position\(name)(state\(isModel ? ".snapshot" : "")))", "    continue", "}"]
        }
        let outputs = model.outputs()
        if !outputs.isEmpty {
            lines += ["if step.hasPrefix(\"listen\") {", "    do {", "        switch parse(step).method {"]
            for (index, output) in outputs.enumerated() {
                let values = output.params.count == 1
                    ? "text(value)" : "[\(output.params.map { "text(value.\(code($0.label)))" }.joined(separator: ", "))].joined(separator: \", \")"
                lines += [
                    "        case \(index):",
                    "            var iterator = try state.\(code(output.name))().makeAsyncIterator()",
                    "            hear = {",
                    "                guard let \(output.params.isEmpty ? "_" : "value") = await iterator.next(isolation: #isolation) else { return \"= the end\" }",
                    "                return \"= heard \" + \(output.params.isEmpty ? "\"\"" : values)",
                    "            }",
                ]
            }
            lines += [
                "        default: log.note(\"= unknown step \\(step)\")", "        }",
                "    } catch let refusal as \(name)Refusal { log.note(\"= refused \\(refusal.event) \\(refusal.state)\")",
                "    } catch { log.note(\"= threw \\(error)\") }",
                "    log.note(position\(name)(state\(isModel ? ".snapshot" : "")))", "    continue", "}",
                "if step.hasPrefix(\"hear\") || step.hasPrefix(\"over\") {",
                "    if step.hasPrefix(\"hear\") { log.send(parse(step).values) }",
                "    log.note(await hear())",
                "    log.note(position\(name)(state\(isModel ? ".snapshot" : "")))", "    continue", "}",
            ]
        }
        lines += ["let (method, values) = parse(step)", "_ = values", "do {", "    switch method {"]
        for (index, method) in model.methods().enumerated() {
            let arguments = method.params.map { "\($0.label): values.\(code($0.label))" }.joined(separator: ", ")
            let isQuiet: Bool = if case .reaction = method.triggers[0] { true } else { false }
            let effects = model.file.isPure ? "try " : isQuiet && !isModel ? "await " : "try await "
            lines.append("    case \(index): \(effects)state.\(code(method.name))(\(arguments))")
        }
        let refusal = "catch let refusal as \(name)Refusal { log.note(\"= refused \\(refusal.event) \\(refusal.state)\") }"
        lines += ["    default: log.note(\"= unknown step \\(step)\")", "    }", "    log.note(\"= ok\")"]
        // A `@pure` machine throws nothing else, and its errors are typed.
        lines += model.file.isPure
            ? ["} catch { log.note(\"= refused \\(error.event) \\(error.state)\") }"]
            : ["} \(refusal)", "catch is FuzzError { log.note(\"= threw\") }", "catch { log.note(\"= threw \\(error)\") }"]
        return lines
    }

    private func assignment(_ effect: Model.Effect) -> String {
        if effect.kind == .output {
            let value = effect.params.count == 1
                ? "$0.\(code(effect.params[0].label))"
                : "(\(effect.params.map { "\($0.label): $0.\(code($0.label))" }.joined(separator: ", ")))"
            let type = effect.params.count == 1
                ? effect.params[0].typeExpr : "(\(effect.params.map { "\($0.label): \($0.typeExpr)" }.joined(separator: ", ")))"
            return """
                effects.\(code(effect.name)) = { \(hasContext ? "context in " : "")
                        _ = log.call("\(effect.name)", [\(hasContext ? "text(context.value)" : "")])
                        let (stream, continuation) = AsyncStream<\(type)>.makeStream()
                        log.onSend { \(effect.params.isEmpty ? "_ in " : "")continuation.yield(\(value)) }
                        return stream
                    }
                """
        }
        let inputs = (hasContext ? ["context"] : []) + effect.params.indices.map { "value\($0)" }
        let values = ((hasContext ? ["context.value"] : []) + effect.params.indices.map { "value\($0)" }).map { "text(\($0))" }
        let header = inputs.isEmpty ? "" : "\(inputs.joined(separator: ", ")) in "
        let call = "(\"\(effect.name)\", [\(values.joined(separator: ", "))])"
        let body = switch effect.kind {
        case .transition: "try log.perform\(call)\(hasContext ? "; return FuzzContext(value: context.value + 1)" : "")"
        case .guardian: "log.allows\(call)"
        case .action, .output: "_ = log.call\(call)"
        }
        return "effects.\(code(effect.name)) = { \(header)\(body) }"
    }

    // MARK: - Where the machine is

    private var position: String {
        func line(_ phase: Model.Phase, _ values: String, context: String) -> String {
            let data = phase.data.map { "\($0.label): \\(text(\(values)\(code($0.label))))" }.joined(separator: ", ")
            return "\"@ \(Model.lower(phase.name))(\(data))\(hasContext ? " \\(\(context))" : "")\""
        }
        if model.file.hasSnapshot, !model.file.isPure {
            let arms = model.phases.map { phase in
                let binding = phase.data.isEmpty ? "" : "(\(phase.data.map { "let \(code($0.label))" }.joined(separator: ", ")))"
                return "    case .\(code(Model.lower(phase.name)))\(binding): \(line(phase, "", context: "snapshot.context.value"))"
            }
            return """
                func position\(name)(_ state: borrowing \(name)State) -> String { position\(name)(state.snapshot) }

                func position\(name)(_ snapshot: \(name)Snapshot) -> String {
                    switch snapshot.state {
                \(arms.joined(separator: "\n"))
                    }
                }
                """
        }
        func arm(_ phase: Model.Phase) -> String {
            let isUsed = !phase.data.isEmpty || hasContext && !model.file.isPure
            let body = line(phase, "machine.", context: "machine.withContext { $0.value }")
            return "case .\(code(Model.lower(phase.name)))\(isUsed ? "(let machine)" : ""): \(body)"
        }
        if model.file.isPure {
            let arms = model.file.states.map { state in
                let phases = model.phases.filter { $0.path == state.name || $0.parent == state.name }
                guard phases.first?.parent != nil else { return phases.map { "    \(arm($0))" }.joined() }
                return "    case .\(code(Model.lower(state.name)))(let inner):\n        switch inner {\n"
                    + phases.map { "        \(arm($0))" }.joined(separator: "\n") + "\n        }"
            }
            return "func position\(name)(_ state: \(name)State) -> String {\n    switch state {\n\(arms.joined(separator: "\n"))\n    }\n}"
        }
        // Without a snapshot, through the accessors.
        let accesses = model.file.states.map { state in
            let phases = model.phases.filter { $0.path == state.name || $0.parent == state.name }
            let body: String
            if phases.first?.parent == nil {
                body = phases.map { phase in
                    let text = line(phase, "machine.", context: "machine.withContext { $0.value }")
                    return phase.data.isEmpty && !hasContext ? "_ in \(text)" : "machine in \(text)"
                }.joined()
            } else {
                body = "inner in\n        switch inner {\n" + phases.map { "        \(arm($0))" }.joined(separator: "\n") + "\n        }\n    "
            }
            return "    if let text = state.with\(state.name)({ \(body) }) { return text }"
        }
        return "func position\(name)(_ state: borrowing \(name)State) -> String {\n\(accesses.joined(separator: "\n"))\n    return \"nowhere\"\n}"
    }

    // MARK: - What every machine shares

    /// The sub-machine of the machines that have one.
    static let subMachine = """
        machine \(MachineWriter.subMachine)
        @states
          init Off
          state On
          final Gone
        @transitions
          Off -> flip -> On
          On -> flip -> Off
          * -> remove -> Gone
        """

    /// Each value of an event, for the step number `n`. The harness has the same in `Values`.
    static func values(_ n: Int) -> [String: String] {
        let values = [
            "p0": "\(n)", "p1": "s\(n)", "p2": "\(n % 2 == 0)", "p3": "\(n + 1000)", "p4": "[\"k\": \(n)]", "p5": "\(n + 2000)",
            "p6": "Optional(\(n + 3000))",
        ]
        let odd = values.compactMap { label, value in MachineWriter.oddNames[label].map { ($0, value) } }
        return values.merging(odd) { first, _ in first }
    }

    static let support = """
        import Foundation
        import Synchronization

        public struct FuzzContext: Codable, Equatable, Sendable {
            public var value = 0
            public init(value: Int = 0) { self.value = value }
        }

        struct FuzzError: Error {}

        struct Values {
            let p0: Int, p1: String, p2: Bool, p3: Int, p4: [String: Int], p5: Decimal, p6: Int?
            var `in`: Int { p0 }
            var state: String { p1 }
            var `where`: Int { p3 }
            var context: Decimal { p5 }
            var effects: Int? { p6 }
            init(_ n: Int) {
                (p0, p1, p2, p3, p4, p5, p6) = (n, "s\\(n)", n % 2 == 0, n + 1000, ["k": n], Decimal(n + 2000), n + 3000)
            }
        }

        /// The calls so far, and what they answer: the same as `Decisions`.
        final class Recorder: Sendable {
            private let trace = Mutex<(calls: UInt64, lines: [String])>((0, []))
            private let seed: UInt64

            init(seed: UInt64) { self.seed = seed }

            var lines: [String] { trace.withLock { $0.lines } }
            func note(_ line: String) { trace.withLock { $0.lines.append(line) } }

            func call(_ name: String, _ values: [String]) -> UInt64 {
                trace.withLock {
                    $0.calls += 1
                    $0.lines.append("\\(name)(\\(values.joined(separator: ", ")))")
                    return mix(seed &+ $0.calls)
                }
            }
            /// What the last listened output event does to send a value.
            private let sender = Mutex<(@Sendable (Values) -> Void)?>(nil)
            func onSend(_ send: @escaping @Sendable (Values) -> Void) { sender.withLock { $0 = send } }
            func send(_ values: Values) { sender.withLock { $0 }?(values) }

            func allows(_ name: String, _ values: [String]) -> Bool { call(name, values) % 2 == 0 }
            func perform(_ name: String, _ values: [String]) throws { if call(name, values) % 7 == 0 { throw FuzzError() } }

            private func mix(_ value: UInt64) -> UInt64 {
                var z = value
                z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
                z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
                return z ^ (z >> 31)
            }
        }

        func text<T>(_ value: T) -> String { String(describing: value) }

        func parse(_ step: Substring) -> (method: Int, values: Values) {
            let numbers = step.split(separator: ":").compactMap { Int($0) }
            return (numbers.first ?? -1, Values(numbers.last ?? 0))
        }

        func reread<T: Codable>(_ value: T) throws -> T { try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value)) }

        func report(_ id: String, _ lines: [String]) {
            FileHandle.standardOutput.write(Data((["## \\(id)"] + lines).joined(separator: "\\n").utf8 + [10]))
        }

        """
}
