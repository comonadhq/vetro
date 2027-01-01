# Contributing to Vetro

## Engineering Rules

- Target Swift 6 language mode with strict concurrency enabled.
- Keep domain logic, cryptography, protocol codecs, and rate control in pure Swift packages.
- Do not use `!`, `as!`, `try!`, or implicitly unwrapped optionals.
- Model protocol states and errors as exhaustive `enum` types. Prefer `struct` and `let`.
- Return expected failures as `Result` or typed `throws`. Reserve `precondition` for impossible programmer bugs.
- Parse untrusted input once at the system edge with strict byte bounds.
- Keep comments rare. Use doc comments only for public API contracts or external protocol constraints.

## Required Checks Before Every PR

Run the checks locally and make sure that all pass with zero warnings:

```sh
scripts/check.sh quick
```

The quick run builds and tests only the parts that your change touches. It needs an iPhone Simulator and an iPad Simulator for a change of the iPhone app. Without this script, run the commands in [AGENTS.md](AGENTS.md).

Before a release, run each test and each release check:

```sh
scripts/check.sh full
```

A slow test runs only in the full run, with `.enabled(if: FullRun.isOn)`. When a test makes a limit of the product shorter, one check must hold the usual limit.

## Licensing

Contributions are licensed under the MIT License in [LICENSE](LICENSE).
