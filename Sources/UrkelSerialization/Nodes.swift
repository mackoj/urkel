#if URKEL_SERIALIZATION
public import Serialization
public import UrkelAST

extension DocComment: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 1) { fields throws(SerializationError) in
            try fields.serialize(field: Field.text, value: text)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var text: String?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .text:
                text = try fields.nextValue().deserialize(String.self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(text: Field.text.required(text))
    }
}

extension Parameter: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 2) { fields throws(SerializationError) in
            try fields.serialize(field: Field.label, value: label)
            try fields.serialize(field: Field.typeExpr, value: typeExpr)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var label: String?
        var typeExpr: String?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .label:
                label = try fields.nextValue().deserialize(String.self)
            case .typeExpr:
                typeExpr = try fields.nextValue().deserialize(String.self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(label: Field.label.required(label), typeExpr: Field.typeExpr.required(typeExpr))
    }
}

extension ImportDecl: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 3) { fields throws(SerializationError) in
            try fields.serialize(field: Field.name, value: name)
            try fields.serialize(field: Field.from, value: from)
            try fields.serialize(field: Field.docComments, value: docComments)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var name: String?
        var from: String?
        var docComments: [DocComment]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .name:
                name = try fields.nextValue().deserialize(String.self)
            case .from:
                from = try fields.nextValue().deserialize(String?.self)
            case .docComments:
                docComments = try fields.nextValue().deserialize([DocComment].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(
            name: Field.name.required(name),
            from: from,
            docComments: Field.docComments.required(docComments))
    }
}

extension InvariantDecl: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 2) { fields throws(SerializationError) in
            try fields.serialize(field: Field.expression, value: expression)
            try fields.serialize(field: Field.docComments, value: docComments)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var expression: String?
        var docComments: [DocComment]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .expression:
                expression = try fields.nextValue().deserialize(String.self)
            case .docComments:
                docComments = try fields.nextValue().deserialize([DocComment].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(
            expression: Field.expression.required(expression),
            docComments: Field.docComments.required(docComments))
    }
}

extension EntryExitDecl: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 3) { fields throws(SerializationError) in
            try fields.serialize(field: Field.hook, value: hook)
            try fields.serialize(field: Field.state, value: state)
            try fields.serialize(field: Field.actions, value: actions)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var hook: HookKind?
        var state: StateRef?
        var actions: [String]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .hook:
                hook = try fields.nextValue().deserialize(HookKind.self)
            case .state:
                state = try fields.nextValue().deserialize(StateRef.self)
            case .actions:
                actions = try fields.nextValue().deserialize([String].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(
            hook: Field.hook.required(hook),
            state: Field.state.required(state),
            actions: Field.actions.required(actions))
    }
}

extension SimpleStateDecl: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 5) { fields throws(SerializationError) in
            try fields.serialize(field: Field.kind, value: kind)
            try fields.serialize(field: Field.params, value: params)
            try fields.serialize(field: Field.name, value: name)
            try fields.serialize(field: Field.history, value: history)
            try fields.serialize(field: Field.docComments, value: docComments)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var kind: StateKind?
        var params: [Parameter]?
        var name: String?
        var history: HistoryModifier?
        var docComments: [DocComment]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .kind:
                kind = try fields.nextValue().deserialize(StateKind.self)
            case .params:
                params = try fields.nextValue().deserialize([Parameter].self)
            case .name:
                name = try fields.nextValue().deserialize(String.self)
            case .history:
                history = try fields.nextValue().deserialize(HistoryModifier?.self)
            case .docComments:
                docComments = try fields.nextValue().deserialize([DocComment].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(
            kind: Field.kind.required(kind),
            params: Field.params.required(params),
            name: Field.name.required(name),
            history: history,
            docComments: Field.docComments.required(docComments))
    }
}

extension CompoundStateDecl: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 5) { fields throws(SerializationError) in
            try fields.serialize(field: Field.name, value: name)
            try fields.serialize(field: Field.history, value: history)
            try fields.serialize(field: Field.children, value: children)
            try fields.serialize(field: Field.innerTransitions, value: innerTransitions)
            try fields.serialize(field: Field.docComments, value: docComments)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var name: String?
        var history: HistoryModifier?
        var children: [SimpleStateDecl]?
        var innerTransitions: [TransitionStmt]?
        var docComments: [DocComment]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .name:
                name = try fields.nextValue().deserialize(String.self)
            case .history:
                history = try fields.nextValue().deserialize(HistoryModifier?.self)
            case .children:
                children = try fields.nextValue().deserialize([SimpleStateDecl].self)
            case .innerTransitions:
                innerTransitions = try fields.nextValue().deserialize([TransitionStmt].self)
            case .docComments:
                docComments = try fields.nextValue().deserialize([DocComment].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(
            name: Field.name.required(name),
            history: history,
            children: Field.children.required(children),
            innerTransitions: Field.innerTransitions.required(innerTransitions),
            docComments: Field.docComments.required(docComments))
    }
}

