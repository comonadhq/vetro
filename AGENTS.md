# Vetro Agent Guide

## Commands

Run all gates from the repository root before every commit or PR:

```sh
swift build -Xswiftc -warnings-as-errors
swift test -Xswiftc -warnings-as-errors
swift test -Xswiftc -warnings-as-errors -Xswiftc -DVETRO_DISABLE_BILLING --filter SessionStateMachineTests
swift run -c release -Xswiftc -warnings-as-errors VetroFuzz --iterations 25000 --seed 20261130
swiftlint lint --strict
swiftformat --lint .
```

Check plans, ADRs, and prose with `astack`:

```sh
astack check plan --all --strict
astack check adr --base main
astack check ste <file> --surface doc --mode deny
```

## Hard Rules

- Target Swift 6 language mode with strict concurrency and `-warnings-as-errors`.
- Keep `CryptoNoise`, `CoreProtocol`, `RateControl`, and `TransportCore` free of UI and OS capture imports.
- Do not write `!`, `as!`, `try!`, or implicitly unwrapped optionals.
- Keep `Noise_IKpsk2` encryption active inside every transport, including loopback and tunnels.
- Respect macOS Screen Recording and Accessibility TCC permissions. Never bypass FileVault, non-Lock-Screen Secure Input, or an un-opted-in Lock Screen. Opt-in Mac biometric unlock follows ADR 0013 only.
- Keep StoreKit binaries free of external self-build links (App Store Guideline 3.1.1). Document self-builds only in `docs/self-building.md`.
- Run `astack-sol-loop` with a 2-round budget on every pull request before merge.
- Keep all prose and identifiers clean-room with zero references to external commercial origins.

## Where Facts Live

- Domain terms and bounded contexts: [CONTEXT.md](CONTEXT.md)
- Architectural decisions: [docs/adr/README.md](docs/adr/README.md)
- Active programme plan: [docs/plans/vetro-v1/index.md](docs/plans/vetro-v1/index.md)
- Self-build instructions (`VETRO_DISABLE_BILLING`): [docs/self-building.md](docs/self-building.md)
