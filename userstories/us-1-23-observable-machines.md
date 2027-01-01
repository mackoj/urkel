# US-1.23: Observable Machines (`@observable`)

## Objective

Generate the class that owns a machine for a SwiftUI view.

## Background

A view can't hold a move-only machine, and every app wrote the same class: take the machine out, run the event, put it
back, refuse a second tap in between. Getting it wrong pays twice, or loses the machine after an error.

## DSL Syntax

```
machine Checkout: CheckoutContext @snapshot @observable
```

## Acceptance Criteria

* **Given** `@snapshot @observable`, **when** emitted to Swift, **then** `NameModel` is a `@MainActor`, `@Observable` class
  with `snapshot`, `isBusy` and every event of `NameState`.

* **Given** an event that is running, **when** another one is sent, **then** it throws `NameModel.Busy`, and its effect
  doesn't run.

* **Given** an event that throws, **when** it returns, **then** the machine is in the same state and `isBusy` is false.

* **Given** no `@observable`, **when** emitted, **then** nothing imports `Observation`.

* **Given** `@observable` without `@snapshot`, **when** validated, **then** an `.error` with code `.invalidModifier` says to
  add it: the snapshot is what the view shows.

* **Given** `@pure @observable`, **when** validated, **then** it is an error: the state is already a value for `@State`.

* **Given** an event named `isBusy`, **when** validated, **then** an `.error` with code `.invalidModifier` asks to rename it.

## Not included

The model doesn't start timers: call `startTimer(onFire:)` after the event that enters the phase, or after a restore.
