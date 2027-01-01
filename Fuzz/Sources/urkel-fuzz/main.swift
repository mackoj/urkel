import Foundation

// `urkel-fuzz` tries new machines. `urkel-fuzz machine <seed>` tries one again. See docs/fuzzing.md.

let arguments = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> UInt64? {
    arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? UInt64(arguments[$0 + 1]) : nil }
}

let work = FileManager.default.temporaryDirectory.appending(path: "urkel-fuzz-\(ProcessInfo.processInfo.processIdentifier)")
// Some cores are left for whoever is using the computer.
let limit = max(1, ProcessInfo.processInfo.activeProcessorCount * 2 / 3)
let clock = ContinuousClock()
let started = clock.now
var failures: [Failure] = []

func machines(_ seeds: [UInt64], perBatch: Int) async -> [Failure] {
    let tried = await Tool.inParallel(seeds, limit: limit) { seed in Result { () throws(Failure) in try Subject(seed: seed) } }
    var found: [Failure] = []
    var subjects: [Subject] = []
    for result in tried {
        switch result {
        case .success(let subject): subjects.append(subject)
        case .failure(let failure): found.append(failure)
        }
    }
    print("  \(subjects.count) machines generated after \(clock.now - started)")
    let batches = stride(from: 0, to: subjects.count, by: perBatch).map { start in
        (folder: work.appending(path: "\(start)"), subjects: Array(subjects[start..<min(start + perBatch, subjects.count)]))
    }
    let checked = await Tool.inParallel(batches, limit: limit) { batch -> [Failure] in
        do { return try await Batch(folder: batch.folder).check(batch.subjects) } catch let failure as Failure { return [failure] } catch {
            return [Failure(command: "machine \(batch.subjects[0].seed)", title: "Can't run the machines", details: "\(error)")]
        }
    }
    return found + checked.flatMap(\.self)
}

/// Checks one file again, in this process.
func text(_ seed: UInt64) async -> [Failure] {
    var writer = TextWriter(seed: seed)
    print(writer.text())
    return await Texts.check(from: seed, count: 1, compiling: 1, in: work, workers: 1)
}

try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
let seed = arguments.dropFirst().first.flatMap { UInt64($0) }
switch (arguments.first, seed) {
case ("work", let first?):
    // A worker of `Texts.check`.
    try Texts.work(from: first, count: UInt64(arguments[2]) ?? 1, progress: URL(filePath: arguments[3]))
    try? FileManager.default.removeItem(at: work)
    exit(0)
case ("machine", let seed?): failures = await machines([seed], perBatch: 1)
case ("text", let seed?): failures = await text(seed)
default:
    let seed = option("--seed") ?? UInt64.random(in: 0..<1_000_000_000)
    print("Seed \(seed)")
    failures = await Texts.check(from: seed, count: option("--texts") ?? 8_000, compiling: 120, in: work, workers: limit)
    print("  after \(clock.now - started)")
    failures += await machines((0..<(option("--machines") ?? 200)).map { seed + $0 }, perBatch: 8)
}

// One of each kind: the others are often the same mistake.
let kinds = Dictionary(grouping: failures) { $0.title.prefix { $0 != "," } }
for (_, same) in kinds.sorted(by: { $0.key < $1.key }) {
    for failure in same.prefix(Int(option("--show") ?? 2)) {
        print("\n✗ \(failure.title)\n  Again: swift run --package-path Fuzz urkel-fuzz \(failure.command)\n\n\(failure.details)")
    }
    if same.count > 1 { print("\n  \(same.count) like this, with: \(same.map(\.command).joined(separator: ", "))") }
}
if arguments.contains("--keep") { print("Kept in \(work.path)") } else { try? FileManager.default.removeItem(at: work) }
print("\(failures.isEmpty ? "✓ No failure" : "✗ \(failures.count) failures") in \(clock.now - started)")
exit(failures.isEmpty ? 0 : 1)
