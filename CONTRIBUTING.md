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

Run every gate locally and make sure all pass with zero warnings:

```sh
swift build -Xswiftc -warnings-as-errors
swift test -Xswiftc -warnings-as-errors
swift run -c release VetroFuzz --iterations 25000
swiftlint lint --strict
swiftformat --lint .
```

Run all interface tests (`VetroClientUITests`) two times: on an iPhone Simulator and on an iPad Simulator.

## Licensing

Contributions are licensed under the MIT License in [LICENSE](LICENSE).
