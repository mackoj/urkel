public import Foundation
import Parsing
public import UrkelAST

/// Parse error produced by the Urkel parser.
public struct UrkelParseError: Error, LocalizedError, Sendable, Equatable {
    public let message: String
    public let line: Int
    public let column: Int?

    public init(message: String, line: Int = 0, column: Int? = nil) {
        self.message = message
        self.line = line
        self.column = column
    }

    public var errorDescription: String? {
        if let column {
            return "Parse error at line \(line), column \(column): \(message)"
        }
        return "Parse error at line \(line): \(message)"
    }
}

// MARK: - Public Parser API

/// The Urkel parser — produces a `UrkelFile` from `.urkel` source text.
/// Uses swift-parsing composable parser-combinators throughout.
///
/// The parser holds no state, so one value can be shared across tasks.
public struct UrkelParser: Sendable {
    public init() {}

    /// Parse `.urkel` source text into a `UrkelFile` AST.
    ///
    /// - Throws: `UrkelParseError`, with the line of the failure, and nothing else (typed throws, SE-0413), so a
    ///   caller can `catch` it without a cast.
    public static func parse(_ source: String) throws(UrkelParseError) -> UrkelFile {
        try UrkelParser().parse(source: source, machineNameFallback: nil)
    }

    /// Parse `.urkel` source text, naming the machine `machineNameFallback` when the source has no `machine` line.
    ///
    /// - Throws: `UrkelParseError` only (typed throws, SE-0413).
    public func parse(source: String, machineNameFallback: String? = nil) throws(UrkelParseError) -> UrkelFile {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n")
        // Swift refuses it, even in the comments that the generated code repeats.
        if let nul = normalized.utf8.firstIndex(of: 0) {
            let line = normalized.utf8[..<nul].count { $0 == UInt8(ascii: "\n") } + 1
            throw UrkelParseError(message: "Unexpected NUL character, which most editors don't show", line: line)
        }
        var input = normalized[...]
        do {
            return try FileParser(machineNameFallback: machineNameFallback).parse(&input)
        } catch let e as UrkelParseError {
            throw e
        } catch {
            throw UrkelParseError(message: error.localizedDescription, line: 0)
        }
    }

    /// Format source text in canonical form (re-parse and re-print).
    public func format(_ source: String) -> String {
        guard let file = try? parse(source: source) else { return source }
        return printFile(file)
    }

    /// Canonical printer for a `UrkelFile`.
    public func printFile(_ file: UrkelFile) -> String {
        var lines: [String] = []

        lines += printDocs(file.docComments, indent: "")
        let context = file.contextType.map { ": \($0)" } ?? ""
        lines.append("machine \(file.machineName)\(context)\(file.modifiers.map { " @\($0.rawValue)" }.joined())")

        for imp in file.imports {
            if let from = imp.from {
                lines.append("@import \(imp.name) from \(from)")
            } else {
                lines.append("@import \(imp.name)")
            }
        }
        for parallel in file.parallels { lines += printParallel(parallel) }

        lines.append("@states")
        for state in file.states {
            lines.append(printStateDecl(state, indent: "  "))
        }

        for hook in file.entryExitHooks {
            let actions = hook.actions.joined(separator: ", ")
            lines.append("@\(hook.hook.rawValue) \(hook.state.name) / \(actions)")
        }

        if !file.transitions.isEmpty {
            lines.append("@transitions")
            for t in file.transitions {
                switch t {
                case .transition(let ts):
                    lines += printDocs(ts.docComments, indent: "  ")
                    lines.append("  \(printTransitionStmt(ts))")
                case .reactive(let rs):
                    lines += printDocs(rs.docComments, indent: "  ")
                    lines.append("  \(printReactiveStmt(rs))")
                }
            }
        }

        return lines.joined(separator: "\n")
    }

    private func printDocs(_ docs: [DocComment], indent: String) -> [String] {
        docs.map { $0.text.isEmpty ? "\(indent)##" : "\(indent)## \($0.text)" }
    }

