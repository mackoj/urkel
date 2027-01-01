import Testing
import UrkelAST
import UrkelEmitterSwift
import UrkelParser
import UrkelValidation

/// The default entry points throw one concrete error type (typed throws, SE-0413) and are `Sendable`, so callers can
/// catch without a cast and share one parser or emitter across tasks.
@Suite("Typed throws and Sendable entry points")
struct TypedThrowsAndSendableTests {

    static let valid = """
        machine Toggle
        @states
          init Off
          state On
          final Done
        @transitions
          Off -> flip -> On
          On -> flip -> Off
          On -> stop -> Done
        """

    @Test("UrkelParser.parse throws UrkelParseError without a cast")
    func parseThrowsTypedError() {
        do {
            _ = try UrkelParser.parse("machine M\n@states\n  init Idle\n@transitions\n  Idle ->\n")
            Issue.record("Expected a parse error")
        } catch {
            let typed: UrkelParseError = error
            #expect(!typed.message.isEmpty)
        }
    }

    @Test("The instance parse method throws UrkelParseError too")
    func instanceParseThrowsTypedError() {
        #expect(throws: UrkelParseError.self) {
            _ = try UrkelParser().parse(source: "@states\n  init Idle\n@transitions\n  Idle ->\n", machineNameFallback: "M")
        }
    }

    @Test("SwiftSyntaxEmitter.validate throws SwiftSyntaxEmitterError without a cast")
    func emitterValidateThrowsTypedError() {
        do {
            try SwiftSyntaxEmitter().validate(source: "struct {")
            Issue.record("Expected a syntax error")
        } catch {
            let typed: SwiftSyntaxEmitterError = error
            switch typed {
            case .syntaxError(let message): #expect(!message.isEmpty)
            case .unsupported: Issue.record("Expected a syntax error")
            }
        }
    }

    @Test("UrkelValidator.validateThrowing throws UrkelValidationError without a cast")
    func validateThrowingIsTyped() {
        let file = UrkelFile(machineName: "M", states: [.simple(SimpleStateDecl(kind: .state, name: "Running"))])
        do {
            try UrkelValidator.validateThrowing(file)
            Issue.record("Expected a validation error")
        } catch {
            let typed: UrkelValidationError = error
            #expect(!typed.message.isEmpty)
        }
    }

    @Test("One parser, validator and emitter shared across tasks give the serial results")
    func sharedAcrossTasks() async throws {
        let parser = UrkelParser()
        let emitter = SwiftSyntaxEmitter()
        let serial = try emitter.emit(file: parser.parse(source: Self.valid)).stateMachine

        let results = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    let file = try parser.parse(source: Self.valid)
                    #expect(UrkelValidator.validate(file).allSatisfy { $0.severity != .error })
                    return try emitter.emit(file: file).stateMachine
                }
            }
            var all: [String] = []
            for try await result in group { all.append(result) }
            return all
        }

        #expect(results.count == 8)
        #expect(results.allSatisfy { $0 == serial })
    }
}
