# Changelog

## Unreleased

### Added

- **Transitions to and from a nested state**: `Closed -> search -> Open.Searching`, and `Open.Searching -> found -> …`
  outside the braces. `@entry`, `@exit` and `@on` accept `Open.Searching` too.
- **History**: with `state Open @history { … }`, `Closed -> resume -> Open.History` comes back to the nested state that was
  left last, or to the initial one the first time. It returns the combined state, and a snapshot keeps the history.
- **Data in nested states**: `state(user: String) SignedIn { … }` gives `user` to every nested state, and a nested state
  can carry its own. History brings a nested state back with its data.
- **Timers in nested states.** A nested state's timer stops with it. The one of its parent, started with
  `startSignedInTimer(onFire:)`, runs on while the machine moves inside the parent.
- **Output events** (#11): `Active -*> progress(pct: Float)`, without an action, is a stream that lasts as long as `Active`. Set its
  source, `effects.progress = { player.progressStream() }`, and read it with `for await pct in try state.progress()`.
  Written on `*`, it lasts until a final state.
- **Guards on timers**: `Dimmed -> after(5s) [isPlaying] -> Reading` generates `timerFired()`, which asks the guards.

### Fixed

- A transition written outside the braces from a nested state's short name generated an event that was always refused.
- An unknown state in a transition between nested states, or in `@on`, is an error. It was accepted.
- `@on` with a sub-machine or a region that the file doesn't declare is an error. It generated a method that nothing called.
- `=> Scanner.init` on a transition inside a nested state generated Swift that didn't compile. Without `@import Scanner`, it is an error.
- `@history` on a state without nested states, and `.History` of a state without `@history`, are errors that say why.
- A comment after the brace of a state with nested ones, `state Open {  # note`, hid all its nested states.

Found by the new fuzzer, `Fuzz/` (see `docs/fuzzing.md`):

- **A line that can't be read is an error.** A typo such as `stat Sending`, `@enrty Idle / log` or `machin Transfer` was skipped,
  and so was an empty name, type or guard, and what follows a state's name. `after(5 minutes)` fired after one second, and `always->`
  was an event.
- A state whose brace wasn't closed at the end of the file disappeared. One with nothing between its braces is an error.
- Every parse error says where and what. Some said `ParseFailure error 1` on line 0.
- `format` lost documentation comments, `@parallel`, the arguments of a sub-machine and the values of a timer (#26).
- Names that Swift reserves, such as the event `continue` or the state `Default`, generated Swift that didn't compile. So did a state
  named `None` with data.
- `Idle -> fail -> Failed` and `Busy -> fail(reason: String) -> Failed` generated the same method of the combined state twice. It
  is now one method for both.
- A transition that is never tried, after one without a guard, still made the method ask for the data of its destination.
- A reaction that only names a final state, `@on Scanner::Ready, Gone -> Off`, generated code with a warning.
- Names that Swift can't tell apart are an error that says so: an event without values and the data of its state, two events of a
  state that need the same values, data named `self`, and a state named `Type` in a `@pure` machine.
- A type that isn't Swift is named in the error.
- A NUL character, invisible in most editors, is an error with its line. In a documentation comment, it reached the Swift.

## 0.6.0

### Breaking

- **Guards receive the values of their events**, as actions do: those that every event using the guard carries. In
  `Locked -> enterPin(pin: String) [pinCorrect] -> Unlocked`, `pinCorrect` receives the PIN. Add the parameter to the
  closures of such guards: `effects.pinCorrect = { pin in … }`, or `{ _ in … }` to ignore it.

### Added

- **`machine Subscription @pure`**, for a machine that only moves between states. Its transitions are synchronous, it has no
  client or effects, and its combined state is a value to store in a dictionary, copy and compare. What it would ignore
  is an error: a context, actions, hooks, guards, timers, `always`, `-*>`, sub-machines, and an event value that the next
  state doesn't keep.
- **`@snapshot`** gives the state and the context of a machine as a `Codable`, `Equatable` value, `state.snapshot`, and
  `client.restore(_:)` restarts a machine from it without running any effect. On a `@pure` machine, it makes the combined
  state `Codable`.
- **`@observable`**, with `@snapshot`, generates `CheckoutModel`: a class for SwiftUI that owns the machine and runs one
  event at a time. It needs macOS 14 or iOS 17, and imports `Observation`.

### Fixed

- A parameter of the `init` state named `effects` or `context` generated a client that didn't compile.

## 0.5.0

The generated API is smaller and an event that can't happen says so. This release changes how you build machines: see
[Migrate from 0.4](#migrate-from-04).

### Breaking

- **The combined state changes in place.** `try await state.pay(amount: 1)` replaces `state = try await state.pay(amount: 1)`.
- **An event that the phase doesn't handle throws** `CheckoutRefusal`, with the event and the state. It used to be ignored.
- **A failed event leaves the combined state in its phase**, with its timer running, so it can be sent again.
- **`@exit` hooks run once the transition has succeeded**, after its effect and before its actions. They used to run first.
- **`CheckoutEffects` replaces `CheckoutClientRuntime`**, `fromRuntime` and `noop`. Every closure does nothing by default.
- **`client.start(directory:debounceMs:)` replaces `makeObserver(_:_:)`.**
- **Actions receive the values of their events**: those that every event triggering the action carries.
- **What generates nothing is an error** that says what to write instead: output events, `@parallel`, `@history`, several
  timers in a state, timers and data in nested states, guards on timers and on `-*>`, arguments of a sub-machine.
- `machine VendingMachine` generates `VendingMachine`, not `VendingMachineMachine`.
- Foundation is imported only when the machine names one of its types, or says `@import Foundation`.
- In `UrkelAST`, `effectsTypeName(for:)` and `refusalTypeName(for:)` replace `runtimeTypeName(for:)` and the
  `…PropertyName` helpers.

### Fixed

- Two events with the same name and different payloads in one state, such as `fail` and `fail(reason: String)`, both get a
  method. Only the first did.

### Migrate from 0.4

```swift
// 0.4
let client = CheckoutClient.fromRuntime(CheckoutClientRuntime(
    initialContext: { CheckoutContext() },
    payIntTransition: { context, amount in … },
    succeedTransition: { $0 },
    failTransition: { $0 }
))
var state = CheckoutState(client.makeObserver())
state = try await state.pay(amount: 1)

// 0.5
var effects = CheckoutEffects()
effects.pay = { context, amount in … }
let client = CheckoutClient(context: { CheckoutContext() }, effects: effects)
var state = CheckoutState(client.start())
try await state.pay(amount: 1)
```

## 0.4.1

### Fixed

- **A mistyped line is an error.** `Idle -> send / track -> Sending` generated a `send()` that went nowhere. Anything left
  over on a statement, a line of `@transitions` that isn't a transition, and a `->` without a destination are now
  reported.
- A trailing `# comment` is no longer part of the action's name. `/ increment  # note` generated `incrementNoteAction`:
  if you used such a name, drop the comment from it.
- Timers: dropping a machine, or performing the timed transition early, cancels the timer. Leaving the phase from inside
  `onFire` no longer cancels the rest of that closure.
- The combined state has the in-place events (`-*> seek / seek`), `autoTransition()`, `startTimer(onFire:)` and the timed
  transitions, as the README said.
- A final state inside a compound state no longer generates a call to a method it doesn't have.
- The states inside a compound state, and the destinations of `@on`, are no longer reported as unreachable.

### Added

- The `##` comments on the machine and its states are the documentation of the generated types.

## 0.4.0

The repository now holds only the compiler, and the Swift it generates compiles and depends on nothing.

### Breaking

- **New history.** The repository starts again without the build products that made a clone 253 MB. Versions up to 0.3.1,
  issues and pull requests are in [urkel-archive](https://github.com/mackoj/urkel-archive).
- **Generated code no longer needs swift-dependencies.** Set `"dependencyClient": true` in `urkel-config.json`, or pass
  `--dependency-client`, to get the `DependencyKey` conformance back.
- **The language server and visualizer moved** to [urkel-tools](https://github.com/mackoj/urkel-tools): `urkel-lsp`,
  `UrkelVisualize`, and the `visualize`, `paths` and `test-stubs` commands.
- Transitions of a machine without a context are `async throws` and call their closures, which they did not before.
- `startTimer(onFire:)` takes a closure with no parameter: it notifies the machine's owner, who performs the move.
- Generated files are named after the `.urkel` file.

### Added

- `"accessLevel": "internal"` keeps generated machines out of a library's API.
- [urkel-plugin](https://github.com/mackoj/urkel-plugin): the build plugin with a prebuilt generator.
- `Examples/Showcase` is compiled and run by CI.

### Fixed

- The build plugin declared one of the files it writes, so the client was never compiled.
- Generated Swift that did not compile: wildcards, guards without `[else]`, state data, timers, sub-machines, compound
  states and hooks. A false guard without `[else]` now keeps the phase instead of trapping.

### Breaking, toolchain

- **Swift 6.2 is the minimum toolchain** (was 6.1). Every package in the repository (root, `Benchmarks`,
  `Architecture`, `Examples`, `Examples/Showcase`) declares `swift-tools-version: 6.2` and Swift 6 language mode, and
  compiles its first-party targets with strict memory safety (SE-0458), `ExistentialAny` (SE-0335),
  `InternalImportsByDefault` (SE-0409), `MemberImportVisibility` (SE-0444) and warnings as errors (SE-0480).
- `UrkelParser.parse(_:)` and `parse(source:machineNameFallback:)` now `throws(UrkelParseError)`,
  `SwiftSyntaxEmitter.emit(file:)` and `validate(source:)` `throws(SwiftSyntaxEmitterError)`, and
  `UrkelValidator.validateThrowing(_:)` `throws(UrkelValidationError)` (typed throws, SE-0413). Existing `try` and
  `catch` code keeps compiling; a `catch let error as UrkelParseError` around a lone parse call now warns that the
  cast always succeeds, so write `catch` and use `error` directly. The thrown values are unchanged.
- The minimum `swift-argument-parser` is 1.4.0, the first release with a `Sendable` `CommandConfiguration`.

### Changed

- `UrkelParser`, `UrkelValidator`, `SwiftSyntaxEmitter`, `MustacheEmitter`, `MermaidRenderer`, `PathExplorer`,
  `UrkelGenerator` and `UrkelWatchService` are `Sendable`, so one value can be shared across tasks and actors.
- The CLI's command configurations are `static let` instead of `nonisolated(unsafe) static var`: no shared mutable
  state is left in the CLI.

### Deprecated

- `UrkelV2Emitter`: use `SwiftSyntaxEmitter`, which it has always aliased.
