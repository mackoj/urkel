import Foundation
import Testing
import UrkelAST
import UrkelEmitterSwift
import UrkelParser
import UrkelValidation

/// A mistake in a `.urkel` file is reported, and what the file says reaches the generated Swift.
@Suite("Generated API")
struct GeneratedAPITests {
    private static func machine(_ transitions: String) -> String {
        """
        ## Moves money.
        machine Transfer
        @states
          init Idle
          ## Waiting for the bank.
          state Sending
          final Done
        @transitions
        \(transitions)
        """
    }

    @Test(
        "A malformed statement is an error on its line",
        arguments: [
            ("Idle -> send / track -> Sending", "An action goes after the destination"),
            ("Idle -> send -> Sending oops", "Unexpected 'oops'"),
            ("Idle -> send -> Sending / track,", "Expected an action name"),
            ("Idle send Sending", "Expected a transition"),
        ])
    func malformedStatement(line: String, message: String) {
        let error = #expect(throws: UrkelParseError.self) { try UrkelParser.parse(Self.machine("  \(line)")) }
        #expect(error?.line == 9)
        #expect(error?.message.contains(message) == true)
    }

    @Test func aTrailingCommentIsNotPartOfAnActionName() throws {
        let file = try UrkelParser.parse(
            """
            machine Transfer
            @states
              init Idle
              final Done
            @entry Done / celebrate, log  # confetti
            @transitions
              Idle -> send -> Done / track  # analytics
            """)
        #expect(file.transitionStmts.first?.action?.actions == ["track"])
        #expect(file.entryExitHooks.first?.actions == ["celebrate", "log"])
    }

    @Test func aTransitionWithoutDestinationIsAnError() throws {
        let file = try UrkelParser.parse(Self.machine("  Idle -> send"))
        #expect(UrkelValidator.validate(file).contains { $0.code == .missingDestination && $0.severity == .error })
    }

    @Test func nestedStatesAreReachable() throws {
        let file = try UrkelParser.parse(
            """
            machine Player
            @states
              init Idle
              state Active {
                init Buffering
                state Playing
                state Orphan
                Buffering -> ready -> Playing
              }
              final Stopped
            @transitions
              Idle -> load -> Active
              Active -> stop -> Stopped
            """)
        let unreachable = UrkelValidator.validate(file).filter { $0.code == .unreachableState }.map(\.message)
        #expect(unreachable == ["Unreachable state: Orphan"])
    }

    @Test func docCommentsReachTheSwift() throws {
        let source = Self.machine("  Idle -> send -> Sending\n  Sending -> finish -> Done")
        let swift = try SwiftSyntaxEmitter().emit(file: UrkelParser.parse(source)).stateMachine
        #expect(swift.contains("/// Moves money.\n///\n/// A type-safe, move-only Transfer"))
        #expect(swift.contains("    /// Waiting for the bank.\n    public enum Sending {}"))
    }

    /// The parent's events don't apply in a final child, which has no methods.
    @Test func aFinalChildIsLeftAloneByItsParentsEvents() throws {
        let file = try UrkelParser.parse(
            """
            machine Job
            @states
              init Idle
              state Active {
                init Working
                final Finished
                Working -> finish -> Finished
              }
              final Stopped
            @transitions
              Idle -> start -> Active
              Active -> stop -> Stopped
            """)
        let swift = try SwiftSyntaxEmitter().emit(file: file).stateMachine
        let stop = swift.components(separatedBy: "mutating func stop() async throws").last ?? ""
        #expect(stop.contains("case .working(let _machine):"))
        #expect(!stop.contains("case .finished(let _machine):"))
        #expect(stop.contains("default: throw _refusal(of: .stop)"))
    }

    private static func emit(_ source: String) throws -> EmittedFiles {
        try SwiftSyntaxEmitter().emit(file: UrkelParser.parse(source))
    }

