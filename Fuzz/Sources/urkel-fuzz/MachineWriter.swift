/// Writes random machines as `.urkel` text, so that the parser is part of what is tested.
struct MachineWriter {
    private struct State {
        let name: String
        var kind = "state"
        /// Its own data, and for a nested state its parent's too.
        var data: [String] = []
        var inherited: [String] = []
        var children: [State] = []
        var history = ""
        var path: String

        var allData: [String] { inherited + data }
        /// What entering it provides to its first phase.
        var entryData: [String] { children.first?.allData ?? allData }
    }

    /// Each label has one type everywhere.
    static let types = [
        "p0": "Int", "p1": "String", "p2": "Bool", "p3": "Int", "p4": "[String: Int]", "p5": "Decimal", "p6": "Int?",
    ]
    /// The sub-machine of those that have one: see `Harness.support`.
    static let subMachine = "FuzzSub"

    /// Names that mean something in Swift, for some machines.
    static let oddNames = [
        "S1": "Default", "S2": "Type", "S3": "None", "C0": "Repeat", "C0K0": "Self", "C0K1": "Some", "C1": "Optional", "C1K1": "Any",
        "e0": "continue", "e1": "init", "e2": "default", "e3": "start", "a0": "return", "a1": "continue", "g0": "is", "g1": "return",
        "o0": "defer", "o1": "progress",
        "p0": "in", "p1": "state", "p3": "where", "p5": "context", "p6": "effects",
    ]

    private var random: SeededRandom
    private let isPure: Bool

    init(seed: UInt64) {
        random = SeededRandom(seed: seed)
        isPure = random.chance(20)
    }

