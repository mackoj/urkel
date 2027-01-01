// EBNF: MachineDecl ::= {WS} "machine" WS Identifier [":" Identifier] {"@" Modifier} {WS}

import Parsing
import UrkelAST
import Foundation

/// Parses the machine declaration name, optional context type and modifiers.
/// Call this with the content AFTER stripping "machine" from the start of the line.
struct MachineDeclParser: Parser {
    let fallback: String?
    let lineNum: Int

    func parse(_ input: inout Substring) throws -> (name: String, contextType: String?, modifiers: [MachineModifier]) {
        // Modifiers come last. Neither a name nor a context type contains `@`.
        let parts = input.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
            .split(separator: "@", omittingEmptySubsequences: false)
        var modifiers: [MachineModifier] = []
        for part in parts.dropFirst() {
            let name = part.trimmingCharacters(in: .whitespaces)
            guard let modifier = MachineModifier(rawValue: name) else {
                let known = MachineModifier.allCases.map { "'@\($0.rawValue)'" }.joined(separator: ", ")
                throw UrkelParseError(
                    message: "Unexpected '@\(name)' after the machine. Expected one of \(known)", line: lineNum)
            }
            guard !modifiers.contains(modifier) else {
                throw UrkelParseError(message: "'@\(name)' is written twice", line: lineNum)
            }
            modifiers.append(modifier)
        }
        let rest = parts[0].trimmingCharacters(in: .whitespaces)
        input = input[input.endIndex...]  // consume all
        let written = rest.prefix { $0 != ":" }.trimmingCharacters(in: .whitespaces)
        // `my-machine` becomes `MyMachine`.
        guard written.isEmpty || written.replacingOccurrences(of: "-", with: "_").isIdentifier else {
            throw UrkelParseError(message: "Expected the machine's name, not '\(written)'", line: lineNum)
        }

        if rest.isEmpty {
            return (fallback ?? "Machine", nil, modifiers)
        }
        if let colonIdx = rest.firstIndex(of: ":") {
            let name = String(rest[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            let ctx  = String(rest[rest.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
            return (
                name.isEmpty ? (fallback ?? "Machine") : name,
                ctx.isEmpty  ? nil : ctx,
                modifiers
            )
        }
        let name = rest.trimmingCharacters(in: .whitespaces)
        return (name.isEmpty ? (fallback ?? "Machine") : name, nil, modifiers)
    }
}
