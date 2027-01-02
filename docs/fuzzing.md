# Fuzzing

`Fuzz/` looks for mistakes that nobody thought of testing. It is a separate package, so Urkel's clients never depend on it.
From the repository root:

```sh
swift run --package-path Fuzz urkel-fuzz
```

It takes about a minute, after the first build. Each run starts from another random seed, which it prints.

## What it checks

**Damaged files.** It changes the lines, words and characters of the `.urkel` files in this repository, then checks that:

- nothing crashes or hangs: each worker is a process of its own;
- a parse error has a line and says what was expected;
- printing a file and parsing it again gives the same tree;
- a file that passes validation generates Swift, or a `SwiftSyntaxEmitterError.unsupported` that says why not. Some of them are
  compiled too, when they only use types that the fuzzer knows.

**Random machines.** `MachineWriter` writes valid machines as text. Each is generated, compiled with warnings as errors, and run
with random events. At each step, its trace is compared with the one of `Model`, which interprets the file and shares no code with
the emitter: the state and its data, the context, what effects, guards, hooks and actions were called, with what and in what order,
what was refused, and what threw. Snapshots are saved and restored in the middle, and an `@observable` machine also runs through its
model. It also listens to the output events: a value arrives while the machine is in the state, and the stream ends after it.
For an output event of `*`, it ends at a final state.

## When it finds something

It prints the seed of each failure, and a command that tries that one again:

```sh
swift run --package-path Fuzz urkel-fuzz machine 1049
swift run --package-path Fuzz urkel-fuzz text 11
```

Either Urkel is wrong, or `Model` is: the language specification decides. Fix it, and add a small test to
`Tests/UrkelTests/FuzzingTests.swift`, because the same seed gives another machine as soon as `MachineWriter` changes. If the
mistake is in the behaviour of the generated Swift, test it in `Examples/Showcase`.

## Options

| Option | Default | |
|---|---|---|
| `--seed` | random | Where to start |
| `--texts` | 8000 | How many damaged files |
| `--machines` | 200 | How many random machines |
| `--show` | 2 | How many failures of each kind to print in full |
| `--keep` | | Keeps the generated Swift, and prints where |

## Adding a feature

A feature that generates Swift joins the fuzzer in the same change: `MachineWriter` writes it, `Model` interprets it from the
specification, never from the emitter, and `Harness` drives it if it adds something to call. To check that the fuzzer sees it, break
`Model` on purpose: it has to fail.

## What it doesn't check

- That a timer fires, and when: it starts the timers and calls their transitions itself. `Examples/Showcase` waits for real ones.
- `dependencyClient`, which needs the swift-dependencies package, and the Mustache templates.
- The phase-typed machines on their own: they run inside the combined state.
- What generates nothing yet: `@parallel`.
