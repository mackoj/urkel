import Foundation
import Testing
import UrkelAST
import UrkelEmitterSwift
import UrkelParser
import UrkelValidation

/// The mistakes that `Fuzz/` found, each as a small file. `Examples/Showcase` compiles and runs the ones in the Swift.
@Suite("Found by fuzzing")
struct FuzzingTests {
    private func emit(_ source: String) throws -> EmittedFiles {
        let file = try UrkelParser.parse(source)
        #expect(!UrkelValidator.validate(file).contains { $0.severity == .error })
        return try SwiftSyntaxEmitter().emit(file: file)
    }

    private func occurrences(of text: String, in source: String) -> Int { source.components(separatedBy: text).count - 1 }

    // MARK: - Parsing and printing

    @Test("Printing keeps everything that the parser reads (#26)", arguments: [
        """
        ## Moves money.
        ##
        ## Twice.
        machine Transfer
        @states
          init Idle
          final Done
        @transitions
          ## Starts.
          Idle -> send -> Done
        """,
        """
        machine Radio
        @import Scanner
        @states
          init Off
          state On {
            init Quiet
            state Loud
            ## Louder.
            Quiet -> up -> Loud
          }
        @transitions
          Off -> start(id: Int) -> On => Scanner.init(device: id)
          On -> after(5s, reason: String) -> Off
          ## It is gone.
          @on Scanner::final -> Off
        """,
        """
        machine Oven
        ## Both at once.
        @parallel Parts
          region Light
            @states
              init Dark
              state Lit
            @transitions
              ## Opens.
              Dark -> open -> Lit
          region Heat
            @states
              init Cold
        @states
          init Off
        """,
    ])
    func printingKeepsEverything(source: String) throws {
        let file = try UrkelParser.parse(source)
        #expect(try UrkelParser.parse(UrkelParser().printFile(file)) == file)
    }

    @Test("What can't be read is an error on its line, not skipped", arguments: [
        ("  Idle -> send(reason: String -> Done", 6, "Unbalanced parentheses"),
        ("  state-> Done", 6, "Expected a transition"),
        ("  Idle -> send(reason: ) -> Done", 6, "Expected a type after 'reason:'"),
        ("  Idle -> send(: String) -> Done", 6, "Expected a name before ':'"),
        ("  Idle -> send [] -> Done", 6, "Expected a guard's name or 'else'"),
        ("  Idle -> send [ready -> Done", 6, "Expected ']'"),
        ("  Idle -> send -> Done / 0", 6, "Expected an action name"),
        ("  Idle -> send -> ", 6, "Expected a state after '->'"),
        ("  Idle -> send -> Done => ", 6, "Expected a machine after '=>'"),
        // It used to fire after one second.
        ("  Idle -> after(5 minutes) -> Done", 6, "Expected a duration"),
        ("  Idle -> after(soon) -> Done", 6, "Expected a duration"),
        ("  @on ::Ready -> Done", 6, "before '::'"),
        ("  @on Scanner:: -> Done", 6, "after '::'"),
        ("  @on Scanner::Ready ->", 6, "Expected a state or an action"),
    ])
    func unreadableTransition(line: String, number: Int, message: String) {
        let source = "machine Transfer\n@states\n  init Idle\n  final Done\n@transitions\n\(line)"
        let error = #expect(throws: UrkelParseError.self) { try UrkelParser.parse(source) }
        #expect(error?.line == number)
        #expect(error?.message.contains(message) == true, "\(error?.message ?? "")")
    }

    @Test("A line that isn't a declaration is an error", arguments: [
        ("machin Transfer\n@states\n  init Idle", 1, "Expected 'machine Name'"),
        ("machine /\n@states\n  init Idle", 1, "Expected the machine's name"),
        ("machine Transfer\n@states\n  init Idle\n  stat Sending", 4, "Expected a state"),
        ("machine Transfer\n@states\n  init Idle\n@enrty Idle / log", 4, "Expected a state"),
        ("machine Transfer\n@states\n  init Idle # a\0b", 3, "Unexpected NUL character"),
        ("machine Transfer\n@states\n  init 1", 3, "Expected state name"),
        ("machine Transfer\n@states\n  init Idle Sending", 3, "Unexpected 'Sending'"),
        ("machine Transfer\n@states\n  init Idle\n  state Sending @histroy", 4, "Unexpected '@histroy'"),
    ])
    func unreadableDeclaration(source: String, number: Int, message: String) {
        let error = #expect(throws: UrkelParseError.self) { try UrkelParser.parse(source) }
        #expect(error?.line == number)
        #expect(error?.message.contains(message) == true, "\(error?.message ?? "")")
    }

