# ADR 0003: Pure Core Swift 6 Modules with Strict Safety Gates

## Status

Accepted

## Context

Remote desktop hosts hold Screen Recording and Accessibility privileges. A parser crash, data race, or state-machine bypass in network-facing code creates a direct security risk.

## Decision

1. Keep `CryptoNoise`, `CoreProtocol`, `RateControl`, and `TransportCore` in pure Swift 6 packages. Allow zero UI or capture imports inside those targets.
2. Compile with Swift 6 strict concurrency and `-warnings-as-errors`.
3. Ban `!`, `as!`, `try!`, and implicitly unwrapped optionals through SwiftLint `--strict`.
4. Enforce hard per-channel byte limits before payload allocation and fuzz all parsers in CI via `VetroFuzz`.
5. Keep OS adapters (`ScreenCaptureKit`, `VideoToolbox`, `CGEvent`, `Network.framework`) in thin edge modules in M1 to M3.

## Consequences

- Security-critical code compiles and tests in seconds with `swift test` without needing displays, permissions, or simulators.
- Bugs in framing, crypto, or state transitions are caught by deterministic law tests and fuzz runs before reaching privileged macOS APIs.
