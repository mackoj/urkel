// EBNF: GuardClause ::= "[" {WS} ("else" | ["!"] Identifier) {WS} "]"

import Parsing
import UrkelAST
import Foundation

/// Parses a guard clause: "[guardName]", "[!guardName]", or "[else]".
struct GuardClauseParser: Parser {
    func parse(_ input: inout Substring) throws -> GuardClause {
        guard input.first == "[" else {
            throw ParseFailure.expected("'[' for guard clause")
        }
        guard let endIdx = input.firstIndex(of: "]") else {
            throw ParseFailure.message("Expected ']' to close guard clause")
        }
        let after = input.index(after: input.startIndex)
        let content = String(input[after..<endIdx]).trimmingCharacters(in: .whitespaces)
        input = input[input.index(after: endIdx)...]

        if content == "else" { return .else }
        let isNegated = content.hasPrefix("!")
        let name = String(content.dropFirst(isNegated ? 1 : 0))
        guard name.isIdentifier else { throw ParseFailure.expected("a guard's name or 'else' in '[\(content)]'") }
        return isNegated ? .negated(name) : .named(name)
    }
}
