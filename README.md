# 🤓 Urkel
**"Did I do that?" — Never ask that about your state transitions again.**

[![CI](https://github.com/mackoj/urkel/actions/workflows/ci.yml/badge.svg)](https://github.com/mackoj/urkel/actions/workflows/ci.yml)

**[Website](https://mackoj.github.io/urkel/)** ·
**[Language grammar](userstories/grammar.ebnf)** ·
**[Examples](Examples/Showcase)** ·
**[Performance](docs/performance.md)** ·
**[Changelog](CHANGELOG.md)**

Urkel is a small language and compiler for state machines in Swift. You describe a machine in a `.urkel` file; at build
time Urkel turns it into plain Swift where every state is a type and every transition is a `consuming` method that
exists only on the states that allow it. An event that isn't valid in the current state does not compile.

## What it costs your project

**Nothing at run time.** The generated code is ordinary Swift. Your app or library links no Urkel module, and no other
package either.

**At build time**, pick one:

| | Package | What a build needs |
|---|---|---|
| Prebuilt | [`urkel-plugin`](https://github.com/mackoj/urkel-plugin) | One downloaded binary, no other package |
| From source | `urkel` (this repository) | Compiles the generator and [swift-syntax](https://github.com/swiftlang/swift-syntax) once |
| None | Generate once, commit the Swift | No dependency at all |

## Quick start

```swift
dependencies: [
    .package(url: "https://github.com/mackoj/urkel-plugin.git", from: "0.6.0"),
],
targets: [
    .target(
        name: "MyApp",
        plugins: [.plugin(name: "UrkelPlugin", package: "urkel-plugin")]
    ),
]
```

To build the generator from source instead, use `https://github.com/mackoj/urkel.git` and `package: "urkel"`.

Requirements: Swift 6.2 tools (Xcode 26 or later). The generator runs on macOS 13 or later and on Linux.

### 1. Write the machine

Add `Checkout.urkel` anywhere in the target:

```text
## A checkout flow.
machine Checkout: CheckoutContext

@states
  init  Cart
  state Paying
  final Receipt

@transitions
  # [Current] -> [Event(Payload)]  -> [Next]
  Cart        -> pay(amount: Int)  -> Paying
  Paying      -> succeed           -> Receipt
  Paying      -> fail              -> Cart
```

`CheckoutContext` is your own type. It travels through every transition.

### 2. Build

The plugin writes two files into the build directory: `CheckoutMachine.swift` and `CheckoutClient.swift`. In short:

```swift
public enum CheckoutPhase {
    public enum Cart {}
    public enum Paying {}
    public enum Receipt {}
}

public struct CheckoutMachine<Phase>: ~Copyable, Sendable { … }

extension CheckoutMachine where Phase == CheckoutPhase.Cart {
    public consuming func pay(amount: Int) async throws -> CheckoutMachine<CheckoutPhase.Paying>
}

extension CheckoutMachine where Phase == CheckoutPhase.Paying {
    public consuming func succeed() async throws -> CheckoutMachine<CheckoutPhase.Receipt>
    public consuming func fail() async throws -> CheckoutMachine<CheckoutPhase.Cart>
}
```

### 3. Provide the effects

```swift
var effects = CheckoutEffects()   // does nothing: set the closures you need
effects.pay = { context, amount in
    var context = context
    context.charged = amount       // call your payment service here
    return context
}
let client = CheckoutClient(context: { CheckoutContext() }, effects: effects)
```

and the compiler holds the rest of your code to the machine:

```swift
func checkout(_ cart: consuming CheckoutMachine<CheckoutPhase.Cart>) async throws -> Int {
    let paying = try await cart.pay(amount: 4_200)   // Cart → Paying
    let receipt = try await paying.succeed()         // Paying → Receipt
    return receipt.withContext { $0.charged }        // read without consuming
}

let charged = try await checkout(client.start())
```

```swift
try await cart.succeed()
// error: referencing instance method 'succeed()' on 'CheckoutMachine'
//   requires the types 'CheckoutPhase.Cart' and 'CheckoutPhase.Paying' be equivalent

let again = try await cart.pay(amount: 4_200)
// error: 'cart' consumed more than once
```

When the phase is known only at run time, in a view model or a server for example, hold the combined `CheckoutState`:

```swift
var state = CheckoutState(client.start())
try await state.pay(amount: 4_200)   // now in Paying
try await state.pay(amount: 4_200)   // throws CheckoutRefusal: Checkout doesn't handle 'pay' in 'paying'
```

An event changes it in place. If the phase doesn't handle the event, or if your effect throws, the machine stays where it
was and you can try again.

## The language

| In `.urkel` | In Swift |
|---|---|
| `machine Checkout: CheckoutContext` | Every transition effect receives the context and returns the next one |
| `machine Toggle` | No context: effects take the event's parameters and capture the rest |
| `machine Subscription @pure` | No effects at all: see [Machines without effects](#machines-without-effects) |
| `machine Checkout: CheckoutContext @snapshot` | The state as a value, to save and restart from: see [Save a machine](#save-a-machine) |
| `machine Checkout: CheckoutContext @snapshot @observable` | A class that owns the machine: see [Show a machine in SwiftUI](#show-a-machine-in-swiftui) |
| `init(url: URL) Idle` | Parameters of the client's `start` |
| `state(reason: String) Broken` | A `borrowing` property that exists in that phase only |
| `Paused -> resume [allowed] -> Playing` | Returns the combined `PlayerState` enum to switch on; a false guard keeps the phase. `allowed` receives the values of the event |
| `[else]` | The branch taken when no other guard matched |
| `/ track`, `@entry X / a`, `@exit X / b` | Actions, run once the transition has succeeded. `track` receives the values of the event |
| `Active -*> seek(to: Double) / seek` | A `borrowing` method: runs the action, stays in the phase |
| `Active -*> progress(pct: Float)` | Without an action, an output event: `for await pct in try player.progress()`. See [Listen to a machine](#listen-to-a-machine) |
| `state(user: String) SignedIn { … }` | Every nested state has `user`, and can have data of its own |
| `Red -> after(30s) -> Green` | `startTimer(onFire:)` and `toGreen()`; leaving `Red` or dropping the machine cancels the timer |
| `Dimmed -> after(5s) [isPlaying] -> Reading` | `timerFired()` instead of `toReading()`: the guards choose, and it returns the combined state |
| `SignedIn -> after(5min) -> Expired` | On a state with nested ones, `startSignedInTimer(onFire:)`: it runs on while the machine moves inside `SignedIn` |
| `Jumping -> always [landed] -> Running` | `autoTransition()`, called when you enter the phase |
| `state Active { … }` | Nested phases: `PlayerPhase.Active.Playing` |
| `Closed -> search -> Open.Searching` | Enters a nested state directly; `Open.Searching` can be a source too, and wins over `Open` for the same event |
| `state Open @history { … }`, `Closed -> resume -> Open.History` | Comes back to the nested state that was left last, or to the initial one. Returns the combined `ReaderState`, since only the machine knows which |
| `* -> stop -> Stopped` | `stop()` on every phase that isn't final |
| `@import Sub`, `=> Sub.init`, `@on Sub::State` | A sub-machine carried by its parent, and reactions to it |

A transition runs its effect, then the `@exit` hooks, the actions and the `@entry` hooks. If the effect throws, none of the
rest runs. A typed machine was consumed, so it is gone; a combined state stays in its phase.

The full syntax is in [`grammar.ebnf`](userstories/grammar.ebnf) and
[`Language-Spec.md`](Sources/Urkel/Urkel.docc/Language-Spec.md). [`Examples/Showcase`](Examples/Showcase) has 27
machines that CI generates, compiles and runs.

### Listen to a machine

`Active -*> progress(pct: Float)` says that the machine sends values while it is in `Active`. Your app says where they come from, and
whoever wants them listens:

```swift
var effects = MediaPlayerEffects()
effects.progress = { player.progressStream() }   // an AsyncStream<Float>

for await pct in try state.progress() { show(pct) }
```

The loop ends when the machine leaves `Active` or is released, and goes on while it moves between the nested states. Each
listener asks for a stream of its own. In another phase, `progress()` throws `MediaPlayerRefusal`. Without a source, the loop ends at once.
Several values arrive as a tuple, and the source receives the context when the machine has one.

`* -*> progress(pct: Float)` sends from the whole machine: the loop goes on from state to state and ends at a final one. A state that
sends `progress` itself, with `Active -*> progress(pct: Float)`, keeps its own.

### Machines without effects

Add `@pure` to a machine that only moves between states:

```text
machine Subscription @pure

@states
  init  Starting
  state Waiting(since: ContinuousClock.Instant, due: ContinuousClock.Instant?)
  state Reporting
  final Ended

@transitions
  Starting  -> reported(since: ContinuousClock.Instant, due: ContinuousClock.Instant?) -> Waiting
  Waiting   -> plan(due: ContinuousClock.Instant?) -> Waiting
  Waiting   -> report -> Reporting
  Reporting -> reported(since: ContinuousClock.Instant, due: ContinuousClock.Instant?) -> Waiting
  *         -> cancel -> Ended
```

Nothing is `async`, there is no client, and `SubscriptionState` is a value that you can store, copy and compare:

```swift
var subscriptions: [UInt32: SubscriptionState] = [7: SubscriptionState()]

try subscriptions[7]?.reported(since: .now, due: nil)
if case .waiting(let waiting) = subscriptions[7] { print(waiting.since) }

try subscriptions[7]?.report()
try subscriptions[7]?.report()   // throws SubscriptionRefusal: Subscription doesn't handle 'report' in 'reporting'
```

`SubscriptionMachine()` is the typed machine, still move-only: a wrong move doesn't compile. The data lives in the states,
and its types must be `Equatable`. A state keeps what the event doesn't give: after `plan(due:)`, `since` is the same.

Anything that needs an effect is an error: a context, actions, hooks, guards, timers, `always`, `-*>` and sub-machines. So
is an event value that the next state doesn't keep.

### Save a machine

Add `@snapshot` to get the machine's state and context as a value, and a way to restart from it:

```text
machine Checkout: CheckoutContext @snapshot
```

```swift
let data = try JSONEncoder().encode(state.snapshot)   // a CheckoutSnapshot

let saved = try JSONDecoder().decode(CheckoutSnapshot.self, from: data)
var state = client.restore(saved)                     // a CheckoutState, in the same phase
```

- The context and the data of the states must be `Codable` and `Equatable`.
- Restoring runs no effect, hook or action, and starts no timer. Start again what the phase needs, such as
  `state.startTimer { … }`.
- A snapshot restarts the machine in any state, without going through its events. That is why a machine has to ask for it.
- States are saved by name: if you rename one, older snapshots no longer decode.
- A machine with sub-machines can't have `@snapshot`: the snapshot would lose them.

On a `@pure` machine, `@snapshot` makes `SubscriptionState` itself `Codable`.

### Show a machine in SwiftUI

Add `@observable` too, and Urkel writes `CheckoutModel`, a class that owns the machine:

```text
machine Checkout: CheckoutContext @snapshot @observable
```

```swift
struct CheckoutView: View {
    @State var model: CheckoutModel   // CheckoutModel(CheckoutState(client.start()))
    @State private var message = ""

    var body: some View {
        switch model.snapshot.state {
        case .cart:
            Button("Pay") { Task { await pay() } }.disabled(model.isBusy)
            Text(message)
        case .paying: ProgressView()
        case .receipt: Text("Paid \(model.snapshot.context.charged)")
        }
    }

    private func pay() async {
        do { try await model.pay(amount: 4_200) } catch { message = "Not paid. Try again." }
    }
}
```

The model runs one event at a time: a second tap throws `CheckoutModel.Busy` and doesn't pay twice. After an error, the
machine is in the same state and you can try again. Timers stay yours to start, with `model.startTimer { … }`.

`CheckoutModel` needs macOS 14, iOS 17, tvOS 17 or watchOS 10, and imports `Observation`, which comes with Swift. A
`@pure` machine doesn't need a model: keep its state in `@State`.

### What works and what is planned

Everything in [the table above](#the-language) works. The rest of the language is an error that says what to write instead, except
`@invariants`:

| Construct | Read | Swift | Planned for |
|---|---|---|---|
| States, events, guards, actions, hooks, `always`, `*` | yes | yes | |
| `@pure`, `@snapshot`, `@observable` | yes | yes | |
| One level of nested states, with data, timers and `@history` | yes | yes | |
| Output events, `-*>` without an action | yes | yes | |
| Timers, and several with the same duration and guards | yes | yes | |
| Timers with different durations in one state | yes | error | after 1.0 |
| States nested more than one level deep | error | error | after 1.0 |
| `@import Sub`, `=> Sub.init`, `@on Sub::State` | yes | yes | |
| Arguments in `=> Sub.init(…)` | yes | error | 0.8.0 |
| A nested state of a sub-machine, `@on Sub::State.Child` | error | error | 0.8.0 |
| `@parallel` regions, and `@on` a region | yes | error | 0.9.0 |
| `@invariants` | yes | not checked | 1.0.0 |
| `@history` in a `@pure` machine, guards on `-*>` | yes | error | no version yet |

The machines waiting on them are in [`Examples/Showcase/Planned`](Examples/Showcase/Planned).

## When to use it

Reach for Urkel when a flow has more than three or four states and will grow, when its transitions are async, or when
you want the rules checked by the compiler rather than in review. Keep an enum when the machine is trivial, when you
need to store many machines with effects in a collection, or when your team isn't comfortable with `~Copyable` and
`consuming` yet.

Machines are move-only. That is what rules out using a state twice, and it has a price: a machine can't go in an
`Array`, be captured by an escaping closure and consumed there, or be a stored property of a copyable type. The combined
state of a [`@pure` machine](#machines-without-effects) can do all three.

## Configuration

Optional. Put `urkel-config.json` (or `.urkel-config.json`) next to your `.urkel` files or in any parent directory:

```json
{
  "accessLevel": "internal",
  "dependencyClient": true,
  "imports": { "swift": ["MyModels"] }
}
```

| Key | Meaning |
|---|---|
| `accessLevel` | `public` (default) or `internal`, to keep machines out of a library's API |
| `dependencyClient` | `true` also writes a [swift-dependencies](https://github.com/pointfreeco/swift-dependencies) conformance, so `@Dependency(\.checkout)` works. Your target must then depend on `Dependencies`. Off by default |
| `imports` | Extra imports per language, such as `imports.swift` and `imports.kotlin` |
| `outputFolder` | Folder for the generated files, relative to the plugin's work directory |
| `template` | A Mustache template to use instead of the Swift emitter |
| `language` | A bundled template: `kotlin` |
| `outputExtension` | Extension of the generated file, with a template |
| `sourceExtensions` | File extensions to process. Default: `["urkel"]` |

With `dependencyClient`, tests get a client without effects and you provide the live one:

```swift
extension CheckoutClient {
    static func makeLive() -> Self { Self(context: …, effects: …) }
}
```

## Without a plugin

Generate the files, commit them, and depend on nothing:

```bash
swift run UrkelCLI generate ./Sources/MyApp --output ./Sources/MyApp/Machines
swift run UrkelCLI watch ./Sources/MyApp --output ./Sources/MyApp/Machines
swift run UrkelCLI validate Sources/MyApp/Checkout.urkel
```

From a package that depends on `urkel`, the command plugin does the same:

```bash
swift package plugin --allow-writing-to-package-directory urkel-generate
```

## As a library

`UrkelParser`, `UrkelValidation`, `UrkelEmitterSwift` and `UrkelEmitterMustache` are separate products. They read no
files and are `Sendable`:

```swift
import UrkelParser
import UrkelValidation
import UrkelEmitterSwift

let file = try UrkelParser.parse(source)              // throws(UrkelParseError)
let diagnostics = UrkelValidator.validate(file)       // [Diagnostic]
let swift = try SwiftSyntaxEmitter().emit(file: file) // throws(SwiftSyntaxEmitterError)
```

## Related repositories

- [`urkel-plugin`](https://github.com/mackoj/urkel-plugin): the build plugin with a prebuilt generator.
- [`urkel-tools`](https://github.com/mackoj/urkel-tools): the language server, the HTML and Mermaid visualizer, path
  listing and test stubs.
- [`urkel-vscode-lang`](https://github.com/mackoj/urkel-vscode-lang): the VS Code extension.
- [`urkel-archive`](https://github.com/mackoj/urkel-archive): this repository before 0.4.0, with its issues, pull
  requests and releases.

## Contributing

- [`CODING_STANDARDS.md`](CODING_STANDARDS.md): the conventions. `swift test --package-path Architecture` enforces the
  mechanical ones, listed in [`docs/architecture-rules.md`](docs/architecture-rules.md).
- [`Package-Architecture.md`](Sources/Urkel/Urkel.docc/Package-Architecture.md): the modules and the pipeline.
- [`docs/performance.md`](docs/performance.md): the benchmarks, how to profile, and what has paid off.
- [`docs/fuzzing.md`](docs/fuzzing.md): the fuzzer, which tries random machines and damaged files.
- [`userstories/`](userstories/README.md): decisions and the roadmap.

## Credits

States as types come from Alex Ozun's writing on
[making illegal states unrepresentable](https://swiftology.io/articles/making-illegal-states-unrepresentable/) and the
[typestate pattern in Swift](https://swiftology.io/articles/typestate/). The approach to isolation and dependency
injection owes a great deal to [Point-Free](https://www.pointfree.co/) and to Matt Massicotte's
[Intro to Isolation](https://www.massicotte.org/intro-to-isolation/).
