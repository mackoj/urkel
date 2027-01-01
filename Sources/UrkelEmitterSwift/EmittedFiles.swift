import UrkelAST

/// The Swift source files produced for a single `.urkel` machine.
///
/// Each field is a complete, ready-to-write Swift source string.
public struct EmittedFiles: Sendable {
    /// `XxxMachine.swift` — phase namespace, machine struct, transition
    /// extensions, the combined state and the error it throws for an event in the wrong phase.
    public let stateMachine: String
    /// `XxxClient.swift` — the effects the user provides, and the client that starts machines with them.
    public let client: String
    /// `XxxClient+Dependency.swift` — `DependencyKey` + `DependencyValues`. Only with
    /// ``SwiftSyntaxEmitter/dependencyClient``.
    public let dependency: String?

    public init(stateMachine: String, client: String, dependency: String? = nil) {
        self.stateMachine = stateMachine
        self.client       = client
        self.dependency   = dependency
    }
}
