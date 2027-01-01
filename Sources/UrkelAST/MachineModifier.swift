/// What follows the machine's name and context: `machine Checkout: CheckoutContext @snapshot @observable`.
public enum MachineModifier: String, Equatable, Sendable, Codable, CaseIterable {
    /// The machine only moves between states, without context, effects or timers.
    case pure
    /// The machine's state can be read as a value, saved, and restarted from.
    case snapshot
    /// The machine comes with an `@Observable` class that owns it, for SwiftUI.
    case observable
}
