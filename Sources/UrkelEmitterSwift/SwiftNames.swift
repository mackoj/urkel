import UrkelAST

// A `.urkel` name may be a Swift keyword: `Playing -> continue -> …`, or `state Default`. Swift accepts it between backticks.

/// The words that Swift reserves everywhere. The others, such as `get` or `async`, are names like any other.
private let swiftKeywords: Set<String> = [
    "Any", "Self", "as", "associatedtype", "await", "break", "case", "catch", "class", "continue", "default", "defer", "deinit", "do",
    "else", "enum", "extension", "fallthrough", "false", "fileprivate", "for", "func", "guard", "if", "import", "in", "init", "inout",
    "internal", "is", "let", "nil", "operator", "precedencegroup", "private", "protocol", "public", "repeat", "rethrows", "return",
    "self", "static", "struct", "subscript", "super", "switch", "throw", "throws", "true", "try", "typealias", "var", "where", "while",
]

/// `name`, between backticks when Swift reserves it.
func escaped(_ name: String) -> String {
    // No keyword is longer than `precedencegroup`, and most names have a digit or a capital inside: hash the others only.
    guard name.utf8.count <= 15, name.utf8.dropFirst().allSatisfy({ $0 >= UInt8(ascii: "a") }) else { return name }
    return swiftKeywords.contains(name) ? "`\(name)`" : name
}

/// `name` as the file has it, to make a longer one.
func unescaped(_ name: String) -> String { name.utf8.first == UInt8(ascii: "`") ? String(name.dropFirst().dropLast()) : name }

/// The name of `param` before a colon, where Swift reserves three words only and warns about other backticks.
func argument(_ param: Parameter) -> String {
    let name = unescaped(param.label)
    return ["inout", "let", "var"].contains(name) ? param.label : name
}

extension SwiftSyntaxEmitter {
    /// The enum case of a state. To make a longer name, use the one of `UrkelAST`.
    func stateCaseName(for state: String) -> String { escaped(UrkelAST.stateCaseName(for: state)) }

    /// The phase type of a state. `Type` is reserved inside another type only.
    func phaseName(_ state: String) -> String {
        let name = typeName(from: state)
        return name == "Type" || name == "Protocol" ? "`\(name)`" : escaped(name)
    }
}

extension UrkelFile {
    /// The file with its events and its values named as Swift writes them. State names stay: the emitter looks them up.
    func namedForSwift() -> UrkelFile {
        func isReserved(_ params: [Parameter]) -> Bool { params.contains { swiftKeywords.contains($0.label) } }
        func isReserved(_ transition: TransitionStmt) -> Bool {
            guard case .event(let event) = transition.event else { return false }
            return swiftKeywords.contains(event.name) || isReserved(event.params)
        }
        let hasReserved = transitionStmts.contains(where: isReserved) || states.contains { state in
            switch state {
            case .simple(let simple): isReserved(simple.params)
            case .compound(let compound):
                isReserved(compound.params) || compound.children.contains { isReserved($0.params) }
                    || compound.innerTransitions.contains(where: isReserved)
            }
        }
        guard hasReserved else { return self }

        func named(_ params: [Parameter]) -> [Parameter] {
            params.map { Parameter(label: escaped($0.label), typeExpr: $0.typeExpr) }
        }
        func named(_ state: SimpleStateDecl) -> SimpleStateDecl {
            SimpleStateDecl(
                kind: state.kind, params: named(state.params), name: state.name, history: state.history, docComments: state.docComments)
        }
        func named(_ transition: TransitionStmt) -> TransitionStmt {
            guard case .event(let event) = transition.event else { return transition }
            return TransitionStmt(
                source: transition.source, arrow: transition.arrow,
                event: .event(EventDecl(name: escaped(event.name), params: named(event.params))), guard: transition.guard,
                destination: transition.destination, fork: transition.fork, action: transition.action,
                docComments: transition.docComments)
        }
        return UrkelFile(
            machineName: machineName, contextType: contextType, modifiers: modifiers, docComments: docComments, imports: imports,
            parallels: parallels,
            states: states.map { state in
                switch state {
                case .simple(let simple): .simple(named(simple))
                case .compound(let compound):
                    .compound(CompoundStateDecl(
                        name: compound.name, params: named(compound.params), history: compound.history,
                        children: compound.children.map(named), innerTransitions: compound.innerTransitions.map(named),
                        docComments: compound.docComments))
                }
            },
            entryExitHooks: entryExitHooks,
            transitions: transitions.map { if case .transition(let transition) = $0 { .transition(named(transition)) } else { $0 } },
            invariants: invariants)
    }
}