    private func printParallel(_ parallel: ParallelDecl) -> [String] {
        var lines = printDocs(parallel.docComments, indent: "") + ["@parallel \(parallel.name)"]
        for region in parallel.regions {
            lines += ["  region \(region.name)", "    @states"]
            lines += region.states.map { printStateDecl($0, indent: "      ") }
            guard !region.transitions.isEmpty else { continue }
            lines.append("    @transitions")
            for transition in region.transitions {
                lines += printDocs(transition.docComments, indent: "      ") + ["      \(printTransitionStmt(transition))"]
            }
        }
        return lines
    }

    private func printStateDecl(_ decl: StateDecl, indent: String) -> String {
        switch decl {
        case .simple(let s):
            return (printDocs(s.docComments, indent: indent) + [indent + printSimpleState(s)]).joined(separator: "\n")
        case .compound(let c):
            let hist = c.history == nil ? "" : c.history == .deep ? " @history(deep)" : " @history"
            let params = c.params.isEmpty ? "" : "(\(c.params.map { "\($0.label): \($0.typeExpr)" }.joined(separator: ", ")))"
            var ls = printDocs(c.docComments, indent: indent)
            ls.append("\(indent)state\(params) \(c.name)\(hist) {")
            for child in c.children { ls.append(printStateDecl(.simple(child), indent: indent + "  ")) }
            for t in c.innerTransitions {
                ls += printDocs(t.docComments, indent: indent + "  ") + ["\(indent)  \(printTransitionStmt(t))"]
            }
            ls.append("\(indent)}")
            return ls.joined(separator: "\n")
        }
    }

    private func printSimpleState(_ s: SimpleStateDecl) -> String {
        let hist = s.history == nil ? "" : s.history == .deep ? " @history(deep)" : " @history"
        if s.params.isEmpty { return "\(s.kind.rawValue) \(s.name)\(hist)" }
        let ps = s.params.map { "\($0.label): \($0.typeExpr)" }.joined(separator: ", ")
        switch s.kind {
        case .state:          return "state \(s.name)(\(ps))\(hist)"
        case .`init`, .final: return "\(s.kind.rawValue)(\(ps)) \(s.name)\(hist)"
        }
    }

    private func printTransitionStmt(_ t: TransitionStmt) -> String {
        var parts: [String] = []
        switch t.source {
        case .state(let r): parts.append(r.name)
        case .wildcard:     parts.append("*")
        }
        let arrowStr = t.arrow == .standard ? "->" : "-*>"
        var eventStr: String
        switch t.event {
        case .event(let e):
            if e.params.isEmpty {
                eventStr = e.name
            } else {
                let ps = e.params.map { "\($0.label): \($0.typeExpr)" }.joined(separator: ", ")
                eventStr = "\(e.name)(\(ps))"
            }
        case .timer(let tm):
            let params = tm.params.map { ", \($0.label): \($0.typeExpr)" }.joined()
            eventStr = "after(\(tm.duration.value)\(tm.duration.unit.rawValue)\(params))"
        case .always:
            eventStr = "always"
        }
        parts.append("\(arrowStr) \(eventStr)")
        if let g = t.guard {
            switch g {
            case .named(let n):   parts.append("[\(n)]")
            case .negated(let n): parts.append("[!\(n)]")
            case .else:           parts.append("[else]")
            }
        }
        if let dest = t.destination { parts.append("-> \(dest.name)") }
        if let f = t.fork { 
            let bindings = f.bindings.map { "\($0.param): \($0.source)" }.joined(separator: ", ")
            parts.append("=> \(f.machine).init\(bindings.isEmpty ? "" : "(\(bindings))")")
        }
        if let a = t.action { parts.append("/ \(a.actions.joined(separator: ", "))") }
        return parts.joined(separator: " ")
    }

    private func printReactiveStmt(_ r: ReactiveStmt) -> String {
        let targetStr: String
        switch r.source.target {
        case .machine(let m): targetStr = m
        case .region(let p, let rg): targetStr = "\(p).\(rg)"
        }
        let stateStr: String
        switch r.source.state {
        case .named(let n): stateStr = n
        case .`init`:       stateStr = "init"
        case .final:        stateStr = "final"
        case .any:          stateStr = "*"
        }
        let own = r.ownState.map { ", \($0)" } ?? ""
        let arrowStr = r.arrow == .standard ? "->" : "-*>"
        let destStr = r.destination.map { " \($0.name)" } ?? ""
        let actionStr = r.action.map { " / \($0.actions.joined(separator: ", "))" } ?? ""
        return "@on \(targetStr)::\(stateStr)\(own) \(arrowStr)\(destStr)\(actionStr)"
    }
}