extension RegionDecl: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 3) { fields throws(SerializationError) in
            try fields.serialize(field: Field.name, value: name)
            try fields.serialize(field: Field.states, value: states)
            try fields.serialize(field: Field.transitions, value: transitions)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var name: String?
        var states: [StateDecl]?
        var transitions: [TransitionStmt]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .name:
                name = try fields.nextValue().deserialize(String.self)
            case .states:
                states = try fields.nextValue().deserialize([StateDecl].self)
            case .transitions:
                transitions = try fields.nextValue().deserialize([TransitionStmt].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(
            name: Field.name.required(name),
            states: Field.states.required(states),
            transitions: Field.transitions.required(transitions))
    }
}

extension ParallelDecl: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 3) { fields throws(SerializationError) in
            try fields.serialize(field: Field.name, value: name)
            try fields.serialize(field: Field.regions, value: regions)
            try fields.serialize(field: Field.docComments, value: docComments)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var name: String?
        var regions: [RegionDecl]?
        var docComments: [DocComment]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .name:
                name = try fields.nextValue().deserialize(String.self)
            case .regions:
                regions = try fields.nextValue().deserialize([RegionDecl].self)
            case .docComments:
                docComments = try fields.nextValue().deserialize([DocComment].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(
            name: Field.name.required(name),
            regions: Field.regions.required(regions),
            docComments: Field.docComments.required(docComments))
    }
}

extension StateRef: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 1) { fields throws(SerializationError) in
            try fields.serialize(field: Field.components, value: components)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var components: [String]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .components:
                components = try fields.nextValue().deserialize([String].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(Field.components.required(components))
    }
}

extension UrkelAST.Duration: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 2) { fields throws(SerializationError) in
            try fields.serialize(field: Field.value, value: value)
            try fields.serialize(field: Field.unit, value: unit)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var value: Double?
        var unit: DurationUnit?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .value:
                value = try fields.nextValue().deserialize(Double.self)
            case .unit:
                unit = try fields.nextValue().deserialize(DurationUnit.self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(value: Field.value.required(value), unit: Field.unit.required(unit))
    }
}

extension EventDecl: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 2) { fields throws(SerializationError) in
            try fields.serialize(field: Field.name, value: name)
            try fields.serialize(field: Field.params, value: params)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var name: String?
        var params: [Parameter]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .name:
                name = try fields.nextValue().deserialize(String.self)
            case .params:
                params = try fields.nextValue().deserialize([Parameter].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(name: Field.name.required(name), params: Field.params.required(params))
    }
}

extension TimerDecl: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 2) { fields throws(SerializationError) in
            try fields.serialize(field: Field.duration, value: duration)
            try fields.serialize(field: Field.params, value: params)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var duration: UrkelAST.Duration?
        var params: [Parameter]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .duration:
                duration = try fields.nextValue().deserialize(UrkelAST.Duration.self)
            case .params:
                params = try fields.nextValue().deserialize([Parameter].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(duration: Field.duration.required(duration), params: Field.params.required(params))
    }
}

extension ActionClause: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 1) { fields throws(SerializationError) in
            try fields.serialize(field: Field.actions, value: actions)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var actions: [String]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .actions:
                actions = try fields.nextValue().deserialize([String].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(actions: Field.actions.required(actions))
    }
}

extension ForkBinding: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 2) { fields throws(SerializationError) in
            try fields.serialize(field: Field.param, value: param)
            try fields.serialize(field: Field.source, value: source)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var param: String?
        var source: String?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .param:
                param = try fields.nextValue().deserialize(String.self)
            case .source:
                source = try fields.nextValue().deserialize(String.self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(param: Field.param.required(param), source: Field.source.required(source))
    }
}

extension ForkClause: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 2) { fields throws(SerializationError) in
            try fields.serialize(field: Field.machine, value: machine)
            try fields.serialize(field: Field.bindings, value: bindings)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var machine: String?
        var bindings: [ForkBinding]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .machine:
                machine = try fields.nextValue().deserialize(String.self)
            case .bindings:
                bindings = try fields.nextValue().deserialize([ForkBinding].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(machine: Field.machine.required(machine), bindings: Field.bindings.required(bindings))
    }
}

extension TransitionStmt: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 8) { fields throws(SerializationError) in
            try fields.serialize(field: Field.source, value: source)
            try fields.serialize(field: Field.arrow, value: arrow)
            try fields.serialize(field: Field.event, value: event)
            try fields.serialize(field: Field.guard, value: self.guard)
            try fields.serialize(field: Field.destination, value: destination)
            try fields.serialize(field: Field.fork, value: fork)
            try fields.serialize(field: Field.action, value: action)
            try fields.serialize(field: Field.docComments, value: docComments)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var source: TransitionSource?
        var arrow: Arrow?
        var event: EventOrTimer?
        var `guard`: GuardClause?
        var destination: StateRef?
        var fork: ForkClause?
        var action: ActionClause?
        var docComments: [DocComment]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .source:
                source = try fields.nextValue().deserialize(TransitionSource.self)
            case .arrow:
                arrow = try fields.nextValue().deserialize(Arrow.self)
            case .event:
                event = try fields.nextValue().deserialize(EventOrTimer.self)
            case .`guard`:
                `guard` = try fields.nextValue().deserialize(GuardClause?.self)
            case .destination:
                destination = try fields.nextValue().deserialize(StateRef?.self)
            case .fork:
                fork = try fields.nextValue().deserialize(ForkClause?.self)
            case .action:
                action = try fields.nextValue().deserialize(ActionClause?.self)
            case .docComments:
                docComments = try fields.nextValue().deserialize([DocComment].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(
            source: Field.source.required(source),
            arrow: Field.arrow.required(arrow),
            event: Field.event.required(event),
            guard: `guard`,
            destination: destination,
            fork: fork,
            action: action,
            docComments: Field.docComments.required(docComments))
    }
}

