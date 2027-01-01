# Checks on GitHub

This contract gives the facts of the pull request checks of the apps (`.github/workflows/ci.yml`).

## Jobs

- `changes` runs on Linux. It tests the path filter, the stored Go library check, and the localized texts of the Client.
- `changes` classifies the diff into six scopes: `app`, `go`, `packages`, `host`, `client`, and `release_packaging`. It also evaluates the `ci:local-verified` label.
- `mac` runs each check that needs a Mac in one job, gated by the touched scopes:
  1. The format and lint rules.
  2. The Go tests and the proof of the Go library (`go`, plus `packages` and `release_packaging` for Go installation).
  3. The SwiftPM cache restore, the package tests, the fuzz smoke, the tailnet package, and the local model package (`packages`).
  4. Xcode project setup, Xcode Cloud setup (`client` and `release_packaging`), and Host tests (`host`). It also runs the Host DMG, profile, and HID probe scripts (`host` and `release_packaging`).
  5. The unit tests and UI tests of the Client on the newest iPhone simulator (`client`). It then runs the Release archive (`client` and `release_packaging`).
- A pull request builds the self-build mode only when it touches `release_packaging`. The run at night and a manual run build it each time. This block needs about 19 minutes on a Mac of GitHub.
- `release_packaging` has only the files that can break a release alone:
  - the release scripts and the notices
  - the entitlements, `Info.plist` and `PrivacyInfo.xcprivacy`
  - the code that reads the self-build mode or shows legal links
- A text, a widget or an intent does not belong to `release_packaging`. The run at night builds the archive.
- The Mac job stops on the first failed step, so a broken run frees the Mac quickly.
- The job still runs its failure uploads (`VetroTailnetGo-xcframework` and `client-tests`) and deletes each build folder that ran, because the disk of the Mac is small.
- When a phone test fails, the job keeps its film, its pictures and its screen text for 3 days. The artifact is `client-tests`. A job with no failed phone test keeps nothing.
- `formal/FailedTestFilm.tla` models these steps. Without its own condition, GitHub skips the upload and the cleanup after a failure.

## Quick set and full set

- The quick set has each test of the behavior. The full set adds the slow tests, such as real video, real voices, large files and the long journeys.
- A test of the full set reads the variable `VETRO_FULL_TESTS` (`FullRun.swift` in each test folder). Without it, the test skips itself.
- A pull request runs the quick set. The run at night and a manual run set `VETRO_FULL_TESTS=1` for `swift test`. They also set `TEST_RUNNER_VETRO_FULL_TESTS=1`, because `xcodebuild` gives a test only the variables with this prefix.
- `scripts/check.sh quick` runs the quick set on a Mac of a person before a merge, and only the parts that the change touches. `scripts/check.sh full` runs each test and each release check before a release.
- The interface tests of the iPad run only with `scripts/check.sh`. The pictures of `ScreenGalleryUITests` are not a part of a set.
- `scripts/check.sh` uses up to 4 iPhone simulators that run now. In the quick run, the last one runs the journeys, and the others share the unit tests (`scripts/test-parts.py`). In the full run, each one has a part of both. The first part skips only the suites of the other parts, so a new suite always runs.
- `scripts/check.sh approve` runs the quick set for the pushed commit. For a change of `release_packaging`, it also runs the release checks. When all checks pass and the pull request still has this commit, it sets `ci:local-verified`. GitHub then needs about 1 minute and no Mac.
- It gives no mark for a change of the Go library, because only the Xcode of GitHub gives the committed checksum.

## Fast path for locally verified pull requests

- A same-repo pull request that already passed full local verification can carry the `ci:local-verified` label.
- `changes` sets `skip_heavy=true` only when the event is `pull_request`, the head repository equals `github.repository`, and the event sender is in `vars.CI_LOCAL_VERIFIED_OWNERS`.
- Only `opened` with `ci:local-verified`, or `labeled` specifically for `ci:local-verified`, qualifies for the current head commit. A subsequent push (`synchronize`), a reopen, or an unrelated label clears the fast path and runs `mac`.
- When `changes` succeeds with `skip_heavy=true`, GitHub skips `mac` and reports it as passed after the Linux steps succeed.
- Fork pull requests, non-owner actors, unset `vars.CI_LOCAL_VERIFIED_OWNERS`, nightly `schedule` runs on `main`, `workflow_dispatch` runs, and tag releases (`release-host-dmg.yml`) never set `skip_heavy=true`. Every nightly run and manual run sets all six scopes to `true`.
- If `changes` fails, `mac` does not skip. It fails closed.

## Macs of GitHub

- The checks use the free Macs of GitHub. With Xcode 27, one Mac at a time or none is free for this repository.
- GitHub stops a job that finds no Mac in 15 minutes: `The job was not acquired by Runner of type hosted even after multiple attempts`.
- Four jobs at the same time stopped each other. `#280` needed 6 attempts and 158 minutes for 84 minutes of work.
- Four jobs in a row did not help either. In `#281`, two of them found no Mac, and a new start of the first job starts all later jobs again.
- One job needs a Mac one time. Without a Mac it loses 15 minutes and no finished work.
- `mac` caches SwiftPM downloads (`~/Library/Caches/org.swift.swiftpm` and `$RUNNER_TEMP/spm-source-packages`) with `actions/cache@v6`.
- The cache key uses `Config/Package.resolved`, `Packages/VetroLocalModel/Package.swift`, and `project.yml`. Host and Client test builds also turn off the compiler index store.
- A push to `main` starts no Mac job, because the pull request tested the same files. The checks and the relay test (`relay-perf.yml`) run on `main` each night, and by hand with `workflow_dispatch`. The run at night also keeps the stored Go library and the SwiftPM cache warm.