// MARK: - File-level Parser

/// Internal parser that consumes the normalised source Substring and produces a UrkelFile.
private struct FileParser: Parser {
    let machineNameFallback: String?

    private static let carriageReturn = CharacterSet(charactersIn: "\r")

    private enum Section {
        case preamble, states, transitions, invariants
        case parallelStates, parallelTransitions
    }

    func parse(_ input: inout Substring) throws -> UrkelFile {
        var lineNum = 0
        do {
            return try parse(&input, lineNum: &lineNum)
        } catch let failure as ParseFailure {
            throw UrkelParseError(message: failure.message, line: lineNum)
        }
    }

    private func parse(_ input: inout Substring, lineNum: inout Int) throws -> UrkelFile {
        var machineName = machineNameFallback ?? "Machine"
        var contextType: String?
        var modifiers: [MachineModifier] = []
        var pendingDocComments: [DocComment] = []
        var imports: [ImportDecl] = []
        var states: [StateDecl] = []
        var transitions: [TransitionDecl] = []
        var entryExitHooks: [EntryExitDecl] = []
        var section: Section = .preamble
        var machineDocComments: [DocComment] = []

        // Compound state tracking
        var inCompound = false
        var currentCompoundName = ""
        var currentCompoundParams: [Parameter] = []
        var currentCompoundHistory: HistoryModifier? = nil
        var currentCompoundDocs: [DocComment] = []
        var currentCompoundChildren: [SimpleStateDecl] = []
        var currentCompoundTransitions: [TransitionStmt] = []

        // Parallel tracking
        var parallels: [ParallelDecl] = []
        var inParallel = false
        var currentParallelName = ""
        var currentParallelDocs: [DocComment] = []
        var currentParallelRegions: [RegionDecl] = []
        var currentRegionName = ""
        var currentRegionStates: [StateDecl] = []
        var currentRegionTransitions: [TransitionStmt] = []

        func finalizeCompound() {
            guard inCompound && !currentCompoundName.isEmpty else { return }
            states.append(.compound(CompoundStateDecl(
                name: currentCompoundName,
                params: currentCompoundParams,
                history: currentCompoundHistory,
                children: currentCompoundChildren,
                innerTransitions: currentCompoundTransitions,
                docComments: currentCompoundDocs
            )))
            inCompound = false
            currentCompoundName = ""
            currentCompoundHistory = nil
            currentCompoundChildren = []
            currentCompoundTransitions = []
            currentCompoundDocs = []
        }

        func finalizeRegion() {
            guard !currentRegionName.isEmpty else { return }
            currentParallelRegions.append(RegionDecl(
                name: currentRegionName,
                states: currentRegionStates,
                transitions: currentRegionTransitions
            ))
            currentRegionName = ""
            currentRegionStates = []
            currentRegionTransitions = []
        }

        func finalizeParallel() {
            finalizeRegion()
            guard !currentParallelName.isEmpty else { return }
            parallels.append(ParallelDecl(
                name: currentParallelName,
                regions: currentParallelRegions,
                docComments: currentParallelDocs
            ))
            inParallel = false
            currentParallelName = ""
            currentParallelRegions = []
            currentParallelDocs = []
        }

        while !input.isEmpty {
            lineNum += 1
            let rawLine = consumeLine(&input)
            let indent = rawLine.prefix(while: { $0 == " " }).count
            let trimmed = String(rawLine.drop(while: { $0 == " " || $0 == "\t" }))
                .trimmingCharacters(in: Self.carriageReturn)

            if trimmed.isEmpty { continue }

            // Doc comments
            if trimmed.hasPrefix("## ") {
                pendingDocComments.append(DocComment(text: String(trimmed.dropFirst(3))))
                continue
            }
            if trimmed.hasPrefix("##") {
                pendingDocComments.append(DocComment(text: String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)))
                continue
            }
            // Regular comments
            if trimmed.hasPrefix("#") { continue }

            // @parallel block opener
            if trimmed.hasPrefix("@parallel ") {
                if inParallel { finalizeParallel() }
                currentParallelName = String(trimmed.dropFirst("@parallel ".count))
                    .trimmingCharacters(in: .whitespaces)
                currentParallelDocs = pendingDocComments
                pendingDocComments.removeAll()
                inParallel = true
                section = .preamble
                continue
            }

            // region header inside @parallel
            if inParallel && trimmed.hasPrefix("region ") {
                finalizeRegion()
                currentRegionName = String(trimmed.dropFirst("region ".count))
                    .trimmingCharacters(in: .whitespaces)
                pendingDocComments.removeAll()
                continue
            }

            // Section headers
            if trimmed == "@states" || trimmed.hasPrefix("@states ") {
                if inParallel && indent > 0 {
                    section = .parallelStates
                } else {
                    if inParallel { finalizeParallel() }
                    section = .states
                }
                pendingDocComments.removeAll()
                continue
            }
            if trimmed == "@transitions" || trimmed.hasPrefix("@transitions ") {
                if inCompound { finalizeCompound() }
                if inParallel && indent > 0 {
                    section = .parallelTransitions
                } else {
                    if inParallel { finalizeParallel() }
                    section = .transitions
                }
                pendingDocComments.removeAll()
                continue
            }
            if trimmed == "@invariants" {
                if inParallel { finalizeParallel() }
                section = .invariants
                continue
            }

            // @import
            if trimmed.hasPrefix("@import ") {
                let rest = String(trimmed.dropFirst("@import ".count))
                var s = rest[...]
                let decl = try ImportDeclParser(lineNum: lineNum).parse(&s)
                imports.append(decl)
                pendingDocComments.removeAll()
                continue
            }

            // @entry / @exit hooks
            if trimmed.hasPrefix("@entry") || trimmed.hasPrefix("@exit") {
                if inParallel { finalizeParallel() }
                var s = trimmed[...]
                let hook = try EntryExitDeclParser(lineNum: lineNum).parse(&s)
                entryExitHooks.append(hook)
                pendingDocComments.removeAll()
                continue
            }

            // @on reactive transition
            if trimmed.hasPrefix("@on ") {
                if inParallel { finalizeParallel() }
                section = .transitions
                let docs = pendingDocComments
                pendingDocComments.removeAll()
                var s = trimmed[...]
                if let rs = try ReactiveStmtParser(lineNum: lineNum).parse(&s) {
                    transitions.append(.reactive(ReactiveStmt(
                        source: rs.source,
                        ownState: rs.ownState,
                        arrow: rs.arrow,
                        destination: rs.destination,
                        action: rs.action,
                        docComments: docs
                    )))
                }
                continue
            }

            // Silently ignore v1-only directives
            if trimmed.hasPrefix("@compose ") || trimmed.hasPrefix("@factory") ||
               trimmed.hasPrefix("@continuation") || trimmed.hasPrefix("@history") {
                pendingDocComments.removeAll()
                continue
            }

            switch section {
            case .preamble:
                if trimmed.hasPrefix("machine") {
                    if inParallel { finalizeParallel() }
                    let afterMachine = String(trimmed.dropFirst("machine".count))
                    var s = afterMachine[...]
                    let result = try MachineDeclParser(fallback: machineNameFallback, lineNum: lineNum).parse(&s)
                    machineName = result.name
                    contextType = result.contextType
                    modifiers = result.modifiers
                    machineDocComments = pendingDocComments
                    pendingDocComments.removeAll()
                } else {
                    throw UrkelParseError(message: "Expected 'machine Name' or a section such as '@states': \(trimmed)", line: lineNum)
                }

            case .states:
                let docs = pendingDocComments
                pendingDocComments.removeAll()

                // A brace may be followed by a comment.
                let code = trimmed.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)

                // Close compound block on "}"
                if code == "}" {
                    if inCompound { finalizeCompound() }
                    continue
                }

                // Inside compound block: route children and inner transitions
                if inCompound {
                    var s = trimmed[...]
                    if let simpleDecl = try SimpleStateDeclParser(lineNum: lineNum).parse(&s) {
                        currentCompoundChildren.append(simpleDecl.documented(docs))
                    } else {
                        currentCompoundTransitions.append(try parseTransition(trimmed, lineNum: lineNum, docs: docs))
                    }
                    continue
                }

                // Detect compound opener: "state[(params)] Name [@history] {"
                if (code.hasPrefix("state ") || code.hasPrefix("state(")) && code.hasSuffix("{") {
                    var opener = code.dropLast()
                    guard let decl = try SimpleStateDeclParser(lineNum: lineNum).parse(&opener) else { continue }
                    currentCompoundName = decl.name
                    currentCompoundParams = decl.params
                    currentCompoundHistory = decl.history
                    currentCompoundDocs = docs
                    inCompound = true
                    continue
                }

                var s = trimmed[...]
                guard let simpleDecl = try SimpleStateDeclParser(lineNum: lineNum).parse(&s) else {
                    throw UrkelParseError(message: "Expected a state such as 'state Name': \(trimmed)", line: lineNum)
                }
                states.append(.simple(simpleDecl.documented(docs)))

            case .transitions:
                let docs = pendingDocComments
                pendingDocComments.removeAll()

                if let decl = try parseTransitionDecl(trimmed: trimmed, lineNum: lineNum, docs: docs) {
                    transitions.append(decl)
                }

            case .parallelStates:
                let docs = pendingDocComments
                pendingDocComments.removeAll()
                var s = trimmed[...]
                guard let simpleDecl = try SimpleStateDeclParser(lineNum: lineNum).parse(&s) else {
                    throw UrkelParseError(message: "Expected a state such as 'state Name': \(trimmed)", line: lineNum)
                }
                currentRegionStates.append(.simple(simpleDecl.documented(docs)))

            case .parallelTransitions:
                let docs = pendingDocComments
                pendingDocComments.removeAll()
                currentRegionTransitions.append(try parseTransition(trimmed, lineNum: lineNum, docs: docs))

            case .invariants:
                pendingDocComments.removeAll()
            }
        }

        if inParallel { finalizeParallel() }
        if inCompound { finalizeCompound() }

        return UrkelFile(
            machineName: machineName,
            contextType: contextType,
            modifiers: modifiers,
            docComments: machineDocComments,
            imports: imports,
            parallels: parallels,
            states: states,
            entryExitHooks: entryExitHooks,
            transitions: transitions
        )
    }

    // MARK: - Helpers

    private func consumeLine(_ input: inout Substring) -> Substring {
        // A byte search: after `\r\n` is normalised, a line feed is always a `Character` of its own.
        if let nlIdx = input.utf8.firstIndex(of: UInt8(ascii: "\n")) {
            let line = input[..<nlIdx]
            input = input[input.index(after: nlIdx)...]
            return line
        }
        let line = input
        input = input[input.endIndex...]
        return line
    }

    private func parseTransitionDecl(trimmed: String, lineNum: Int, docs: [DocComment]) throws -> TransitionDecl? {
        if trimmed.hasPrefix("@on ") {
            var s = trimmed[...]
            if let rs = try ReactiveStmtParser(lineNum: lineNum).parse(&s) {
                return .reactive(ReactiveStmt(
                    source: rs.source,
                    ownState: rs.ownState,
                    arrow: rs.arrow,
                    destination: rs.destination,
                    action: rs.action,
                    docComments: docs
                ))
            }
            return nil
        }

        return .transition(try parseTransition(trimmed, lineNum: lineNum, docs: docs))
    }

    /// A line that isn't a transition is an error: skipping it would generate a machine without that event.
    private func parseTransition(_ line: String, lineNum: Int, docs: [DocComment]) throws -> TransitionStmt {
        var s = line[...]
        guard let stmt = try TransitionStmtParser(lineNum: lineNum).parse(&s) else {
            throw UrkelParseError(message: "Expected a transition such as 'Source -> event -> Dest': \(line)", line: lineNum)
        }
        return TransitionStmt(
            source: stmt.source,
            arrow: stmt.arrow,
            event: stmt.event,
            guard: stmt.guard,
            destination: stmt.destination,
            fork: stmt.fork,
            action: stmt.action,
            docComments: docs
        )
    }
}

extension SimpleStateDecl {
    fileprivate func documented(_ docs: [DocComment]) -> SimpleStateDecl {
        SimpleStateDecl(kind: kind, params: params, name: name, history: history, docComments: docs)
    }
}
