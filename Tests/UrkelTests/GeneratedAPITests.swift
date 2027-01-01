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
        let stop = swift.components(separatedBy: "func stop() async throws -> JobState").last ?? ""
        #expect(stop.contains("case .finished(let m):\n                return .active(JobActiveState.finished(m))"))
    }
}