    @Test("'always' needs no space after it", arguments: ["always-> Done", "always[ready] -> Done", "always -> Done"])
    func always(event: String) throws {
        let file = try UrkelParser.parse("machine A\n@states\n  init Idle\n  final Done\n@transitions\n  Idle -> \(event)")
        #expect(file.transitionStmts.first?.event == .always)
    }

    @Test("Braces that hold no state are an error, and the last one may be missing")
    func braces() throws {
        let empty = try UrkelParser.parse("machine A\n@states\n  init Idle\n  state Open {\n  }")
        #expect(UrkelValidator.validate(empty).contains { $0.severity == .error && $0.message.contains("no nested states") })
        let unclosed = try UrkelParser.parse("machine A\n@states\n  init Idle\n  state Open {\n    init Quiet")
        #expect(unclosed.states.map(\.name) == ["Idle", "Open"])
    }

    // MARK: - Generated Swift

    @Test("Two events that need the same values are one method of the combined state", arguments: ["", " @pure"])
    func overloadsMerge(modifier: String) throws {
        let machine = try emit("""
            machine Transfer\(modifier)
            @states
              init Idle
              state Sending
              final(reason: String) Failed
            @transitions
              Idle -> fail -> Failed
              Idle -> send -> Sending
              Sending -> fail(reason: String) -> Failed
            """).stateMachine
        #expect(occurrences(of: "mutating func fail(", in: machine) == 1)
    }

