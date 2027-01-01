# Workflows

| Workflow | File | Trigger | Filter |
| --- | --- | --- | --- |
| CI | `ci.yml` | Pull request (`opened`, `synchronize`, `reopened`, `labeled`, `unlabeled`), each night on `main`, and `workflow_dispatch` | App steps run by touched scope (`go`, `packages`, `host`, `client`, `release_packaging`). Website-only diffs and owner-labeled same-repo pull requests with `ci:local-verified` skip the Mac job after Linux steps pass. `paths-ignore` is not used. A skipped job reports success, so a required check does not stay pending. |
| Website | `website.yml` | Push to `main` and pull requests that touch `apps/website/**`, `.github/workflows/**`, `docs/brand.md` or `apps/Shared/KitPalette.swift` | Lint, type-check, test, and build in `apps/website`. |
| Relay Perf | `relay-perf.yml` | Each night on `main`, `workflow_dispatch`, and pull requests that touch `Packages/VetroTailnet/go/relay/**`, the Go module files, `build-tags` or this workflow | The path list is the filter. |
| Release VetroHost | `release-host-dmg.yml` | Push of a `v*` tag, and `workflow_dispatch` | None. Appcast generation and the Homebrew cask step stay in this workflow. |

CI and Relay Perf have a schedule at night. A push to `main` starts no Mac job.

## CI jobs

| Job | Holds |
| --- | --- |
| Detect app changes | The path filter, its tests, the Go library tests, the Client text check, and the `ci:local-verified` rule |
| Mac checks | Format, lint, and each touched scope across Go, packages, Host, Client, self-build, and release packaging |

One job holds all steps that need a Mac, because GitHub gives one free Mac at a time or none. The Mac job stops on the first failed step. It still uploads failure artifacts and clears each build folder that ran.

- `.github/actions/tailnet-xcframework` restores the Go library when its sources did not change. Each job compares it with the committed checksum before use.
- `actions/cache@v6` caches SwiftPM downloads and binary artifacts between runs.
- The self-build mode changes 3 source files. A pull request builds that mode only when it touches `release_packaging`, and the run at night builds it each time. Only the suites that read the mode run a second time.
- A pull request runs the quick set of tests. The run at night and a manual run set `VETRO_FULL_TESTS=1` for `swift test` and `TEST_RUNNER_VETRO_FULL_TESTS=1` for `xcodebuild`, so they also run the slow tests.
- The Client tests use an iPhone simulator. The interface tests of the iPad run only on a Mac of a person, with `scripts/check.sh`.
- A same-repo pull request can skip the Mac job when an owner in `vars.CI_LOCAL_VERIFIED_OWNERS` applies `ci:local-verified` to the current head commit. Later pushes, non-owner actors, fork pull requests, nightly runs, and manual runs always run the Mac job.

## Website-only diff

Every changed path is one of:

- `apps/website/**`
- `docs/**`
- `formal/Website*` and `formal/Site*`, the models of the site
- `.astack/matrix.json` and `.astack/proof/*.json`

`docs/**` is in this set because those files are not inputs to the Swift, Xcode, Go, xcframework, or DMG jobs. A website pull request such as #96 also edits the plan and the website contract.

The matrix and the proof records are also in this set, because no job reads them. A change of the apps always has a second path that needs a Mac.

An empty diff, a missing base, or any unknown path sets every scope to `true`.

The rule is `app-path-filter.sh`. `app-path-filter.test.sh` tests website-only diffs, each scope, the `ci:local-verified` guards, and the fail-fast and cleanup rules.