    @Test(
        "A part of the language that generates nothing is an error",
        arguments: [
            ("Idle -*> progress(done: Int) [ready]\n  Idle -> send -> Done", "a guard on the output event 'Idle -*> progress'"),
            ("Idle -*> send(done: Int)\n  Idle -> send -> Done", "'send' as an output event and as an event that is sent"),
            ("Idle -*> progress(done: Int)\n  Sending -*> progress\n  Idle -> send -> Done", "two output events named 'progress'"),
            ("Idle -*> send [ready] / log\n  Idle -> stop -> Done", "a guard on an in-place '-*>'"),
            ("Idle -> after(1s) -> Done\n  Idle -> after(2s) -> Sending", "different 'after(…)' in 'Idle'"),
            ("Idle -> after(1s) -> Done\n  Idle -> after(1s) -> Sending", "several 'after(…)' in 'Idle' without a guard"),
            ("Idle -*> after(1s) / log\n  Idle -> send -> Done", "'Idle -*> after(…)'"),
        ])
    func unsupported(transitions: String, message: String) {
        let error = #expect(throws: SwiftSyntaxEmitterError.self) {
            try Self.emit(Self.machine("  \(transitions)"))
        }
        #expect(error?.errorDescription?.contains(message) == true)
    }

    @Test func nestedFeaturesThatGenerateNothingAreErrors() {
        func job(_ header: String, _ child: String, _ inner: String) -> String {
            """
            machine Job
            @states
              init Idle
              state Active \(header){
                init Working
                \(child)
                \(inner)
              }
              final Stopped
            @transitions
              Idle -> start -> Active
              Active -> stop -> Stopped
            """
        }
        for source in [
            job("", "state Waiting", "Working -> after(1s) -> Waiting\n    Working -> after(2s) -> Waiting"),
            job("", "state Waiting", "Working -> after(1s) -> Waiting\n    Working -> after(1s) -> Waiting"),
        ] {
            #expect(throws: SwiftSyntaxEmitterError.self) { try Self.emit(source) }
        }
    }

    @Test func anActionReceivesWhatAllItsEventsCarry() throws {
        let files = try Self.emit(
            """
            machine Transfer
            @states
              init Idle
              state Sending
              final Done
            @entry Sending / show
            @transitions
              Idle -> send(amount: Int, to: String) -> Sending / log, show
              Sending -*> resend(amount: Int) / log, retry
              Sending -> finish -> Done
            """)
        #expect(files.client.contains("public var log: @Sendable (_ amount: Int) async -> Void = { _ in }"))
        #expect(files.client.contains("public var retry: @Sendable (_ amount: Int) async -> Void = { _ in }"))
        #expect(files.client.contains("public var show: @Sendable () async -> Void = {}"))
        #expect(files.stateMachine.contains("await _effects.log(amount)"))
        #expect(files.stateMachine.contains("await _effects.show()"))
    }

    @Test func eventsThatDifferByTheirPayloadAreOverloads() throws {
        let files = try Self.emit(
            """
            machine Transfer
            @states
              init Idle
              final Done
            @transitions
              Idle -> fail -> Done
              Idle -> fail(reason: String) -> Done
            """)
        #expect(files.stateMachine.contains("consuming func fail() async throws"))
        #expect(files.stateMachine.contains("consuming func fail(reason: String) async throws"))
        #expect(files.stateMachine.contains("try await _effects.failReason(reason)"))
    }

    @Test func aMachineNamedMachineIsNotCalledMachineMachine() throws {
        let files = try Self.emit(
            """
            machine VendingMachine
            @states
              init Idle
              final Done
            @transitions
              Idle -> stop -> Done
            """)
        #expect(files.stateMachine.contains("public struct VendingMachine<Phase>"))
        #expect(!(files.stateMachine + files.client).contains("MachineMachine"))
    }

    /// The emitter can't know every Foundation type, so an explicit import is kept.
    @Test func anExplicitFoundationImportIsKept() throws {
        let files = try Self.emit("@import Foundation\n" + Self.machine("  Idle -> send -> Done"))
        #expect(files.stateMachine.contains("public import Foundation"))
    }

    /// An unused public import is a warning, so the client imports Foundation only for what it names.
    @Test func eachFileImportsFoundationForItsOwnTypes() throws {
        let files = try Self.emit(
            """
            machine Transfer
            @states
              init Idle
              state(since: Date) Sending
              final Done
            @transitions
              Idle -> send -> Sending
              Sending -> finish -> Done
            """)
        #expect(files.stateMachine.contains("public import Foundation"))
        #expect(!files.client.contains("import"))
    }

    @Test(
        "A guard receives what every event using it carries",
        arguments: [
            ("Idle -> send(pin: String) [ok] -> Done", "(_ pin: String) async -> Bool", "if await _effects.ok(pin)"),
            ("Idle -> send(pin: String) [!ok] -> Done", "(_ pin: String) async -> Bool", "if !(await _effects.ok(pin))"),
            (
                "Idle -> send(pin: String, at: Int) [ok] -> Done\n  Sending -> retry(pin: String) [ok] -> Done",
                "(_ pin: String) async -> Bool", "if await _effects.ok(pin)"
            ),
            (
                "Idle -> send(pin: String) [ok] -> Done\n  Sending -> always [ok] -> Done",
                "() async -> Bool", "if await _effects.ok()"
            ),
        ])
    func guardValues(transitions: String, type: String, call: String) throws {
        let files = try Self.emit(Self.machine("  \(transitions)"))
        #expect(files.client.contains("public var ok: @Sendable \(type)"))
        #expect(files.stateMachine.contains(call))
    }

    @Test func aParameterOfStartDoesNotHideTheClientsProperties() throws {
        let files = try Self.emit(
            """
            machine Transfer: TransferContext
            @states
              init(context: Int, effects: String) Idle
              final Done
            @transitions
              Idle -> stop -> Done
            """)
        #expect(files.client.contains("_context: self.context(context, effects)"))
        #expect(files.client.contains("_effects: self.effects"))
    }

    // MARK: - @pure

    private static func pure(_ transitions: String, header: String = "@pure", hooks: String = "") -> String {
        """
        machine Transfer\(header.hasPrefix(":") ? "" : " ")\(header)
        @states
          init Idle
          state Sending(amount: Int)
          final Done
        \(hooks)
        @transitions
        \(transitions)
        """
    }

    @Test(arguments: ["@pure", "@pure  # a value", ": TransferContext @pure"])
    func pureIsParsedAndPrinted(header: String) throws {
        let file = try UrkelParser.parse(Self.pure("  Idle -> stop -> Done", header: header))
        #expect(file.isPure)
        #expect(file.machineName == "Transfer")
        #expect(file.contextType == (header.hasPrefix(":") ? "TransferContext" : nil))
        #expect(try UrkelParser.parse(UrkelParser().printFile(file)) == file)
    }

    @Test func anUnknownModifierIsAnError() {
        let error = #expect(throws: UrkelParseError.self) {
            try UrkelParser.parse(Self.pure("  Idle -> stop -> Done", header: "@fast"))
        }
        #expect(error?.message.contains("Unexpected '@fast'") == true)
        #expect(error?.line == 1)
    }

    @Test(
        "A pure machine rejects what it would ignore",
        arguments: [
            ("Idle -> stop -> Done / log", "an action: 'Idle -> stop'"),
            ("Idle -> stop [ready] -> Done", "a guard: 'Idle -> stop'"),
            ("Idle -> after(1s) -> Done", "a timer: 'Idle -> after'"),
            ("Idle -> always -> Done", "'always': 'Idle -> always'"),
            ("Idle -*> poke / log", "an in-place transition: 'Idle -*> poke'"),
            ("Idle -> stop -> Done => Bank.init", "a sub-machine: 'Idle -> stop'"),
            ("@on Bank::Closed -> Done", "a reaction: '@on Bank'"),
            ("Idle -> send(amount: Double) -> Sending", "'Idle -> send' loses 'amount'. Add 'amount: Double' to 'Sending'"),
            ("* -> stop(reason: String) -> Done", "'* -> stop' loses 'reason'"),
        ])
    func impure(transitions: String, message: String) throws {
        let file = try UrkelParser.parse(Self.pure("  \(transitions)"))
        let messages = UrkelValidator.validate(file).filter { $0.code == .impureMachine && $0.severity == .error }.map(\.message)
        #expect(messages.contains { $0.contains(message) }, "\(messages)")
    }

    @Test func aPureMachineHasNoContextOrHooks() throws {
        let file = try UrkelParser.parse(Self.pure(
            "  Idle -> send(amount: Int) -> Sending", header: ": TransferContext @pure", hooks: "@entry Done / log"))
        let messages = UrkelValidator.validate(file).filter { $0.code == .impureMachine }.map(\.message)
        #expect(messages.count == 2)
        #expect(messages.first?.contains("'TransferContext'") == true)
        #expect(messages.last?.contains("'@entry Done'") == true)
    }

    @Test func aPureMachineIsSynchronousAndHasNoClient() throws {
        let files = try Self.emit(Self.pure("  Idle -> send(amount: Int) -> Sending\n  Sending -> finish -> Done"))
        #expect(files.stateMachine.contains("public enum TransferState: Equatable, Sendable {"))
        #expect(files.stateMachine.contains("public mutating func send(amount: Int) throws(TransferRefusal) {"))
        #expect(files.stateMachine.contains("fileprivate init(amount: Int)"))
        #expect(!files.stateMachine.contains("async"))
        #expect(files.client.split(separator: "\n").allSatisfy { $0.hasPrefix("//") })
    }

    // MARK: - @snapshot and @observable

    private static func modified(
        _ modifiers: String, transitions: String = "Idle -> send(amount: Int) -> Sending\n  Sending -> finish -> Done"
    ) -> String {
        """
        machine Transfer\(modifiers)
        @states
          init Idle
          state(amount: Int) Sending
          final Done
        @transitions
          \(transitions)
        """
    }

    @Test(
        "Modifiers keep their order",
        arguments: [
            (": TransferContext @snapshot @observable", [.snapshot, .observable]),
            (" @pure @snapshot  # saved", [.pure, .snapshot]),
            ("", []),
        ] as [(String, [MachineModifier])])
    func modifiersAreParsedAndPrinted(header: String, modifiers: [MachineModifier]) throws {
        let file = try UrkelParser.parse(Self.modified(header))
        #expect(file.modifiers == modifiers)
        #expect(try UrkelParser.parse(UrkelParser().printFile(file)) == file)
    }

    @Test func aRepeatedModifierIsAnError() {
        let error = #expect(throws: UrkelParseError.self) { try UrkelParser.parse(Self.modified(" @snapshot @snapshot")) }
        #expect(error?.message.contains("'@snapshot' is written twice") == true)
        #expect(error?.line == 1)
    }

    @Test(
        "A modifier that the machine can't have is an error",
        arguments: [
            (" @observable", "Idle -> stop -> Done", "Add '@snapshot'"),
            (" @pure @observable", "Idle -> stop -> Done", "Remove '@observable'"),
            (" @snapshot", "Idle -> stop -> Done => Bank.init", "can't hold the sub-machine 'Bank'"),
            (" @snapshot", "@on Bank::Closed -> Done", "can't hold the sub-machine 'Bank'"),
            (" @snapshot", "Idle -> snapshot -> Done", "The event 'snapshot'"),
            (" @snapshot @observable", "Idle -> isBusy -> Done", "The event 'isBusy'"),
        ])
    func invalidModifier(modifiers: String, transitions: String, message: String) throws {
        let file = try UrkelParser.parse(Self.modified(modifiers, transitions: transitions))
        let messages = UrkelValidator.validate(file).filter { $0.code == .invalidModifier && $0.severity == .error }.map(\.message)
        #expect(messages.count == 1)
        #expect(messages.first?.contains(message) == true, "\(messages)")
    }

    @Test(arguments: [" @snapshot", " @snapshot @observable", " @pure @snapshot", ": TransferContext @snapshot @observable"])
    func aValidModifierIsAccepted(modifiers: String) throws {
        let file = try UrkelParser.parse(Self.modified(modifiers))
        #expect(!UrkelValidator.validate(file).contains { $0.severity == .error })
    }

    /// Codable and Observation are asked of those who opt in only.
    @Test func nothingIsGeneratedWithoutTheModifiers() throws {
        let plain = try Self.emit(Self.modified("")).stateMachine
        for word in ["Codable", "Snapshot", "Observation", "Model"] { #expect(!plain.contains(word)) }
        let snapshot = try Self.emit(Self.modified(" @snapshot")).stateMachine
        #expect(snapshot.contains("public struct TransferSnapshot: Codable, Equatable, Sendable {"))
        #expect(!snapshot.contains("Observation"))
        let observable = try Self.emit(Self.modified(" @snapshot @observable")).stateMachine
        #expect(observable.contains("public import Observation"))
        #expect(observable.contains("public final class TransferModel {"))
    }

    @Test func thePureSnapshotIsTheStateItself() throws {
        let files = try Self.emit(Self.modified(" @pure @snapshot"))
        #expect(files.stateMachine.contains("public enum TransferState: Codable, Equatable, Sendable {"))
        #expect(!files.stateMachine.contains("TransferSnapshot"))
    }

    // MARK: - Nested states

    private static func nested(_ transitions: String, inner: String = "", hooks: String = "") -> String {
        """
        machine Player
        @states
          init Idle
          state Active {
            init Playing
            state Paused
            Playing -> pause -> Paused
            \(inner)
          }
          final Stopped
        \(hooks)
        @transitions
          \(transitions)
        """
    }

    @Test(
        "A transition from a nested state is the same inside and outside the braces",
        arguments: ["Active.Paused -> eject -> Stopped", "Paused -> eject -> Stopped"])
    func nestedSource(transition: String) throws {
        let outside = try Self.emit(Self.nested("Idle -> load -> Active\n  \(transition)"))
        let inside = try Self.emit(Self.nested("Idle -> load -> Active", inner: "Paused -> eject -> Stopped"))
        #expect(outside.stateMachine == inside.stateMachine)
        #expect(outside.stateMachine.contains("public consuming func eject()"))
    }

    @Test func aTransitionEntersANestedState() throws {
        let source = Self.nested("Idle -> loadPaused -> Active.Paused", hooks: "@entry Active.Paused / showPause")
        let machine = try Self.emit(source).stateMachine
        #expect(machine.contains("func loadPaused() async throws -> PlayerMachine<PlayerPhase.Active.Paused>"))
        #expect(machine.contains("await _effects.showPause()"))
    }

    @Test(
        "An unknown state is an error wherever it is written",
        arguments: [
            ("Idle -> load -> Active.Nope", "", "'Nope' isn't a nested state of 'Active'"),
            ("Active.Nope -> stop -> Stopped", "", "'Nope' isn't a nested state of 'Active'"),
            ("Idle -> load -> Active", "Paused -> eject -> Nope", "Unresolved state reference: Nope"),
            ("Idle -> load -> Active", "Nope -> eject -> Paused", "Unresolved state reference: Nope"),
            ("@on Sub::Ready, Nope -> Stopped", "", "Unresolved state reference: Nope"),
            ("@on Sub::Ready, Active.Paused -> Nope", "", "Unresolved state reference: Nope"),
        ])
    func unknownNestedState(transition: String, inner: String, message: String) throws {
        let source = Self.nested(transition, inner: inner).replacingOccurrences(of: "@states", with: "@import Sub\n@states")
        let file = try UrkelParser.parse(source)
        let errors = UrkelValidator.validate(file).filter { $0.severity == .error }
        #expect(errors.map(\.code) == [.undefinedStateReference])
        #expect(errors.first?.message.contains(message) == true, "\(errors)")
    }

    /// Whatever leaves a nested state by its full name makes its destination reachable.
    @Test func statesReachedFromANestedStateAreReachable() throws {
        let file = try UrkelParser.parse(Self.nested("Idle -> load -> Active\n  Active.Paused -> eject -> Stopped"))
        #expect(UrkelValidator.validate(file).isEmpty)
    }

    @Test("The output of '*' is the machine's, except in a state that sends its own")
    func machineOutputs() throws {
        let machine = try Self.emit(Self.nested(
            "Idle -> load -> Active\n  Active -> stop -> Stopped\n  * -*> level(db: Float)\n  Idle -*> level(db: Float)")).stateMachine
        #expect(machine.contains("_outputs?.stream(_effects.level())"))
        #expect(machine.contains("_outputsUntilFinal?.stream(_effects.level())"))
        #expect(machine.contains("_outputsUntilFinal: _outputsUntilFinal"))
        #expect(machine.contains("_outputsUntilFinal?.finish()"))
        #expect(machine.contains("until the machine reaches a final state."))
        #expect(machine.contains("until the machine leaves `Idle`."))
    }

    @Test func historyReturnsTheCombinedState() throws {
        let source = Self.nested("Idle -> resume -> Active.History").replacingOccurrences(of: "Active {", with: "Active @history {")
        let machine = try Self.emit(source).stateMachine
        #expect(machine.contains("func resume() async throws -> PlayerState {"))
        #expect(machine.contains("switch _activeHistory {"))
        // Nothing to remember when nothing comes back.
        let unused = source.replacingOccurrences(of: "Active.History", with: "Active")
        #expect(try !Self.emit(unused).stateMachine.contains("History"))
    }

    @Test(
        "History needs a state that remembers",
        arguments: [
            ("  state Active {\n    init On\n  }", "Idle -> resume -> Active.History", "'Active' does not declare '@history'"),
            ("  state Active @history", "Idle -> resume -> Active", "'Active' has no nested states"),
            ("  state Active @history {\n    init On\n  }", "Active.History -> stop -> Idle", "Active.History"),
        ])
    func invalidHistory(state: String, transition: String, message: String) throws {
        let file = try UrkelParser.parse("machine M\n@states\n  init Idle\n\(state)\n@transitions\n  \(transition)")
        let errors = UrkelValidator.validate(file).filter { $0.severity == .error }
        #expect(errors.count == 1)
        #expect(errors.first?.message.contains(message) == true, "\(errors)")
    }

    private static let session = """
        machine Session
        @states
          init SignedOut
          state(user: String) SignedIn @history {
            init Active
            state(page: Int) Reading
            Active -> read(page: Int) -> Reading
          }
          final Done
        @transitions
          SignedOut -> signIn(user: String) -> SignedIn
          SignedIn -> leave -> Done
        """

    @Test func aParentsDataIsParsedAndPrinted() throws {
        let file = try UrkelParser.parse(Self.session)
        guard case .compound(let signedIn) = file.states[1] else {
            Issue.record("Expected nested states: \(file.states[1])")
            return
        }
        #expect(signedIn.name == "SignedIn")
        #expect(signedIn.params.map(\.label) == ["user"])
        #expect(signedIn.history == .shallow)
        #expect(try UrkelParser.parse(UrkelParser().printFile(file)) == file)
        let machine = try Self.emit(Self.session).stateMachine
        #expect(machine.contains("case reading(user: String, page: Int)"))
        // The parent's data isn't asked for again.
        #expect(machine.contains("func read(page: Int) async throws"))
    }

    @Test func aCommentMayFollowABrace() throws {
        let commented = Self.session
            .replacingOccurrences(of: "@history {", with: "@history {  # remembers")
            .replacingOccurrences(of: "  }\n", with: "  }  # SignedIn\n")
        #expect(try UrkelParser.parse(commented) == UrkelParser.parse(Self.session))
    }

    @Test func aChildCannotRepeatItsParentsData() throws {
        let file = try UrkelParser.parse(Self.session.replacingOccurrences(of: "state(page: Int)", with: "state(user: Int)"))
        let errors = UrkelValidator.validate(file).filter { $0.severity == .error }
        #expect(errors.map(\.code) == [.duplicateStateData])
    }

    /// On a first visit there would be no data to come back with.
    @Test func historyNeedsAnInitialStateWithoutDataOfItsOwn() {
        let source = Self.session.replacingOccurrences(of: "init Active", with: "init(tab: Int) Active")
            + "\n  SignedOut -> resume(user: String) -> SignedIn.History"
        #expect(throws: SwiftSyntaxEmitterError.self) { try Self.emit(source) }
    }

    @Test func aTimerInANestedStateIsItsOwn() throws {
        let machine = try Self.emit(Self.session.replacingOccurrences(of: "SignedIn -> leave", with: "SignedIn -> after(5s)")
            + "\n  SignedIn.Reading -> after(1s) [idle] -> SignedIn.Active").stateMachine
        #expect(machine.contains("public consuming func startSignedInTimer("))
        #expect(machine.contains("public consuming func startTimer("))
        #expect(machine.contains("func timerFired() async throws -> SessionState {"))
        #expect(machine.contains("func toDone() async throws -> SessionMachine<SessionPhase.Done>"))
    }
}
