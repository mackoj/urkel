# US-1.22: Snapshots (`@snapshot`)

## Objective

Let a machine say that its state can be saved and restarted from.

## Background

A machine is move-only and holds closures, so it can't be displayed, compared or written to disk. An app that restarts in
the middle of a flow had to send every event again. Restarting in any state skips the events that lead to it, which is what
Urkel otherwise rules out, so a machine has to ask for it in its `.urkel` file.

## DSL Syntax

```
machine Checkout: CheckoutContext @snapshot
```

## Acceptance Criteria

* **Given** `@snapshot`, **when** emitted to Swift, **then** `NameSnapshot` is a `Codable`, `Equatable` struct with the
  state, its data, and the context if there is one.

* **Given** a snapshot, **when** `NameClient.restore(_:)` receives it, **then** the returned `NameState` is in the same
  phase with the same data and context, and no effect, hook, action or timer has run.

* **Given** no `@snapshot`, **when** emitted, **then** nothing asks the context or the state data to be `Codable`.

* **Given** `@pure @snapshot`, **when** emitted, **then** `NameState` itself is `Codable`, and there is no `NameSnapshot`.

* **Given** a fork or an `@on` reaction to a sub-machine, **when** validated, **then** an `.error` with code
  `.invalidModifier` names it: a snapshot would lose the sub-machine.

* **Given** an event named `snapshot`, **when** validated, **then** an `.error` with code `.invalidModifier` asks to rename it.

* **Given** the same modifier twice, **when** parsed, **then** it is an error on that line.
