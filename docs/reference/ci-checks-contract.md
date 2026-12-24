# Checks on GitHub

This contract gives the facts of the pull request checks of the apps (`.github/workflows/ci.yml`).

## Jobs

- `package` runs the format and lint checks, the package tests, the fuzz smoke and the Go tests. It also proves the Go library.
- `host` runs the Xcode Cloud setup, the Host tests and the DMG packaging.
- `ios-client-latest` runs all unit tests and UI tests of the Client on the newest iPhone simulator.
- `ios-client-release` builds the Client in the self-build mode and checks the Release archive.
- Each job starts by itself, so one failure does not hide another.

## Go library

- `.github/actions/tailnet-xcframework` restores the library from the store of GitHub. The key holds the Xcode build, the Go sources without their tests, the headers, the build script and the committed checksum.
- With no stored library, each job builds it. The `package` job builds it two times, at two paths, to prove a reproducible build.
- Only the `package` job stores the library, and only after that proof. So a library in the store always has the proof.
- The `host` job installs Go by itself, because the notice check of the disk image reads the Go modules.
- `scripts/build-tailnet-xcframework.sh --check` compares the library with the committed checksum before each use. A different or missing library stops the job.
- `formal/TailnetLibraryStore.tla` models the store, and a stored library can change at any time in it.

## Self-build mode

- The condition `VETRO_DISABLE_BILLING` changes 3 source files: `Sources/CoreProtocol/EntitlementMode.swift`, `apps/ClientApple/VetroClientApp.swift` and `apps/ClientApple/UI/Settings/PlanSettingsView.swift`.
- The package and both apps compile in that mode in each run.
- Only the tests that read the mode run again: `SessionStateMachineTests`, `VetroHostSmokeTests`, `VetroClientSmokeTests` and one test of `ClientTierAndGroupsTests`.

## Acceptance criteria

- Given a stored, a changed or a missing library, then a job uses it only when its checksum is the committed one [criterion:CI-LIBRARY-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| CI-LIBRARY-1 | `ci-library-check` | `scripts/build-tailnet-xcframework.test.sh` |
