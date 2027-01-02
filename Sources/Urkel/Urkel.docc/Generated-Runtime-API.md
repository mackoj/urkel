# Generated Runtime API

What Urkel writes for a machine. The examples use `Checkout.urkel`, declared as `machine Checkout: CheckoutContext`.

## Two files

- `CheckoutMachine.swift`: the phases, the machine and the combined state.
- `CheckoutClient.swift`: the effects you provide, and the client that starts machines with them.

They import Foundation when the machine names one of its types, Observation when it is `@observable`, and whatever `imports.swift` lists in
`urkel-config.json`. For a Foundation type that Urkel doesn't recognise, write `@import Foundation` in the machine. No
Urkel module is linked.

## The machine

- `CheckoutPhase`: a namespace of empty enums, one per state. A compound state nests its children:
  `PlayerPhase.Active.Playing`.
- `CheckoutMachine<Phase>`: the move-only, `Sendable` machine. Each transition is a `consuming` method in an extension
  constrained to the phases that allow it. `withContext(_:)` reads the context without consuming the machine. A name that
  ends in `Machine` is kept as it is: `machine VendingMachine` generates `VendingMachine<Phase>`.

## The combined state

`CheckoutState` is an enum over every phase, for when the phase isn't known statically. Guarded transitions return it. It
has every event, and each changes it in place:

```swift
var checkout = CheckoutState(client.start())
try await checkout.pay(amount: 4_200)
```

- An event that the phase doesn't handle throws `CheckoutRefusal`, with the `event` and the `state`. Write `try?` where
  that doesn't matter.
- If an effect throws, the machine stays in its phase and the same event can be sent again.
- A false guard is not an error: the machine stays where it is.

While an event runs, Swift gives it exclusive access to the variable. In an actor or a class, take the machine out of its
property first, and put it back after:

```swift
guard var current = state.take() else { throw Busy() }   // var state: CheckoutState?
do { try await current.pay(amount: 4_200) } catch { state = consume current; throw error }
state = consume current
```

A second event that arrives in the meantime finds `nil`, so nobody is charged twice.

## The effects

`CheckoutEffects` has one closure per transition, action and guard. `CheckoutEffects()` does nothing, and every guard is
false: set the ones you need.

| In `.urkel` | In `CheckoutEffects` |
|---|---|
| `pay(amount: Int)` | `pay` |
| `fail` and `fail(reason: String)` | `fail` and `failReason` |
| `resume [allowed] -> Playing` | `resumeToPlaying`, and the guard `allowed` |
| `after(1s) -> Idle` | `timerToIdle` |
| `always [landed] -> Running` | `alwaysToRunning`, and the guard `landed` |
| `/ track` | `track` |
| `-*> progress(pct: Float)`, without an action | `progress`, which returns an `AsyncStream<Float>` |

An action receives the values that every event triggering it carries. In `-*> seek(to: Double) / seek`, `seek` receives the
`Double`. An action that a hook, a timer or `always` also runs receives none.

A guard follows the same rule. In `Locked -> enterPin(pin: String) [pinCorrect] -> Unlocked`, `pinCorrect` receives the
`String`.

## Output events

`Active -*> progress(pct: Float)` generates `progress()`, on the phases of `Active` and on the combined state, where it throws the
refusal in the others. Each call asks `effects.progress` for a new stream, which ends when the machine leaves `Active`, is released,
or when its source ends. A transition that throws, or one between two nested states of `Active`, doesn't end it. The stream
is told to end before the `@exit` hooks run, and the listener still receives the values that were already sent.

`* -*> progress(pct: Float)` generates `progress()` on every phase that isn't final. Its streams belong to the machine: they go on
from state to state, and end when it reaches a final state or is released. In a state that has its own `-*> progress(pct: Float)`,
`progress()` is that state's, and ends with it. A snapshot doesn't keep the streams: ask for new ones after restoring.

The method takes no parameter, so an output event can't share its name with another event or with the data of a state.

## The client

`CheckoutClient(context:effects:)` keeps the effects, and how to make a context when the machine has one. `start` takes
the parameters of the `init` state and returns a new machine. In a test, build a client with only the effects you look at.

## Order of effects

