# Changelog

## Unreleased

### Added

- `UrkelSerialization`, an experiment: the AST in [swift-serialization](https://github.com/swiftlang/swift-serialization),
  Codable's successor, behind a `Serialization` trait that is off by default. Needs Swift 6.4 and OS 27.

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
