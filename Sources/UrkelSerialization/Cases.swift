#if URKEL_SERIALIZATION
public import Serialization
public import UrkelAST

// Codable's shape for enums: `{"named": {"_0": "isReady"}}`, and `{"else": {}}` for a case without values.

extension HookKind: CommonSerializable, CommonDeserializable {}
extension StateKind: CommonSerializable, CommonDeserializable {}
extension DurationUnit: CommonSerializable, CommonDeserializable {}

extension HistoryModifier: CommonSerializable, CommonDeserializable {
    private enum Case: String, CaseField {
        case shallow, deep
    }

    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        switch self {
        case .shallow: try serializer.serializeEnumCase(Case.shallow)
        case .deep: try serializer.serializeEnumCase(Case.deep)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var enumCase = try deserializer.beginEnumCase(Case.self)
        let result: Self
        switch enumCase.field {
        case .shallow:
            try enumCase.associatedValues().finishEmpty()
            result = .shallow
        case .deep:
            try enumCase.associatedValues().finishEmpty()
            result = .deep
        }
        try enumCase.finish()
        return result
    }
}

extension Arrow: CommonSerializable, CommonDeserializable {
    private enum Case: String, CaseField {
        case standard, `internal`
    }

    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        switch self {
        case .standard: try serializer.serializeEnumCase(Case.standard)
        case .internal: try serializer.serializeEnumCase(Case.internal)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var enumCase = try deserializer.beginEnumCase(Case.self)
        let result: Self
        switch enumCase.field {
        case .standard:
            try enumCase.associatedValues().finishEmpty()
            result = .standard
        case .internal:
            try enumCase.associatedValues().finishEmpty()
            result = .internal
        }
        try enumCase.finish()
        return result
    }
}

extension StateDecl: CommonSerializable, CommonDeserializable {
    private enum Case: String, CaseField {
        case simple, compound
    }

    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        switch self {
        case .simple(let value):
            try serializer.serializeEnumCase(Case.simple, associatedValueCount: 1) { values throws(SerializationError) in
                try values.serialize(field: Field._0, value: value)
            }
        case .compound(let value):
            try serializer.serializeEnumCase(Case.compound, associatedValueCount: 1) { values throws(SerializationError) in
                try values.serialize(field: Field._0, value: value)
            }
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var enumCase = try deserializer.beginEnumCase(Case.self)
        let result: Self
        switch enumCase.field {
        case .simple:
            result = .simple(try enumCase.associatedValues().single())
        case .compound:
            result = .compound(try enumCase.associatedValues().single())
        }
        try enumCase.finish()
        return result
    }
}

extension EventOrTimer: CommonSerializable, CommonDeserializable {
    private enum Case: String, CaseField {
        case event, timer, always
    }

    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        switch self {
        case .event(let value):
            try serializer.serializeEnumCase(Case.event, associatedValueCount: 1) { values throws(SerializationError) in
                try values.serialize(field: Field._0, value: value)
            }
        case .timer(let value):
            try serializer.serializeEnumCase(Case.timer, associatedValueCount: 1) { values throws(SerializationError) in
                try values.serialize(field: Field._0, value: value)
            }
        case .always: try serializer.serializeEnumCase(Case.always)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var enumCase = try deserializer.beginEnumCase(Case.self)
        let result: Self
        switch enumCase.field {
        case .event:
            result = .event(try enumCase.associatedValues().single())
        case .timer:
            result = .timer(try enumCase.associatedValues().single())
        case .always:
            try enumCase.associatedValues().finishEmpty()
            result = .always
        }
        try enumCase.finish()
        return result
    }
}

extension GuardClause: CommonSerializable, CommonDeserializable {
    private enum Case: String, CaseField {
        case named, negated, `else`
    }

    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        switch self {
        case .named(let value):
            try serializer.serializeEnumCase(Case.named, associatedValueCount: 1) { values throws(SerializationError) in
                try values.serialize(field: Field._0, value: value)
            }
        case .negated(let value):
            try serializer.serializeEnumCase(Case.negated, associatedValueCount: 1) { values throws(SerializationError) in
                try values.serialize(field: Field._0, value: value)
            }
        case .else: try serializer.serializeEnumCase(Case.else)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var enumCase = try deserializer.beginEnumCase(Case.self)
        let result: Self
        switch enumCase.field {
        case .named:
            result = .named(try enumCase.associatedValues().single())
        case .negated:
            result = .negated(try enumCase.associatedValues().single())
        case .else:
            try enumCase.associatedValues().finishEmpty()
            result = .else
        }
        try enumCase.finish()
        return result
    }
}

