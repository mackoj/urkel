#if URKEL_SERIALIZATION
internal import Serialization

/// Every key an AST node writes. One enum for all nodes: a node reads the keys it has and skips the others.
enum Field: String, CaseField {
    case action, actions, arrow, bindings, children, components, contextType, destination, docComments,
        duration, entryExitHooks, event, expression, fork, from, `guard`, history, hook, imports,
        innerTransitions, invariants, kind, label, machine, machineName, name, ownState, parallel,
        parallels, param, params, region, regions, source, state, states, target, text, transitions,
        typeExpr, unit, value
    /// The value of an enum case without a label, as Codable names it.
    case _0
    case unknown

    static func field(for key: UTF8Span) throws(DeserializationError) -> Field {
        Field(rawValue: String(copying: key)) ?? .unknown
    }

    func required<Value>(_ value: Value?) throws(DeserializationError) -> Value {
        guard let value else { throw .dataCorrupted(message: "Missing required field '\(rawValue)'") }
        return value
    }
}

/// A key written as its raw value. Reading any other key is an error.
protocol CaseField: RawRepresentable<String>, SerializationField, DeserializationField {}

extension CaseField {
    static func field(for key: UTF8Span) throws(DeserializationError) -> Self {
        guard let field = Self(rawValue: String(copying: key)) else { throw .unknownKey(key) }
        return field
    }

    func withUTF8Span<T: ~Copyable, E>(_ closure: (UTF8Span) throws(E) -> T) throws(E) -> T {
        try closure(rawValue.utf8Span)
    }
}

extension CommonStructDeserializer where Self: ~Copyable & ~Escapable {
    /// Reads the one unlabelled value of an enum case.
    consuming func single<Value: CommonDeserializable>() throws(DeserializationError) -> Value {
        var value: Value?
        while let field = try nextField(Field.self) {
            if field == ._0 {
                value = try nextValue().deserialize(Value.self)
            } else {
                try nextValue().skip()
            }
        }
        try finish()
        return try Field._0.required(value)
    }

    /// Reads the empty object of an enum case without values.
    consuming func finishEmpty() throws(DeserializationError) {
        while try nextField(Field.self) != nil { try nextValue().skip() }
        try finish()
    }
}
#endif
