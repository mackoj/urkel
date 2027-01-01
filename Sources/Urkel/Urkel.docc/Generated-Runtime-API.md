# Generated Runtime API

What Urkel writes for a machine. The examples use `Checkout.urkel`, declared as `machine Checkout: CheckoutContext`.

## Two files, one import

- `CheckoutMachine.swift`: the phases, the machine and the combined state.
- `CheckoutClient.swift`: the closures you provide, and the client that builds machines from them.

They import Foundation and whatever `imports.swift` lists in `urkel-config.json`. No Urkel module is linked.

## The machine

- `CheckoutPhase`: a namespace of empty enums, one per state. A compound state nests its children:
  `PlayerPhase.Active.Playing`.
- `CheckoutMachine<Phase>`: the move-only, `Sendable` machine. Each transition is a `consuming` method in an extension
  constrained to the phases that allow it. `withContext(_:)` reads the context without consuming the machine.
- `CheckoutState`: an enum over every phase, for when the phase isn't known statically. It has every event; a phase
  that doesn't handle one is returned unchanged. Guarded transitions return it.

## The client

- `CheckoutClientRuntime`: one closure per transition, action and guard, plus `initialContext`.
- `CheckoutClient.fromRuntime(_:)`: a client that builds machines with those closures. `makeObserver` takes the
  parameters of the `init` state.
- `CheckoutClient.noop`, or `noop(context:)` when the machine has a context: transitions only change the phase, and
  every guard is false.

## Order of effects

A transition runs the `@exit` hooks of the phase it leaves, its own closure, its actions, then the `@entry` hooks of the
phase it enters. Moving between two children of a compound state doesn't run the compound state's hooks.

## Timers

`Red -> after(30s) -> Green` generates two methods on `Red`:

- `startTimer(onFire:)` starts the countdown and returns the machine. Call it when you enter the phase.
- `toGreen()` performs the move.

A move-only machine has one owner, so the timer can't hold it: `onFire` tells the owner that the time is up, and the
owner calls `toGreen()`. Leaving `Red` any other way cancels the timer.

## swift-dependencies

With `"dependencyClient": true`, Urkel also writes `CheckoutClient+Dependency.swift`: a `DependencyKey` conformance and
a `DependencyValues.checkout` accessor. You provide `CheckoutClient.makeLive()`.

## Keep generated files read-only

Put your implementation in another file, such as `CheckoutClient+Live.swift`. Regeneration then never touches it.
