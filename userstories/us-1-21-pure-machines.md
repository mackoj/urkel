# US-1.21: Pure Machines (`@pure`)

## Objective

Let a machine that only moves between states say so, and get a value instead of a move-only object with effects.

## Background

Some machines have nothing to do besides changing state: a server's subscriptions, a wizard's page, a parser's mode.
Effects, `async` and a client are noise there, and a move-only combined state can't go in a dictionary. Without effects,
copying one is harmless: nothing can run twice.

## DSL Syntax

```
machine Subscription @pure

@states
  init  Starting
  state Waiting(due: Int)
  final Ended

@transitions
  Starting -> reported(due: Int) -> Waiting
  *        -> cancel             -> Ended
```

## Acceptance Criteria

* **Given** `machine Name @pure`, **when** emitted to Swift, **then** its transitions are synchronous, no client or effects
  are generated, and `NameState` is copyable and `Equatable`. `NameMachine<Phase>` stays `~Copyable`.

* **Given** an event that the current phase doesn't handle, **when** it is sent to `NameState`, **then** it throws
  `NameRefusal` and the state doesn't change.

* **Given** a phase, **when** code outside the generated file tries to create it, **then** it doesn't compile: only the
  machine's own transitions lead to a phase.

* **Given** a state with data that the event doesn't carry, **when** the previous state has the same data, **then** it is
  kept; otherwise the method takes it as an extra parameter.

* **Given** a context, an action, a hook, a guard, a timer, `always`, `-*>`, a fork or `@on`, **when** validated, **then**
  an `.error` with code `.impureMachine` names it.

* **Given** an event value that the destination doesn't keep, **when** validated, **then** an `.error` with code
  `.impureMachine` says what to add to the destination.

* **Given** another modifier, such as `@fast`, **when** parsed, **then** it is an error on that line.

## Grammar

```ebnf
MachineDecl ::= { Whitespace } "machine" Whitespace Identifier
                [ { Whitespace } ":" { Whitespace } Identifier ]
                { { Whitespace } "@" Modifier }
                { Whitespace } Newline
```
