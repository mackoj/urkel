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

**Nothing at run time.** The generated code is ordinary Swift that imports Foundation. Your app or library links no
Urkel module, and no other package either.

**At build time**, pick one:

| | Package | What a build needs |
|---|---|---|
| Prebuilt | [`urkel-plugin`](https://github.com/mackoj/urkel-plugin) | One downloaded binary, no other package |
| From source | `urkel` (this repository) | Compiles the generator and [swift-syntax](https://github.com/swiftlang/swift-syntax) once |
| None | Generate once, commit the Swift | No dependency at all |

## Quick start

```swift
dependencies: [
    .package(url: "https://github.com/mackoj/urkel-plugin.git", from: "0.4.0"),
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
let client = CheckoutClient.fromRuntime(CheckoutClientRuntime(
    initialContext: { CheckoutContext() },
    payIntTransition: { context, amount in
        var context = context
        context.charged = amount  // call your payment service here
        return context
    },
    succeedTransition: { context in context },
    failTransition: { context in context }
))
```

and the compiler holds the rest of your code to the machine:

```swift
func checkout(_ cart: consuming CheckoutMachine<CheckoutPhase.Cart>) async throws -> Int {
    let paying = try await cart.pay(amount: 4_200)   // Cart → Paying
    let receipt = try await paying.succeed()         // Paying → Receipt
    return receipt.withContext { $0.charged }        // read without consuming
}

let charged = try await checkout(client.makeObserver())
```

```swift
try await cart.succeed()
// error: referencing instance method 'succeed()' on 'CheckoutMachine'
//   requires the types 'CheckoutPhase.Cart' and 'CheckoutPhase.Paying' be equivalent

let again = try await cart.pay(amount: 4_200)
// error: 'cart' consumed more than once
```

## The language

| In `.urkel` | In Swift |
|---|---|
| `machine Checkout: CheckoutContext` | Every transition closure receives the context and returns the next one |
| `machine Toggle` | No context: closures take the event's parameters and capture the rest |
| `init(url: URL) Idle` | Parameters of the client's `makeObserver` |
| `state(reason: String) Broken` | A `borrowing` property that exists in that phase only |
| `Paused -> resume [allowed] -> Playing` | Returns the combined `PlayerState` enum to switch on; a false guard keeps the phase |
| `[else]` | The branch taken when no other guard matched |
| `/ track`, `@entry X / a`, `@exit X / b` | Action closures run around the transition |
| `Active -*> seek(to: Double) / seek` | A `borrowing` method: runs the action, stays in the phase |
| `Red -> after(30s) -> Green` | `startTimer(onFire:)` and `toGreen()`; leaving `Red` cancels the timer |
| `Jumping -> always [landed] -> Running` | `autoTransition()`, called when you enter the phase |
| `state Active { … }` | Nested phases: `PlayerPhase.Active.Playing` |
| `* -> stop -> Stopped` | `stop()` on every phase that isn't final |
| `@import Sub`, `=> Sub.init`, `@on Sub::State` | A sub-machine carried by its parent, and reactions to it |

When the phase isn't known statically, hold the combined enum (`CheckoutState`). It has every event, and a phase that
doesn't handle one is returned unchanged.

The full syntax is in [`grammar.ebnf`](userstories/grammar.ebnf) and
[`Language-Spec.md`](Sources/Urkel/Urkel.docc/Language-Spec.md). [`Examples/Showcase`](Examples/Showcase) has 20
machines that CI generates, compiles and runs.

### What doesn't work yet

These parse, but the Swift emitter does not generate them:

- **Output events** (`Watching -*> changed(file: URL)` with no action) and **`@parallel` regions** produce no code.
- **History** (`-> Active.History`), and dotted references to a child of a sub-machine, are rejected by the validator.
  The machines waiting on them are in [`Examples/Showcase/Planned`](Examples/Showcase/Planned).
- Action closures don't receive the event's payload.
- A phase with several `after(…)` starts one timer, with the first duration. Guards on timers are ignored.

## When to use it

Reach for Urkel when a flow has more than three or four states and will grow, when its transitions are async, or when
you want the rules checked by the compiler rather than in review. Keep an enum when the machine is trivial, when you
need to store many machines in a collection, or when your team isn't comfortable with `~Copyable` and `consuming` yet.

Machines are move-only. That is what rules out using a state twice, and it has a price: a machine can't go in an
`Array`, be captured by an escaping closure and consumed there, or be a stored property of a copyable type.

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

With `dependencyClient`, tests get `.noop` and you provide the live client:

```swift
extension CheckoutClient {
    static func makeLive() -> Self { .fromRuntime(…) }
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

### The AST in swift-serialization (experiment)

`UrkelSerialization` conforms the AST to [swift-serialization](https://github.com/swiftlang/swift-serialization),
Codable's successor, so any of its formats can read and write an `UrkelFile`. Its JSON is the one Codable writes, and
each reads the other's. On a 200-state machine it encodes 13× faster than Codable and decodes 3.7× faster
([measurements](docs/performance.md#the-ast-as-json)).

It needs Swift 6.4 and OS 27, so it is behind a trait that is off by default: without it, swift-serialization is
neither fetched nor built, and the module is empty. Ask for `traits: ["Serialization"]` on the dependency **and** set
`SWIFT_SERIALIZATION=1` for every build, since a manifest can't see which traits are on:

```swift
import SerializationJSON
import UrkelAST
import UrkelSerialization

let file = try JSONDeserializer().deserialize(UrkelFile.self, from: bytes.span.bytes)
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
- [`userstories/`](userstories/README.md): decisions and the roadmap.

## Credits

States as types come from Alex Ozun's writing on
[making illegal states unrepresentable](https://swiftology.io/articles/making-illegal-states-unrepresentable/) and the
[typestate pattern in Swift](https://swiftology.io/articles/typestate/). The approach to isolation and dependency
injection owes a great deal to [Point-Free](https://www.pointfree.co/) and to Matt Massicotte's
[Intro to Isolation](https://www.massicotte.org/intro-to-isolation/).
