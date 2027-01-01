# Agent notes

Urkel is a DSL and compiler: `.urkel` files describe state machines, and the compiler generates compile-time safe
typestate Swift (`~Copyable` machines with `consuming` transitions) that imports at most Foundation, and Observation for an `@observable` machine. Products and
their dependencies are in `Package.swift`; the language is in `userstories/grammar.ebnf` and
`Sources/Urkel/Urkel.docc/Language-Spec.md`; usage is in `README.md`.

Read `CODING_STANDARDS.md` before writing code.

## Build and test

- `swift build --build-tests` and `swift test`; one suite with `swift test --filter <Suite>`.
- Generated code: `swift test --package-path Examples/Showcase` generates every showcase machine through the build
  plugin, compiles it and runs it. Run it for any emitter change.
- CI (`.github/workflows/ci.yml`) builds and tests on macOS, runs the architecture rules and builds the benchmarks.
- Architecture rules: `swift test --package-path Architecture` (macOS only) runs the mechanical part of
  `CODING_STANDARDS.md` as [swift-llm-check](https://github.com/mackoj/swift-llm-check) rules, listed in
  `docs/architecture-rules.md`. A failure prints the rule, why it exists and how to fix it: fix the code, never add
  a baseline. A new or changed rule needs its rationale and bad and good examples, a `DetectorTests` case, and
  `LLM_CHECK_RECORD=1 swift test --package-path Architecture` to regenerate the document.
- Fuzzer: `swift run --package-path Fuzz urkel-fuzz` tries random machines and damaged files for about a minute (macOS). Run it
  for any change to the parser, the validator or the Swift emitter. A new feature joins `MachineWriter` and `Model`, and each bug
  it finds becomes a test: `docs/fuzzing.md`.
- Benchmarks: `swift package --package-path Benchmarks benchmark`. A change made for speed or memory states its
  before and after in the pull request; a change to a hot path (parsing, validation, emission) checks it did not
  regress, including on the large synthetic machine. Measuring, comparing and profiling: `docs/performance.md`.

## Related repositories

- `urkel-tools`: language server and visualizer. It depends on this package's libraries.
- `urkel-plugin`: `Plugins/UrkelPlugin` with a prebuilt `UrkelCLI`. Its release workflow takes an `urkel` tag and copies
  the plugin from it: release it after each `urkel` release.
- `urkel-vscode-lang`: the VS Code extension.

## Docs travel with code

- `README.md` is the user documentation; DocC lives in `Sources/Urkel/Urkel.docc`.
- `site/index.html` is the landing page (GitHub Pages, `.github/workflows/pages.yml`). Its `.urkel` sample, generated
  Swift excerpts, install snippet, feature claims and benchmark numbers repeat the README, the emitter's output and
  `docs/performance.md`: update them in the same change.
