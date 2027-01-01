import Foundation

/// Changes real `.urkel` files at random.
struct TextWriter {
    /// The machines of the examples and of the tests, and a few random ones, which use more of the language.
    static let corpus: [String] = {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let files = ["Examples/Showcase/Sources/Showcase", "Examples/Showcase/Planned", "Tests/Fixtures/PluginFixture/Sources/Fixture"]
            .flatMap { folder in
                let folder = root.appending(path: folder)
                let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                return names.filter { $0.hasSuffix(".urkel") }.sorted().map { folder.appending(path: $0) }
            }
        let random = (0..<UInt64(10)).map { seed in
            var writer = MachineWriter(seed: seed)
            return writer.machine(named: "Random")
        }
        return files.compactMap { try? String(contentsOf: $0, encoding: .utf8) } + random
    }()

    private static let fragments = [
        "->", "-*>", "=>", "@on ", "::", "[else]", "[!g0]", "[", "]", "(", ")", "{", "}", ":", ",", "/", "#", "##", "*", ".", ".History",
        "@history", "@history(deep)", "@pure", "@snapshot", "@observable", "@parallel P", "region R", "@states", "@transitions",
        "@invariants", "@entry ", "@exit ", "@import X", "always", "after(5s)", "after(", "init", "state", "final", "machine", "else",
        "(p: Int)", "(p: [String: Int], q: () -> Void)", "default", "self", "é", "👍", "\t", "\r\n", "\u{0}", "\"", "\\", "\n", " ", "0",
    ]

    private var random: SeededRandom

    init(seed: UInt64) { random = SeededRandom(seed: seed) }

    mutating func text() -> String {
        var text = random.pick(Self.corpus)
        for _ in 0...Int.random(in: 0...3, using: &random) {
            switch Int.random(in: 0..<10, using: &random) {
            case 0..<4: changeLines(&text)
            case 4..<8: changeWords(&text)
            default: changeCharacters(&text)
            }
        }
        return text
    }

    private mutating func changeLines(_ text: inout String) {
        var lines = text.components(separatedBy: "\n")
        let index = lines.indices.randomElement(using: &random) ?? 0
        switch Int.random(in: 0..<5, using: &random) {
        case 0: lines.remove(at: index)
        case 1: lines.insert(lines[index], at: lines.indices.randomElement(using: &random) ?? 0)
        case 2: lines.swapAt(index, lines.indices.randomElement(using: &random) ?? 0)
        case 3: lines.insert(random.pick(random.pick(Self.corpus).components(separatedBy: "\n")), at: index)
        default: lines[index] += " " + random.pick(Self.fragments)
        }
        text = lines.joined(separator: "\n")
    }

    /// Words keep their place, so that most of the results are still machines.
    private mutating func changeWords(_ text: inout String) {
        func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber || character == "_" }
        var words: [Range<String.Index>] = []
        var start: String.Index?
        for index in text.indices {
            if isWord(text[index]) {
                start = start ?? index
            } else if let from = start {
                words.append(from..<index)
                start = nil
            }
        }
        guard !words.isEmpty else { return }
        let word = random.pick(words)
        switch Int.random(in: 0..<6, using: &random) {
        case 0: text.removeSubrange(word)
        case 1: text.replaceSubrange(word, with: random.pick(Self.fragments))
        default: text.replaceSubrange(word, with: String(text[random.pick(words)]))
        }
    }

    private mutating func changeCharacters(_ text: inout String) {
        guard let index = text.indices.randomElement(using: &random) else { return }
        switch Int.random(in: 0..<3, using: &random) {
        case 0: text.remove(at: index)
        case 1: text.insert(contentsOf: random.pick(Self.fragments), at: index)
        default: text = String(text[..<index])
        }
    }
}
