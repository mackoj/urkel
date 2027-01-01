import Testing
import UrkelAST
import UrkelEmitterSwift
import UrkelParser

/// What the generated source must say for a client to compile and behave. `Examples/Showcase` compiles and runs it.
@Suite("Generated code")
struct GeneratedCodeTests {
    private func emit(_ source: String, accessLevel: GeneratedAccessLevel = .public) throws -> EmittedFiles {
        try SwiftSyntaxEmitter(accessLevel: accessLevel).emit(file: UrkelParser.parse(source))
    }

    private let toggle = """
        machine Toggle
        @states
          init Off
          state On
          final Gone
        @transitions
          Off -> flip -> On
          On -> flip -> Off
          On -> remove -> Off
          * -> remove -> Gone
        """

    @Test("by default the output imports nothing")
    func importsNothing() throws {
        let files = try emit(toggle)
        #expect(files.dependency == nil)
        for source in [files.stateMachine, files.client] {
            #expect(!source.contains("import "))
        }
    }

    @Test("a Foundation type in a signature imports Foundation publicly")
    func foundationIsImportedWhenNeeded() throws {
        let files = try emit("""
            machine Loader
            @states
              init Idle
              final Done
            @transitions
              Idle -> load(urls: [URL]) -> Done
            """)
        #expect(files.stateMachine.contains("public import Foundation"))
        #expect(files.client.contains("public import Foundation"))
    }

    @Test("a wildcard becomes a transition of every phase that does not handle the event itself")
    func wildcardsExpand() throws {
        let machine = try emit(toggle).stateMachine
        #expect(!machine.contains("_unknown"))
        #expect(machine.contains("/// Transitions from `Off` to `Gone`."))
        #expect(machine.contains("/// Transitions from `On` to `Off`."))
        #expect(!machine.contains("/// Transitions from `On` to `Gone`."))
    }

    @Test("a machine without a context calls its closures")
    func contextlessTransitionsCallTheirClosure() throws {
        let machine = try emit(toggle).stateMachine
        #expect(machine.contains("consuming func flip() async throws -> ToggleMachine<TogglePhase.On>"))
        #expect(machine.contains("try await _effects.flip()"))
    }

    @Test("a guard without an else branch keeps the phase")
    func unmatchedGuardStays() throws {
        let machine = try emit("""
            machine Door
            @states
              init Locked
              final Open
            @transitions
              Locked -> push [unlocked] -> Open
            """).stateMachine
        #expect(machine.contains("return .locked(self)"))
        #expect(!machine.contains("fatalError"))
    }

    @Test("data that no event provides becomes a parameter; data the phase already has is carried over")
    func stateDataIsNeverMissing() throws {
        let machine = try emit("""
            machine Session
            @states
              init Idle
              state(user: String) Active
              final(user: String) Closed
            @transitions
              Idle -> open -> Active
              Active -> close -> Closed
            """).stateMachine
        #expect(machine.contains("consuming func open(user: String) async throws"))
        #expect(machine.contains("consuming func close() async throws"))
        #expect(machine.contains("let user = self.user"))
    }

    @Test("an event, an action and a guard can share a name")
    func namesDoNotCollide() throws {
        let client = try emit("""
            machine Door
            @states
              init Open
              final Shut
            @entry Shut / lock
            @transitions
              Open -> lock [lock] -> Shut
              Open -> lock [else] -> Open
              Open -> slam -> Shut
              Open -> slam(force: Int) -> Shut
            """).client
        for name in ["lockToShut", "lockToOpen", "lock", "lockGuard", "slam", "slamForce"] {
            #expect(client.contains("public var \(name): "))
        }
    }

    @Test("a sub-machine is not imported as a module")
    func subMachinesAreNotModules() throws {
        let machine = try emit("""
            machine Scale
            @import Radio
            @import CoreBluetooth
            @states
              init Off
              final On
            @transitions
              Off -> start -> On => Radio.init
            """).stateMachine
        #expect(!machine.contains("import Radio"))
        #expect(machine.contains("public import CoreBluetooth"))
    }

    @Test("internal access drops every public modifier")
    func internalAccess() throws {
        let files = try emit(toggle, accessLevel: .internal)
        #expect(!files.stateMachine.contains("public "))
        #expect(!files.client.contains("public "))
        #expect(files.stateMachine.contains("struct ToggleMachine<Phase>: ~Copyable, Sendable"))
    }
}
