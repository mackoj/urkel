import Foundation

/// Runs other programs.
enum Tool {
    /// The settings of a strict client: see `Package.swift`.
    static let strict = [
        "-swift-version", "6", "-parse-as-library", "-warnings-as-errors", "-strict-memory-safety", "-module-name", "Machines",
        "-enable-upcoming-feature", "ExistentialAny", "-enable-upcoming-feature", "InternalImportsByDefault",
        "-enable-upcoming-feature", "MemberImportVisibility",
    ]

    /// What the program wrote, errors included. A program that takes too long is stopped.
    static func run(_ command: [String], in folder: URL, seconds: Int) async throws -> (status: Int32, output: String) {
        let log = folder.appending(path: "output-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: log) }
        let output = try FileHandle(forWritingTo: log)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = command
        process.currentDirectoryURL = folder
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        let (ends, end) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in end.finish() }
        try process.run()
        let id = process.processIdentifier
        let timeout = Task {
            try await Task.sleep(for: .seconds(seconds))
            kill(id, SIGKILL)
        }
        for await _ in ends {}
        timeout.cancel()
        try output.close()
        return (process.terminationStatus, String(decoding: try Data(contentsOf: log), as: UTF8.self))
    }

    /// Compiles `sources`, by file name, as one module.
    static func compile(_ sources: [String: String], in folder: URL, _ options: [String]) async throws -> (status: Int32, output: String) {
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in sources { try Data(text.utf8).write(to: folder.appending(path: name)) }
        return try await run(["swiftc"] + strict + options + sources.keys.sorted(), in: folder, seconds: 300)
    }

    /// The lines of `output` that say what is wrong with `name`.
    static func errors(in output: String, about name: String) -> String {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false)
        let files = ["Machine", "Client", "Harness"].map { "\(name)\($0).swift:" }
        let starts = lines.indices.filter { index in lines[index].contains("error:") && files.contains { lines[index].contains($0) } }
        return starts.prefix(3).map { lines[$0..<min($0 + 4, lines.count)].joined(separator: "\n") }.joined(separator: "\n")
    }

    /// Does `work` on every item, a few at a time.
    static func inParallel<Item: Sendable, Result: Sendable>(
        _ items: [Item], limit: Int, _ work: @escaping @Sendable (Item) async -> Result
    ) async -> [Result] {
        await withTaskGroup(of: (Int, Result).self) { group in
            var results: [(Int, Result)] = []
            var next = 0
            while next < items.count || results.count < items.count {
                while next < items.count, next - results.count < limit {
                    let (index, item) = (next, items[next])
                    group.addTask { (index, await work(item)) }
                    next += 1
                }
                if let result = await group.next() { results.append(result) }
            }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
}
