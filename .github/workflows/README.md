# Workflows

| Workflow | File | Trigger | Filter |
| --- | --- | --- | --- |
| CI | `ci.yml` | Every pull request, each night on `main`, and `workflow_dispatch` | App jobs run unless the diff is website-only. `paths-ignore` is not used. A skipped job reports success, so a required check does not stay pending. |
| Website | `website.yml` | Push to `main` and pull requests that touch `apps/website/**` or `.github/workflows/**` | Lint, type-check, test, and build in `apps/website`. |
| Relay Perf | `relay-perf.yml` | Push to `main`. Pull requests that touch `Packages/VetroTailnet/go/relay/**`, the Go module files, `build-tags`, or `.github/workflows/**` | On push, the perf job is skipped when the diff is website-only. On a pull request the path list above is the filter. |
| Release VetroHost | `release-host-dmg.yml` | Push of a `v*` tag, and `workflow_dispatch` | None. Appcast generation and the Homebrew cask step stay in this workflow. |

Only the CI workflow has a schedule.

## CI jobs

| Job | Holds |
| --- | --- |
| Package, Go Relay, and Lint | Format, lint, package tests, fuzz smoke, Go tests, and the proof of the Go library |
| VetroHost and DMG | Xcode Cloud setup, Host tests, and the DMG |
| VetroClient iOS Tests | All unit tests and UI tests of the Client |
| VetroClient Archive and Self-Build | The Release archive, and the Client in the self-build mode |

The jobs run one after the other, because GitHub gives about one free Mac at a time. A failed job does not stop the next one, so one failure does not hide another.

- `.github/actions/tailnet-xcframework` restores the Go library when its sources did not change. Each job checks it against the committed checksum before use.
- The self-build mode changes 3 source files. Each app builds in that mode, but only the suites that read the mode run a second time.

## Website-only diff

Every changed path is one of:

- `apps/website/**`
- `docs/**`
- `formal/WebsiteCopyContract.tla` and `formal/WebsiteCopyContract.cfg`
- `.astack/proof/website-*`

`docs/**` is in this set because those files are not inputs to the Swift, Xcode, Go, xcframework, or DMG jobs. A website pull request such as #96 also edits the plan and the website contract.

An empty diff, a missing base, or any other path runs the app jobs. That includes `Sources`, `Tests`, apps other than `apps/website`, `Package.swift`, `Packages/`, `project.yml`, `Config/`, `scripts/`, and `.github/workflows/`.

The rule is `app-path-filter.sh`. `app-path-filter.test.sh` covers a website-only list with the same paths as #96, and a diff that adds a workflow file.