## Go library

- The library has 3 parts: one for macOS, one for the iPhone and one for the iPhone simulator. Each part is for Apple silicon and requires version 27.0 (`docs/adr/0015-require-version-27.md`).
- One build of the older library with 5 parts needed 299 seconds on GitHub. Its 2 Intel parts needed 143 seconds of them. These are medians of 264 builds.
- The apps use each function that the library exports. A function with no caller stops the Go tests.
- `.github/actions/tailnet-xcframework` restores the library from the store of GitHub. The key holds the Xcode build, the Go sources without their tests, the headers, the build script and the committed checksum.
- With no stored library, the job builds it two times, at two paths, to prove a reproducible build.
- The job stores the library only after that proof. So a library in the store always has the proof.
- The Xcode Cloud setup builds the library only when no library passes the check. Before, this step built it two more times in each job and needed 5 minutes for it.
- The job keeps the compiled Go packages between runs, with the hash of `go.sum` as the key. `-count=1` runs each Go test again, so no result comes from the store.
- The notice check of the disk image reads the Go modules, so it needs the Go of the job.
- `scripts/build-tailnet-xcframework.sh --check` compares the library with the committed checksum before each use. With a different or missing library, the job fails.
- Only the Xcode of GitHub gives the committed checksum. After a change of the library, the proof of the first job thus fails. The job uploads the library and its new checksum file, `VetroTailnetGo.xcframework.sha256`, stores nothing and stops red. A person puts the new file in the place of the committed one.
- Two builds that differ give no checksum file, and no library from the store gets one.
- `formal/TailnetLibraryStore.tla` models the store, and a stored library can change at any time in it.

## Self-build mode

- The condition `VETRO_DISABLE_BILLING` changes 3 source files: `Sources/CoreProtocol/EntitlementMode.swift`, `apps/ClientApple/VetroClientApp.swift` and `apps/ClientApple/UI/Settings/PlanSettingsView.swift`.
- The package and both apps compile in that mode when their scope runs.
- Only the tests that read the mode run again: `SessionStateMachineTests`, `VetroHostSmokeTests`, `VetroClientSmokeTests` and one test of `ClientTierAndGroupsTests`.

## Tests with a network

- A plain TCP dial takes any local port. For some seconds, Network.framework can then give it the port pair of an earlier connection, with the two ports swapped. The dial fails with `Address already in use`.
- This needs a server on a port that a client used some seconds before, and the same TCP options as before. In a long run, the ports of the servers follow the ports of the clients, so it happened sometimes.
- The test proxy had the same fault. It then closed the tunnel, and the client said `The network connection was lost`.
- Each TCP dial of a test uses `loopbackTCPConnection`, which takes a fresh local port. The lint rule `tests_fresh_tcp_port` stops a plain dial.
- The apps do not have this fault. The tunnel uses `URLSession`. To such a server port, 78 of 78 tunnel dials connected, and each plain TCP dial beside them failed. A QUIC dial takes a fresh local port (`makeClientQuicParameters`), and `QuicHostNameDialTests` holds that rule.
- `formal/LocalPortReuse.tla` models the ports, the kept pairs and the dials.

## Acceptance criteria

- Given a pull request, then one job asks GitHub for a Mac. A push to `main` asks for none [criterion:CI-MAC-1].
- Given a stored, a changed or a missing library, then a job uses it only when its checksum is the committed one [criterion:CI-LIBRARY-1].
- Given a job with the committed library, then no later step builds the library again [criterion:CI-LIBRARY-2].
- Given the library, then it has one part each for macOS, the iPhone and the iPhone simulator. Each part is for Apple silicon and requires version 27.0 [criterion:CI-LIBRARY-3].
- Given an exported function of the library, then the apps use it [criterion:CI-LIBRARY-4].
- Given a failed phone test, then the job keeps its film. Given no failure, then it keeps nothing [criterion:CI-FILM-1].
- Given a library with a new checksum, then the job fails and gives the checksum file that proves this library [criterion:CI-LIBRARY-5].
- Given the run at night or a manual run, then it sets the variable of the full set for `swift test` and for `xcodebuild`. A pull request does not [criterion:CI-FULL-1].
- Given a server on a port that a client used before, then two TCP dials of a test connect to it [criterion:CI-NETWORK-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| CI-MAC-1 | `ci-one-mac-at-a-time` | `.github/workflows/app-path-filter.test.sh` |
| CI-FILM-1 | `ci-failed-test-film` | `.github/workflows/app-path-filter.test.sh` |
| CI-FULL-1 | `ci-full-run` | `.github/workflows/app-path-filter.test.sh` |
| CI-LIBRARY-1 | `ci-library-check` | `scripts/build-tailnet-xcframework.test.sh` |
| CI-LIBRARY-2 | `ci-library-once` | `scripts/build-tailnet-xcframework.test.sh` |
| CI-LIBRARY-3 | `ci-library-parts` | `Packages/VetroTailnet/Tests/VetroTailnetTests/TailnetLibraryPartsTests.swift` |
| CI-LIBRARY-4 | `ci-library-exports` | `Packages/VetroTailnet/go/capi/exports_test.go` |
| CI-LIBRARY-5 | `ci-library-new-checksum` | `scripts/build-tailnet-xcframework.test.sh` |
| CI-NETWORK-1 | `loopback-tcp-former-port` | `Tests/NetworkAdaptersTests/LoopbackTCPDialTests.swift` |