    mutating func machine(named name: String) -> String {
        let labels = Self.types.keys.sorted()
        func list(_ labels: [String]) -> String {
            labels.isEmpty ? "" : "(\(labels.map { "\($0): \(Self.types[$0] ?? "Int")" }.joined(separator: ", ")))"
        }

        var header = "machine \(name)"
        if !isPure, random.chance(50) { header += ": FuzzContext" }
        if isPure { header += " @pure" }
        // A snapshot can't hold a sub-machine.
        let hasSubMachine = !isPure && random.chance(20)
        if !hasSubMachine, random.chance(75) {
            header += " @snapshot"
            if !isPure, random.chance(30) { header += " @observable" }
        }

        // States
        var states = [State(name: "S0", kind: "init", data: random.some(of: labels, upTo: 2), path: "S0")]
        for index in 1...Int.random(in: 1...3, using: &random) {
            states.append(State(name: "S\(index)", data: random.some(of: labels, upTo: 2), path: "S\(index)"))
        }
        for index in 0..<Int.random(in: 0...2, using: &random) {
            let parent = "C\(index)"
            let shared = random.some(of: labels, upTo: 1)
            var children: [State] = []
            for child in 0...Int.random(in: 1...2, using: &random) {
                children.append(State(
                    name: "\(parent)K\(child)", kind: child == 0 ? "init" : random.chance(10) ? "final" : "state",
                    data: random.some(of: labels.filter { !shared.contains($0) }, upTo: child == 0 ? random.pick([0, 0, 1]) : 2),
                    inherited: shared, path: "\(parent).\(parent)K\(child)"))
            }
            let canRemember = !isPure && children[0].data.isEmpty
            states.append(State(
                name: parent, data: shared, children: children,
                history: !canRemember || random.chance(40) ? "" : random.pick([" @history", " @history(deep)"]), path: parent))
        }
        if random.chance(70) { states.append(State(name: "End", kind: "final", data: random.some(of: labels, upTo: 2), path: "End")) }

        // Where a transition can lead, with the data that it has to end up with.
        var destinations = states.map { (path: $0.path, data: $0.entryData) }
        for state in states {
            destinations += state.children.map { ($0.path, $0.allData) }
            if !state.history.isEmpty { destinations += Array(repeating: ("\(state.name).History", []), count: 3) }
        }

        let guards = ["g0", "g1", "g2"]
        let actions = ["a0", "a1", "a2"]
        var payloads: [String: [String]] = [:]
        for event in 0..<6 { payloads["e\(event)"] = random.some(of: labels, upTo: 2) }

        let outputs = ["o0", "o1"].map { "\($0)\(list(random.some(of: labels, upTo: 2)))" }

        /// ` -> trigger [guard] -> destination / action`, once, or several times with guards.
        func branches(_ trigger: String, payload: [String], arrowSource source: String, random: inout SeededRandom) -> [String] {
            var targets = destinations
            if isPure { targets = targets.filter { Set($0.data).isSuperset(of: payload) } }
            guard !targets.isEmpty else { return [] }
            func line(_ condition: String) -> String {
                let action = isPure ? [] : random.some(of: actions, upTo: 2)
                let fork = hasSubMachine && random.chance(20) ? " => \(Self.subMachine).init" : ""
                let suffix = fork + (action.isEmpty || random.chance(40) ? "" : " / \(action.joined(separator: ", "))")
                return "\(source) -> \(trigger)\(condition) -> \(random.pick(targets).path)\(suffix)"
            }
            guard !isPure, random.chance(35) else { return [line("")] }
            var lines = random.some(of: guards, upTo: 2).map { line(random.chance(25) ? " [!\($0)]" : " [\($0)]") }
            if lines.isEmpty || random.chance(50) { lines.append(line(lines.isEmpty ? "" : " [else]")) }
            return lines
        }

        func outgoing(from source: String, random: inout SeededRandom) -> [String] {
            var lines: [String] = []
            for event in random.some(of: payloads.keys.sorted(), upTo: 3) {
                let payload = random.chance(10) ? [] : payloads[event] ?? []
                if !isPure, random.chance(15) {
                    lines.append("\(source) -*> \(event)\(list(payload)) / \(random.pick(actions))")
                } else {
                    lines += branches("\(event)\(list(payload))", payload: payload, arrowSource: source, random: &random)
                }
            }
            if !isPure, random.chance(25) {
                lines += branches("after(\(random.pick(["5s", "1500ms", "2min", "1.5min"])))", payload: [], arrowSource: source, random: &random)
            }
            if !isPure, random.chance(15) { lines += branches("always", payload: [], arrowSource: source, random: &random) }
            if !isPure { lines += outputs.filter { _ in random.chance(12) }.map { "\(source) -*> \($0)" } }
            if !isPure, random.chance(10) { lines.append("\(source) -*> always / \(random.pick(actions))") }
            return lines
        }

        // The text
        func documentation(_ random: inout SeededRandom) -> [String] {
            random.chance(10) ? ["## Says `what` it \"does\", with a \\(backslash) and a */."] : []
        }
        var text = documentation(&random) + [header] + (hasSubMachine ? ["@import \(Self.subMachine)"] : []) + ["@states"]
        var transitions: [String] = []
        var reactions: [String] = []
        for state in states {
            text += documentation(&random)
            guard !state.children.isEmpty else {
                text.append("  \(state.kind)\(list(state.data)) \(state.name)")
                if state.kind != "final" { transitions += outgoing(from: state.name, random: &random) }
                continue
            }
            text.append("  state\(list(state.data)) \(state.name)\(state.history) {")
            var inner: [String] = []
            for child in state.children {
                text.append("    \(child.kind)\(list(child.data)) \(child.name)")
                guard child.kind != "final" else { continue }
                // Inside the braces or outside, by its own name or by its full one: it is the same.
                switch Int.random(in: 0...2, using: &random) {
                case 0: inner += outgoing(from: child.name, random: &random)
                case 1: transitions += outgoing(from: child.name, random: &random)
                default: transitions += outgoing(from: child.path, random: &random)
                }
            }
            text += inner.map { "    \($0)" } + ["  }"]
            transitions += outgoing(from: state.name, random: &random)
        }
        if !isPure {
            for state in states.flatMap({ [$0.path] + $0.children.map(\.path) }) where random.chance(45) {
                text.append("@\(random.pick(["entry", "exit"])) \(state) / \(random.pick(actions))")
            }
        }
        if hasSubMachine {
            let sources = [""] + states.flatMap { [$0.path] + $0.children.map(\.path) }.map { ", \($0)" }
            for _ in 0..<Int.random(in: 0...4, using: &random) {
                let target = random.chance(60) ? " -> \(random.pick(destinations).path)" : " -*>"
                let action = target == " -*>" || random.chance(50) ? " / \(random.pick(actions))" : ""
                let state = random.pick(["On", "Off", "init", "final", "*"])
                reactions.append("@on \(Self.subMachine)::\(state)\(random.pick(sources))\(target)\(action)")
            }
        }
        // At least one event, so that every machine has a refusal.
        let common = branches("stop", payload: [], arrowSource: random.chance(60) ? "*" : "S0", random: &random)
        transitions += common.isEmpty ? ["S0 -> stop -> S1"] : common
        if !isPure, random.chance(20) { transitions.append("* -*> \(random.pick(outputs))") }
        text += ["@transitions"] + (transitions.shuffled(groupedBySource: &random) + reactions).map { "  \($0)" }
        // An import that nothing uses is a Swift module, and there is none.
        if !text.contains(where: { $0.contains("=> \(Self.subMachine)") || $0.contains("@on \(Self.subMachine)") }) {
            text.removeAll { $0 == "@import \(Self.subMachine)" }
        }
        let result = text.joined(separator: "\n") + "\n"
        guard random.chance(25) else { return result }
        return result.replacing(/[A-Za-z_][A-Za-z_0-9]*/) { word in
            // Swift can't name a value `Type`, and the phases of a `@pure` machine are values.
            let name = String(word.output)
            return isPure && name == "S2" ? name : Self.oddNames[name] ?? name
        }
    }
}

extension [String] {
    /// Another order, which must not matter, except between the branches of one event.
    fileprivate func shuffled(groupedBySource random: inout SeededRandom) -> [String] {
        var keys: [String] = []
        var groups: [String: [String]] = [:]
        for line in self {
            let words = line.split(separator: " ")
            let key = "\(words[0]) \(words[2].prefix { $0 != "(" })"
            if groups[key] == nil { keys.append(key) }
            groups[key, default: []].append(line)
        }
        return keys.shuffled(using: &random).flatMap { groups[$0] ?? [] }
    }
}
