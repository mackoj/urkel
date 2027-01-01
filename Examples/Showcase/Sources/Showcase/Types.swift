// The domain types the machines name. Urkel never generates these: bring your own.
public struct Credentials: Sendable {}
public struct AuthToken: Sendable {}
public struct AuthError: Error {}
public struct User: Sendable {}
public struct BLEDevice: Sendable {}
public struct BlendSpeed: Sendable {}
public struct WorkoutSummary: Sendable {}
public struct BodyMetrics: Sendable {}
public struct Position: Sendable {}
public struct Player: Sendable {}
public struct PlayerScore: Sendable {}
public struct FSEvent: Sendable {}
public struct MetaData: Sendable {}
public struct HTTPResponse: Sendable { public init() {} }
public struct WizardStep: Sendable {}
public struct PipelineContext: Sendable { public init() {} }
public struct SessionContext: Sendable { public init() {} }
public struct RequestContext: Sendable { public init() {} }
public struct WizardContext: Sendable { public init() {} }
public struct CheckoutContext: Codable, Equatable, Sendable {
    public var charged = 0
    public init() {}
}