    @Test("Two events of one state that need the same values are an error")
    func ambiguousOverloads() throws {
        #expect(throws: SwiftSyntaxEmitterError.self) {
            try emit("""
                machine Transfer
                @states
                  init Idle
                  final(reason: String) Failed
                @transitions
                  Idle -> fail -> Failed
                  Idle -> fail(reason: String) -> Failed
                """)
        }
    }

    @Test("A transition that is never tried asks for nothing")
    func shadowedTransitions() throws {
        let machine = try emit("""
            machine Reader
            @states
              init Closed
              state Open {
                init Loading
                state(page: Int) Reading
                Loading -> always -> Closed
              }
            @transitions
              Closed -> open -> Open
              Open -> always -> Open.Reading
            """).stateMachine
        #expect(machine.contains("mutating func autoTransition() async throws"))
    }

    @Test("A reaction that only names a final state changes nothing")
    func aReactionWithoutAMove() throws {
        let machine = try emit("""
            machine Radio
            @import Scanner
            @states
              init Off
              final Gone
            @transitions
              Off -> leave -> Gone
              @on Scanner::Ready, Gone -> Off
            """).stateMachine
        #expect(machine.contains("public borrowing func onScannerReady() async"))
    }

    @Test("A sub-machine started inside a nested state is the same as one started outside the braces")
    func aForkInANestedState() throws {
        func machine(inner: String, outer: String) throws -> EmittedFiles {
            try emit("""
                machine Radio
                @import Scanner
                @states
                  init Off
                  state On {
                    init Idle
                    state Scanning
                    \(inner)
                  }
                @transitions
                  Off -> turnOn -> On
                  \(outer)
                """)
        }
        let inside = try machine(inner: "Idle -> scan -> Scanning => Scanner.init", outer: "")
        let outside = try machine(inner: "", outer: "On.Idle -> scan -> Scanning => Scanner.init")
        #expect(inside.stateMachine == outside.stateMachine)
        #expect(inside.client == outside.client)
        #expect(!inside.stateMachine.contains("import Scanner"))
        #expect(throws: SwiftSyntaxEmitterError.self) { try machine(inner: "Idle -> scan -> Scanning => Scanner.init(band: band)", outer: "") }
    }

    @Test("A sub-machine or region that nothing declares is an error", arguments: [
        ("  Off -> go -> On\n  @on Scaner::Ready -> Off", "'@on Scaner::…'"),
        ("  Off -> go -> On\n  @on Scaner::done -> Off", "'@on Scaner::…'"),
        ("  Off -> go -> On\n  @on Work.Scan::Ready -> Off", "'@on Work.Scan::…'"),
        ("  Off -> go -> On => Scaner.init", "'Scaner' which is not declared"),
    ])
    func undeclaredMachines(transitions: String, message: String) throws {
        let file = try UrkelParser.parse(
            "machine Radio\n@import Scanner\n@states\n  init Off\n  state On\n@transitions\n\(transitions)\n")
        let errors = UrkelValidator.validate(file).filter { $0.severity == .error }
        #expect(errors.count == 1 && errors[0].message.contains(message), "\(errors)")
    }

    @Test("A sub-machine that nothing declares is an error inside a nested state, and a declared region is fine")
    func declaredMachines() throws {
        let nested = try UrkelParser.parse("""
            machine Radio
            @states
              init Off
              state On {
                init Idle
                state Scanning
                Idle -> scan -> Scanning => Scanner.init
              }
            @transitions
              Off -> turnOn -> On
            """)
        #expect(UrkelValidator.validate(nested).map(\.code) == [.undeclaredImportInFork])
        let parallel = try UrkelParser.parse("""
            machine Job
            @parallel Work
              region Scan
                @states
                  init Waiting
                  final Scanned
                @transitions
                  Waiting -> scan -> Scanned
            @states
              init Idle
              state Work
              final Done
            @transitions
              Idle -> start -> Work
              @on Work::done -> Done
              @on Work.Scan::Scanned -> Done
            """)
        #expect(UrkelValidator.validate(parallel).filter { $0.severity == .error }.isEmpty)
    }

    @Test("Names that Swift reserves are escaped, and only where it needs them")
    func keywords() throws {
        let files = try emit("""
            machine Playlist
            @states
              init Default
              state(in: Int) Repeat
            @transitions
              Default -> continue(in: Int) [is] -> Repeat / return
              Repeat -> init -> Default
            """)
        #expect(files.stateMachine.contains("consuming func `continue`(in: Int)"))
        #expect(files.stateMachine.contains("case `default`(PlaylistMachine<PlaylistPhase.Default>)"))
        #expect(files.stateMachine.contains("public var `in`: Int"))
        #expect(files.client.contains("public var continueToRepeat:"))
        #expect(files.client.contains("public var `return`:"))
    }

    @Test("Names that Swift can't tell apart are an error that says so", arguments: [
        ("machine A\n@states\n  init Idle\n  state(retry: Int) Failed\n@transitions\n  Failed -> retry -> Idle", "data with the same name"),
        ("machine A\n@states\n  init Idle\n  state(self: Int) Failed\n@transitions\n  Idle -> go -> Failed", "data named 'self'"),
        ("machine A @pure\n@states\n  init Idle\n  state Type\n@transitions\n  Idle -> go -> Type", "a state named 'Type'"),
    ])
    func impossibleNames(source: String, message: String) throws {
        let file = try UrkelParser.parse(source)
        let error = #expect(throws: SwiftSyntaxEmitterError.self) { try SwiftSyntaxEmitter().emit(file: file) }
        #expect(error?.localizedDescription.contains(message) == true, "\(error?.localizedDescription ?? "")")
    }

    @Test("A state named None keeps its data")
    func aStateNamedNone() throws {
        let machine = try emit("""
            machine Choice
            @states
              init Idle
              state(reason: String) None
            @transitions
              Idle -> skip(reason: String) -> None
            """).stateMachine
        #expect(machine.contains("case _none(reason: String)"))
    }

    @Test("A type that isn't Swift is named in the error")
    func aTypeThatIsNotSwift() throws {
        let error = #expect(throws: SwiftSyntaxEmitterError.self) {
            try emit("machine A\n@states\n  init(url: U RL) Idle\n@transitions\n  Idle -> go -> Idle")
        }
        #expect(error?.localizedDescription.contains("'U RL' isn't a Swift type") == true)
    }
}
