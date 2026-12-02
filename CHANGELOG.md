# Changelog

## Unreleased

### Breaking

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
