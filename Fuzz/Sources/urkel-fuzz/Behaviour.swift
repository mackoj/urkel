import Foundation
import UrkelAST
import UrkelEmitterSwift
import UrkelParser
import UrkelValidation

/// Something that Urkel does wrong, and how to see it again.
struct Failure: Error, Codable {
    let command: String
    let title: String
    let details: String
}

/// A random machine, its generated Swift, and what it must do.
struct Subject {
    /// One run of the machine.
    struct Scenario {
        let id: String
        let call: String
        let script: String
        let expected: [String]
    }

    let seed: UInt64
    let name: String
    let text: String
    /// By file name.
    var sources: [String: String] = [:]
    var scenarios: [Scenario] = []

    init(seed: UInt64) throws(Failure) {
        self.seed = seed
        name = "M\(seed)"
        var writer = MachineWriter(seed: seed)
        text = writer.machine(named: name)
        do {
            let file = try UrkelParser.parse(text)
            let printed = UrkelParser().printFile(file)
            guard try UrkelParser.parse(printed) == file else {
                throw failure("Printing and parsing again gives another machine", "Printed:\n\(printed)")
            }
            let errors = UrkelValidator.validate(file).filter { $0.severity == .error }
            guard errors.isEmpty else { throw failure("A valid machine is refused", errors.map(\.message).joined(separator: "\n")) }
            let emitted = try SwiftSyntaxEmitter(accessLevel: seed % 4 == 0 ? .internal : .public).emit(file: file)
            let model = Model(file)
            sources = [
                "\(name)Machine.swift": emitted.stateMachine, "\(name)Client.swift": emitted.client,
                "\(name)Harness.swift": Harness(model: model).source(),
            ]
            try addScenarios(model)
        } catch let failure as Failure {
            throw failure
        } catch {
            throw failure("A valid machine isn't generated", "\(error.localizedDescription)")
        }
    }

    func failure(_ title: String, _ details: String) -> Failure {
        Failure(command: "machine \(seed)", title: title, details: "\(details)\n\n\(text)")
    }

    private mutating func addScenarios(_ model: Model) throws {
        let methods = model.methods()
        let hasTimers = !model.timerStarts().isEmpty
        let outputs = model.outputs()
        var random = SeededRandom(seed: seed &+ 1)
        for index in 0..<4 {
            let decisions = random.next()
            guard var run = Model.Run(model, decide: Decisions(seed: decisions), arguments: Harness.values(index)) else {
                throw failure("The machine has no initial state", "")
            }
            run.note(run.position)
            var script: [String] = []
            for step in 1...25 {
                if model.file.hasSnapshot, random.chance(8) {
                    script.append("restore")
                    run.restore()
                } else if hasTimers, random.chance(8) {
                    script.append("timers")
                } else if let listening = run.listening, listening.isOver || random.chance(20) {
                    script.append("\(listening.isOver ? "over" : "hear"):\(step * 10)")
                    run.hear(Harness.values(step * 10))
                } else if !outputs.isEmpty, random.chance(25) {
                    let sent = outputs.filter(run.sends)
                    let output = random.pick(sent.isEmpty || random.chance(15) ? outputs : sent)
                    script.append("listen:\(outputs.firstIndex(of: output) ?? 0)")
                    run.listen(to: output)
                } else {
                    // Mostly something that the phase handles.
                    let handled = methods.indices.filter { run.handles(methods[$0]) }
                    let method = random.pick(handled.isEmpty || random.chance(15) ? Array(methods.indices) : handled)
                    script.append("\(method):\(step * 10)")
                    run.send(methods[method], Harness.values(step * 10))
                }
                run.note(run.position)
            }
            for mode in Harness.modes(of: model.file) {
                scenarios.append(Scenario(
                    id: "\(name) \(mode) \(index)", call: "run\(name)\(mode)(\(decisions), Values(\(index)), \"\(script.joined(separator: " "))\")",
                    script: script.enumerated().map { "\($0.offset + 1) \($0.element)" }.joined(separator: ", "), expected: run.trace))
            }
        }
    }

    /// The first difference, if any. A machine that stopped has no trace.
    func difference(_ traces: [String: [String]]) -> Failure? {
        for scenario in scenarios {
            guard let actual = traces[scenario.id] else { return failure("The machine crashed or hung in run '\(scenario.id)'", scenario.call) }
            guard actual != scenario.expected else { continue }
            let index = zip(actual, scenario.expected).enumerated().first { $0.element.0 != $0.element.1 }?.offset
                ?? min(actual.count, scenario.expected.count)
            func line(_ lines: [String]) -> String { index < lines.count ? lines[index] : "(the end)" }
            return failure(
                "The machine doesn't do what its file says, in run '\(scenario.id)'",
                """
                Before:
                \(scenario.expected[max(0, index - 8)..<index].map { "  \($0)" }.joined(separator: "\n"))
                Expected: \(line(scenario.expected))
                Actual:   \(line(actual))
                """)
        }
        return nil
    }
}

/// Compiles machines together, runs them and compares.
struct Batch {
    let folder: URL

    func check(_ subjects: [Subject]) async throws -> [Failure] {
        guard !subjects.isEmpty else { return [] }
        var sources = ["Support.swift": Harness.support]
        let sub = try SwiftSyntaxEmitter().emit(file: UrkelParser.parse(Harness.subMachine))
        sources["SubMachine.swift"] = sub.stateMachine
        sources["SubClient.swift"] = sub.client
        for subject in subjects { sources.merge(subject.sources) { first, _ in first } }
        let calls = subjects.flatMap(\.scenarios).map { "        report(\"\($0.id)\", await \($0.call))" }
        sources["Main.swift"] = "@main @MainActor struct Main {\n    static func main() async {\n\(calls.joined(separator: "\n"))\n    }\n}\n"
        let program = folder.appending(path: "machines").path
        let compiled = try await Tool.compile(sources, in: folder, ["-o", program])
        guard compiled.status == 0 else {
            // The other machines still have to run.
            let wrong = subjects.filter { !Tool.errors(in: compiled.output, about: $0.name).isEmpty }
            guard !wrong.isEmpty else {
                throw Failure(command: "machine \(subjects[0].seed)", title: "swiftc failed", details: compiled.output)
            }
            let names = Set(wrong.map(\.name))
            let failures = wrong.map { $0.failure("The generated Swift doesn't compile", Tool.errors(in: compiled.output, about: $0.name)) }
            return failures + (try await check(subjects.filter { !names.contains($0.name) }))
        }

        let ran = try await Tool.run([program], in: folder, seconds: 60)
        var traces: [String: [String]] = [:]
        for block in ran.output.components(separatedBy: "## ").dropFirst() {
            let lines = block.split(separator: "\n").map(String.init)
            traces[lines[0]] = Array(lines.dropFirst())
        }
        return subjects.compactMap { $0.difference(traces) }
    }
}
