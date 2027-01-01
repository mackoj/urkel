// EBNF: ActionClause ::= "/" {WS} Identifier {"," {WS} Identifier}

import Parsing
import UrkelAST

/// Parses an action clause: "/ action1, action2".
struct ActionClauseParser: Parser {
    let lineNum: Int

    func parse(_ input: inout Substring) throws -> ActionClause {
        guard input.first == "/" else {
            throw ParseFailure.expected("'/' for action clause")
        }
        return ActionClause(actions: try input.consumeActionList(lineNum: lineNum))
    }
}

extension Substring {
    /// Consumes `/ action1, action2` and the whitespace after it. Anything else on the line is left for
    /// `expectEndOfStatement(lineNum:)`, so a comment or an arrow never becomes part of an action's name.
    mutating func consumeActionList(lineNum: Int) throws(UrkelParseError) -> [String] {
        var actions: [String] = []
        repeat {
            self = dropFirst().drop { $0 == " " || $0 == "\t" }
            let end = identifierEnd()
            guard self[..<end].startsIdentifier else {
                throw UrkelParseError(
                    message: "Expected an action name after '\(actions.isEmpty ? "/" : ",")'", line: lineNum)
            }
            actions.append(String(self[..<end]))
            self = self[end...].drop { $0 == " " || $0 == "\t" }
        } while first == ","
        return actions
    }

    /// Throws unless only whitespace or a `#` comment is left on the line.
    func expectEndOfStatement(lineNum: Int) throws(UrkelParseError) {
        let rest = drop { $0 == " " || $0 == "\t" || $0 == "\r" }
        guard let next = rest.first, next != "#", next != "\n" else { return }
        if rest.hasPrefix("->") {
            throw UrkelParseError(
                message: "Unexpected '->'. An action goes after the destination: Source -> event -> Dest / action",
                line: lineNum)
        }
        throw UrkelParseError(
            message: "Unexpected '\(rest.prefix { $0 != "\n" && $0 != "\r" })' at the end of the line", line: lineNum)
    }
}
