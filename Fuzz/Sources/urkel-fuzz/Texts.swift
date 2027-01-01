import Foundation
import UrkelAST
import UrkelEmitterSwift
import UrkelParser
import UrkelValidation

/// Checks changed files. Each worker is a process of its own, so that a crash only stops that one.
enum Texts {
    /// What a worker writes for each file worth telling about.
    private enum Finding: Codable {
        case failure(Failure)
        /// It generates Swift that should compile.
        case valid(seed: UInt64)
    }

    // MARK: - In the worker

    /// `progress` always has the seed being tried.
    static func work(from first: UInt64, count: UInt64, progress: URL) throws {
        FileManager.default.createFile(atPath: progress.path, contents: nil)
        let file = try FileHandle(forWritingTo: progress)
        var known = Set<String>()
        for seed in first..<(first + count) {
            try file.seek(toOffset: 0)
            try file.write(contentsOf: Data("\(seed)\n".utf8))
            var writer = TextWriter(seed: seed)
            let text = writer.text()
            var finding: Finding?
            if let (title, details) = problem(in: text) {
                // The others like it only count.
                let small = known.insert(title).inserted ? smallest(text, title: title) : text
                finding = .failure(Failure(
                    command: "text \(seed)", title: title, details: "\(problem(in: small)?.details ?? details)\n\nSmallest file:\n\(small)"))
            } else if isCompilable(text) {
                finding = .valid(seed: seed)
            }
            if let finding {
                try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(finding) + [10])
            }
        }
        try file.seek(toOffset: 0)
        try file.write(contentsOf: Data("done".utf8) + [10])
    }

    static func problem(in text: String) -> (title: String, details: String)? {
        let file: UrkelFile
        do {
            file = try UrkelParser.parse(text)
        } catch {
            let lines = text.components(separatedBy: "\n").count
            return (1...lines).contains(error.line) && !error.message.contains("ParseFailure")
                ? nil : ("A parse error doesn't say where or what", "line \(error.line): \(error.message)")
        }
        let printed = UrkelParser().printFile(file)
        do {
            let again = try UrkelParser.parse(printed)
            guard again == file else { return ("Printing and parsing again gives another machine", "Printed:\n\(printed)") }
        } catch {
            return ("What is printed can't be parsed", "line \(error.line): \(error.message)\nPrinted:\n\(printed)")
        }
        guard !UrkelValidator.validate(file).contains(where: { $0.severity == .error }) else { return nil }
        do {
            _ = try SwiftSyntaxEmitter().emit(file: file)
        } catch {
            if case .syntaxError(let message) = error, message.hasSuffix("isn't a Swift type") { return nil }
            guard case .unsupported = error else { return ("A valid file generates Swift with syntax errors", error.localizedDescription) }
        }
        return nil
    }

    /// The same problem with fewer lines.
    private static func smallest(_ text: String, title: String) -> String {
        var lines = text.components(separatedBy: "\n")
        var index = lines.count - 1
        while index >= 0 {
            var fewer = lines
            fewer.remove(at: index)
            if problem(in: fewer.joined(separator: "\n"))?.title == title { lines = fewer }
            index -= 1
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Compiling

    /// The types that the showcase declares. Here each one can be saved and compared.
    private static let types = [
        "Credentials", "AuthToken", "AuthError", "User", "BLEDevice", "BlendSpeed", "WorkoutSummary", "BodyMetrics", "Position", "Player",
        "PlayerScore", "FSEvent", "MetaData", "HTTPResponse", "WizardStep", "PipelineContext", "SessionContext", "RequestContext",
        "WizardContext", "CheckoutContext", "FuzzContext",
    ]

    /// Whether what its Swift needs from the app exists here: its types, and no other machine or module.
    private static func isCompilable(_ text: String) -> Bool {
        guard let file = try? UrkelParser.parse(text), !UrkelValidator.validate(file).contains(where: { $0.severity == .error }),
            (try? SwiftSyntaxEmitter().emit(file: file)) != nil, file.imports.isEmpty || file.imports.map(\.name) == ["Foundation"]
        else { return false }
        var written = file.transitionStmts.map(\.event)
        var params: [Parameter] = []
        for state in file.states {
            switch state {
            case .simple(let simple): params += simple.params
            case .compound(let compound):
                params += compound.params + compound.children.flatMap(\.params)
                written += compound.innerTransitions.map(\.event)
            }
        }
        for case .event(let event) in written { params += event.params }
        let swift = ["Int", "String", "Bool", "Double", "Data", "Date", "URL", "Decimal"]
        let names = (params.map(\.typeExpr) + [file.contextType].compactMap { $0 }).flatMap { type in
            type.components(separatedBy: CharacterSet(charactersIn: "[]:?, ")).filter { !$0.isEmpty }
        }
        return names.allSatisfy { types.contains($0) || swift.contains($0) }
    }

    private static func compile(_ seeds: [UInt64], in folder: URL) async -> [Failure] {
        var sources = ["Types.swift": types.map {
            "public struct \($0): Codable, Hashable, Error { public init() {} }"
        }.joined(separator: "\n")]
        var texts: [UInt64: String] = [:]
        for seed in seeds {
            var writer = TextWriter(seed: seed)
            let text = writer.text()
            guard let file = try? UrkelParser.parse(text) else { continue }
            let renamed = UrkelFile(
                machineName: "T\(seed)", contextType: file.contextType, modifiers: file.modifiers, docComments: file.docComments,
                imports: file.imports, parallels: file.parallels, states: file.states, entryExitHooks: file.entryExitHooks,
                transitions: file.transitions)
            guard let emitted = try? SwiftSyntaxEmitter().emit(file: renamed) else { continue }
            texts[seed] = text
            sources["T\(seed)Machine.swift"] = emitted.stateMachine
            sources["T\(seed)Client.swift"] = emitted.client
        }
        do {
            let compiled = try await Tool.compile(sources, in: folder, ["-typecheck"])
            guard compiled.status != 0 else { return [] }
            let failures = seeds.compactMap { seed -> Failure? in
                let errors = Tool.errors(in: compiled.output, about: "T\(seed)")
                guard !errors.isEmpty else { return nil }
                return Failure(
                    command: "text \(seed)", title: "A valid file generates Swift that doesn't compile", details: "\(errors)\n\n\(texts[seed] ?? "")")
            }
            return failures.isEmpty ? [Failure(command: "text \(seeds[0])", title: "swiftc failed", details: compiled.output)] : failures
        } catch {
            return [Failure(command: "text \(seeds[0])", title: "Can't compile", details: "\(error)")]
        }
    }

    // MARK: - In the main process

    static func check(from first: UInt64, count: UInt64, compiling limit: Int, in folder: URL, workers: Int) async -> [Failure] {
        let size = max(1, count / UInt64(workers))
        let ranges = stride(from: first, to: first + count, by: Int(size)).map { ($0, min(size, first + count - $0)) }
        let found = await Tool.inParallel(ranges, limit: workers) { first, count in await findings(from: first, count: count, in: folder) }
        var failures: [Failure] = []
        var valid: [UInt64] = []
        for finding in found.flatMap(\.self) {
            switch finding {
            case .failure(let failure): failures.append(failure)
            case .valid(let seed): valid.append(seed)
            }
        }
        let chosen = Array(valid.prefix(limit))
        print("  \(count) changed files: \(valid.count) still generate a machine, \(chosen.count) to compile")
        let batches = stride(from: 0, to: chosen.count, by: 10).map { Array(chosen[$0..<min($0 + 10, chosen.count)]) }
        let compiled = await Tool.inParallel(batches, limit: workers) { seeds in
            await compile(seeds, in: folder.appending(path: "texts-\(seeds[0])"))
        }
        return failures + compiled.flatMap(\.self)
    }

    /// Starts a worker, and another one after the file that stopped it.
    private static func findings(from first: UInt64, count: UInt64, in folder: URL) async -> [Finding] {
        let progress = folder.appending(path: "progress-\(first)")
        do {
            let program = Bundle.main.executablePath ?? CommandLine.arguments[0]
            let ran = try await Tool.run([program, "work", "\(first)", "\(count)", progress.path], in: folder, seconds: 120)
            let findings = ran.output.split(separator: "\n").compactMap { try? JSONDecoder().decode(Finding.self, from: Data($0.utf8)) }
            guard ran.status != 0 else { return findings }
            let last = try String(contentsOf: progress, encoding: .utf8).split(separator: "\n").first.flatMap { UInt64($0) } ?? first
            var writer = TextWriter(seed: last)
            let failure = Failure(command: "text \(last)", title: "Urkel crashed or hung", details: writer.text())
            let rest = first + count - last - 1
            return findings + [.failure(failure)] + (rest > 0 ? await self.findings(from: last + 1, count: rest, in: folder) : [])
        } catch {
            return [.failure(Failure(command: "text \(first)", title: "Can't start a worker", details: "\(error)"))]
        }
    }
}