extension ReactiveSource: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 2) { fields throws(SerializationError) in
            try fields.serialize(field: Field.target, value: target)
            try fields.serialize(field: Field.state, value: state)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var target: ReactiveTarget?
        var state: ReactiveState?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .target:
                target = try fields.nextValue().deserialize(ReactiveTarget.self)
            case .state:
                state = try fields.nextValue().deserialize(ReactiveState.self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(target: Field.target.required(target), state: Field.state.required(state))
    }
}

extension ReactiveStmt: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 6) { fields throws(SerializationError) in
            try fields.serialize(field: Field.source, value: source)
            try fields.serialize(field: Field.ownState, value: ownState)
            try fields.serialize(field: Field.arrow, value: arrow)
            try fields.serialize(field: Field.destination, value: destination)
            try fields.serialize(field: Field.action, value: action)
            try fields.serialize(field: Field.docComments, value: docComments)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var source: ReactiveSource?
        var ownState: String?
        var arrow: Arrow?
        var destination: StateRef?
        var action: ActionClause?
        var docComments: [DocComment]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .source:
                source = try fields.nextValue().deserialize(ReactiveSource.self)
            case .ownState:
                ownState = try fields.nextValue().deserialize(String?.self)
            case .arrow:
                arrow = try fields.nextValue().deserialize(Arrow.self)
            case .destination:
                destination = try fields.nextValue().deserialize(StateRef?.self)
            case .action:
                action = try fields.nextValue().deserialize(ActionClause?.self)
            case .docComments:
                docComments = try fields.nextValue().deserialize([DocComment].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(
            source: Field.source.required(source),
            ownState: ownState,
            arrow: Field.arrow.required(arrow),
            destination: destination,
            action: action,
            docComments: Field.docComments.required(docComments))
    }
}

extension UrkelFile: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializer.serializeStruct(fieldCount: 9) { fields throws(SerializationError) in
            try fields.serialize(field: Field.machineName, value: machineName)
            try fields.serialize(field: Field.contextType, value: contextType)
            try fields.serialize(field: Field.docComments, value: docComments)
            try fields.serialize(field: Field.imports, value: imports)
            try fields.serialize(field: Field.parallels, value: parallels)
            try fields.serialize(field: Field.states, value: states)
            try fields.serialize(field: Field.entryExitHooks, value: entryExitHooks)
            try fields.serialize(field: Field.transitions, value: transitions)
            try fields.serialize(field: Field.invariants, value: invariants)
        }
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        var fields = try deserializer.beginStruct()
        var machineName: String?
        var contextType: String?
        var docComments: [DocComment]?
        var imports: [ImportDecl]?
        var parallels: [ParallelDecl]?
        var states: [StateDecl]?
        var entryExitHooks: [EntryExitDecl]?
        var transitions: [TransitionDecl]?
        var invariants: [InvariantDecl]?
        while let field = try fields.nextField(Field.self) {
            switch field {
            case .machineName:
                machineName = try fields.nextValue().deserialize(String.self)
            case .contextType:
                contextType = try fields.nextValue().deserialize(String?.self)
            case .docComments:
                docComments = try fields.nextValue().deserialize([DocComment].self)
            case .imports:
                imports = try fields.nextValue().deserialize([ImportDecl].self)
            case .parallels:
                parallels = try fields.nextValue().deserialize([ParallelDecl].self)
            case .states:
                states = try fields.nextValue().deserialize([StateDecl].self)
            case .entryExitHooks:
                entryExitHooks = try fields.nextValue().deserialize([EntryExitDecl].self)
            case .transitions:
                transitions = try fields.nextValue().deserialize([TransitionDecl].self)
            case .invariants:
                invariants = try fields.nextValue().deserialize([InvariantDecl].self)
            default: try fields.nextValue().skip()
            }
        }
        try fields.finish()
        return try Self(
            machineName: Field.machineName.required(machineName),
            contextType: contextType,
            docComments: Field.docComments.required(docComments),
            imports: Field.imports.required(imports),
            parallels: Field.parallels.required(parallels),
            states: Field.states.required(states),
            entryExitHooks: Field.entryExitHooks.required(entryExitHooks),
            transitions: Field.transitions.required(transitions),
            invariants: Field.invariants.required(invariants))
    }
}

#endif
