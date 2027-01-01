// EBNF: MachineName ::= {WS} "machine" WS Identifier [":" Identifier] {WS}

import Parsing
import UrkelAST
import Foundation

/// Parses the machine declaration name and optional context type.
/// Call this with the content AFTER stripping "machine" from the start of the line.
struct MachineDeclParser: Parser {
    let fallback: String?
    let lineNum: Int

    func parse(_ input: inout Substring) throws -> (name: String, contextType: String?, isPure: Bool) {
        // A modifier comes last. Neither a name nor a context type contains `@`.
        let parts = input.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
            .split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        let modifier = parts.count == 2 ? parts[1].trimmingCharacters(in: .whitespaces) : nil
        guard modifier == nil || modifier == "pure" else {
            throw UrkelParseError(message: "Unexpected '@\(modifier ?? "")' after the machine. Expected '@pure'", line: lineNum)
        }
        let isPure = modifier != nil
        let rest = parts[0].trimmingCharacters(in: .whitespaces)
        input = input[input.endIndex...]  // consume all

        if rest.isEmpty {
            return (fallback ?? "Machine", nil, isPure)
        }
        if let colonIdx = rest.firstIndex(of: ":") {
            let name = String(rest[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            let ctx  = String(rest[rest.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
            return (
                name.isEmpty ? (fallback ?? "Machine") : name,
                ctx.isEmpty  ? nil : ctx,
                isPure
            )
        }
        let name = rest.trimmingCharacters(in: .whitespaces)
        return (name.isEmpty ? (fallback ?? "Machine") : name, nil, isPure)
    }
}