extension TransitionSource: CommonSerializable, CommonDeserializable {
    private enum Case: String, CaseField {
        case state, wildcard
    }

    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        switch self {
        case .state(let value):
            try serializer.serializeEnumCase(Case.state, associatedValueCount: 1) { values throws(SerializationError) in
                try values.serialize(field: Field._0, value: value)
            }
        case .wildcard: try serializer.serializeEnumCase(Case.wildcard)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var enumCase = try deserializer.beginEnumCase(Case.self)
        let result: Self
        switch enumCase.field {
        case .state:
            result = .state(try enumCase.associatedValues().single())
        case .wildcard:
            try enumCase.associatedValues().finishEmpty()
            result = .wildcard
        }
        try enumCase.finish()
        return result
    }
}

extension TransitionDecl: CommonSerializable, CommonDeserializable {
    private enum Case: String, CaseField {
        case transition, reactive
    }

    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        switch self {
        case .transition(let value):
            try serializer.serializeEnumCase(Case.transition, associatedValueCount: 1) { values throws(SerializationError) in
                try values.serialize(field: Field._0, value: value)
            }
        case .reactive(let value):
            try serializer.serializeEnumCase(Case.reactive, associatedValueCount: 1) { values throws(SerializationError) in
                try values.serialize(field: Field._0, value: value)
            }
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var enumCase = try deserializer.beginEnumCase(Case.self)
        let result: Self
        switch enumCase.field {
        case .transition:
            result = .transition(try enumCase.associatedValues().single())
        case .reactive:
            result = .reactive(try enumCase.associatedValues().single())
        }
        try enumCase.finish()
        return result
    }
}

extension ReactiveTarget: CommonSerializable, CommonDeserializable {
    private enum Case: String, CaseField {
        case machine, region
    }

    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        switch self {
        case .machine(let value):
            try serializer.serializeEnumCase(Case.machine, associatedValueCount: 1) { values throws(SerializationError) in
                try values.serialize(field: Field._0, value: value)
            }
        case .region(let parallel, let region):
            try serializer.serializeEnumCase(Case.region, associatedValueCount: 2) { values throws(SerializationError) in
                try values.serialize(field: Field.parallel, value: parallel)
                try values.serialize(field: Field.region, value: region)
            }
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var enumCase = try deserializer.beginEnumCase(Case.self)
        let result: Self
        switch enumCase.field {
        case .machine:
            result = .machine(try enumCase.associatedValues().single())
        case .region:
            var values = try enumCase.associatedValues()
            var parallel: String?
            var region: String?
            while let field = try values.nextField(Field.self) {
                switch field {
                case .parallel:
                    parallel = try values.nextValue().deserialize(String.self)
                case .region:
                    region = try values.nextValue().deserialize(String.self)
                default: try values.nextValue().skip()
                }
            }
            try values.finish()
            result = try .region(parallel: Field.parallel.required(parallel), region: Field.region.required(region))
        }
        try enumCase.finish()
        return result
    }
}

extension ReactiveState: CommonSerializable, CommonDeserializable {
    private enum Case: String, CaseField {
        case named, `init`, final, any
    }

    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        switch self {
        case .named(let value):
            try serializer.serializeEnumCase(Case.named, associatedValueCount: 1) { values throws(SerializationError) in
                try values.serialize(field: Field._0, value: value)
            }
        case .`init`: try serializer.serializeEnumCase(Case.`init`)
        case .final: try serializer.serializeEnumCase(Case.final)
        case .any: try serializer.serializeEnumCase(Case.any)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var enumCase = try deserializer.beginEnumCase(Case.self)
        let result: Self
        switch enumCase.field {
        case .named:
            result = .named(try enumCase.associatedValues().single())
        case .`init`:
            try enumCase.associatedValues().finishEmpty()
            result = .`init`
        case .final:
            try enumCase.associatedValues().finishEmpty()
            result = .final
        case .any:
            try enumCase.associatedValues().finishEmpty()
            result = .any
        }
        try enumCase.finish()
        return result
    }
}

#endif