A transition runs its own effect first. Once that has succeeded come the `@exit` hooks of the phase it leaves, its actions,
then the `@entry` hooks of the phase it enters. If the effect throws, none of them runs. Moving between two children of a
compound state doesn't run the compound state's hooks.

## History

With `state Open @history { … }`, the machine remembers the nested state it was in when it left `Open`.
`Closed -> resume -> Open.History` comes back to it, or to the initial one on the first visit. Which one is known only at
run time, so `resume()` returns the combined `ReaderState`. `-> Open` still enters the initial one.

The `@entry` hooks of the state it comes back to run. With `@snapshot`, the snapshot has an `openHistory`.

## Timers

`Red -> after(30s) -> Green` generates two methods on `Red`:

- `startTimer(onFire:)` starts the countdown and returns the machine. Call it when you enter the phase.
- `toGreen()` performs the move.

A move-only machine has one owner, so the timer can't hold it: `onFire` tells the owner that the time is up, and the
owner calls `toGreen()`. Leaving `Red` any other way cancels the timer.

With guards, as in `Waiting -> after(5s) [shouldRetry] -> Connecting`, the move is `timerFired()`. It asks the guards and
returns the combined state.

A state with nested ones has a timer of its own: `SignedIn -> after(5min) -> Expired` generates
`startSignedInTimer(onFire:)`, and `signedInTimerFired()` with guards. It runs on while the machine moves inside `SignedIn`,
next to the timer of the nested state, and stops when the machine leaves `SignedIn`.

## Data

`state(user: String) SignedIn { … }` gives `user` to each nested state, next to the data of its own. Moving between them
keeps it.

## Pure machines

`machine Subscription @pure` has no effects, so it has no client and nothing in it is `async`:

- `SubscriptionPhase` has one struct per state, with its data. Only the machine creates them, so a phase is always the
  result of its events.
- `SubscriptionMachine<Phase>` is move-only, and its transitions return the next machine at once. `SubscriptionMachine()`
  starts one.
- `SubscriptionState` is a copyable, `Equatable` enum. Each event changes it in place, or throws `SubscriptionRefusal`.
  `SubscriptionState()` starts one, and `SubscriptionState(machine)` holds a typed machine.

The data of its states must be `Equatable`. `SubscriptionClient.swift` is still written, with a comment only, because the
build plugin declares its files before it reads the machine.

## Snapshots

`machine Checkout: CheckoutContext @snapshot` also generates:

- `CheckoutSnapshot`: a `Codable`, `Equatable` struct with the `state`, an enum that carries each state's data, and the
  `context`. A nested state has its own name only: `.playing`, not `.active(.playing)`.
- `CheckoutState.snapshot`, which takes one.
- `CheckoutClient.restore(_:)`, which returns a `CheckoutState` in the same phase. It runs no effect, hook or action, and
  starts no timer.

The context and the data of the states must be `Codable` and `Equatable`. Restoring skips the events that lead to a
state, so without the modifier there is no way to do it. A machine with sub-machines can't be `@snapshot`.

On a `@pure` machine, the modifier makes `SubscriptionState`, and the phases in it, `Codable`. There is no other type.

## The model

`machine Checkout: CheckoutContext @snapshot @observable` also generates `CheckoutModel`, a `@MainActor`, `@Observable`
class for SwiftUI. It owns the machine and has every event of `CheckoutState`:

- `snapshot` is where the machine is. While an event runs, it is where the machine was before.
- `isBusy` tells whether an event is running. Another one sent in the meantime throws `CheckoutModel.Busy` and does
  nothing. That includes in-place events and timed moves.
- After an error, the machine is where it was.

Create it with `CheckoutModel(CheckoutState(client.start()))` or `CheckoutModel(client.restore(saved))`. It needs macOS 14,
iOS 17, tvOS 17 or watchOS 10.

To run a timer, hold the model weakly:

```swift
try await model.startTimer { [weak model] in try? await model?.toIdle() }
```

## swift-dependencies

With `"dependencyClient": true`, Urkel also writes `CheckoutClient+Dependency.swift`: a `DependencyKey` conformance and
a `DependencyValues.checkout` accessor. You provide `CheckoutClient.makeLive()`.

## Keep generated files read-only

Put your implementation in another file, such as `CheckoutClient+Live.swift`. Regeneration then never touches it.
