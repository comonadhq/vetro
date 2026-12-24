# Checks on GitHub

This contract gives the facts of the pull request checks of the apps (`.github/workflows/ci.yml`).

## Jobs

- `package` runs the format and lint checks, the package tests, the fuzz smoke and the Go tests. It also proves the Go library.
- `host` runs the Xcode Cloud setup, the Host tests and the DMG packaging.
- `ios-client-latest` runs all unit tests and UI tests of the Client on the newest iPhone simulator.
- `ios-client-release` builds the Client in the self-build mode and checks the Release archive.
- The four jobs run one after the other: `package`, `ios-client-latest`, `host`, `ios-client-release`. A failed job does not stop the next one, so one failure does not hide another.

## Macs of GitHub

- The checks use the free Macs of GitHub. With Xcode 27, about one Mac at a time is free for this repository.
- GitHub stops a job that finds no Mac in about 15 minutes: `The job was not acquired by Runner of type hosted even after multiple attempts`. Four jobs at the same time then stop each other.
- `#280` needed 6 attempts and 158 minutes. Its four jobs ran 84 minutes. One job after the other needs one attempt.
- A push to `main` starts no Mac job, because the pull request tested the same files. The checks and the relay test (`relay-perf.yml`) run on `main` each night, and by hand with `workflow_dispatch`. The run at night also keeps the stored Go library.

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

- Given a pull request, then at most one job at a time asks GitHub for a Mac. A push to `main` asks for none [criterion:CI-MAC-1].
- Given a stored, a changed or a missing library, then a job uses it only when its checksum is the committed one [criterion:CI-LIBRARY-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| CI-MAC-1 | `ci-one-mac-at-a-time` | `.github/workflows/app-path-filter.test.sh` |
| CI-LIBRARY-1 | `ci-library-check` | `scripts/build-tailnet-xcframework.test.sh` |
