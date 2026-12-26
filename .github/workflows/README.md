# Workflows

| Workflow | File | Trigger | Filter |
| --- | --- | --- | --- |
| CI | `ci.yml` | Every pull request, each night on `main`, and `workflow_dispatch` | App jobs run unless the diff is website-only. `paths-ignore` is not used. A skipped job reports success, so a required check does not stay pending. |
| Website | `website.yml` | Push to `main` and pull requests that touch `apps/website/**` or `.github/workflows/**` | Lint, type-check, test, and build in `apps/website`. |
| Relay Perf | `relay-perf.yml` | Each night on `main`, `workflow_dispatch`, and pull requests that touch `Packages/VetroTailnet/go/relay/**`, the Go module files, `build-tags` or this workflow | The path list is the filter. |
| Release VetroHost | `release-host-dmg.yml` | Push of a `v*` tag, and `workflow_dispatch` | None. Appcast generation and the Homebrew cask step stay in this workflow. |

CI and Relay Perf have a schedule at night. A push to `main` starts no Mac job.

## CI jobs

| Job | Holds |
| --- | --- |
| Detect app changes | The path filter, and its tests |
| Mac checks | Format, lint, package tests, fuzz smoke, Go tests, the proof of the Go library, Xcode Cloud setup, Host tests, the DMG, all Client tests, the self-build mode and the Release archive |

One job holds all checks that need a Mac, because GitHub gives one free Mac at a time or none. A failed step does not stop the next one, so one failure does not hide another.

- `.github/actions/tailnet-xcframework` restores the Go library when its sources did not change. Each job checks it against the committed checksum before use.
- The self-build mode changes 3 source files. Each app builds in that mode, but only the suites that read the mode run a second time.

## Website-only diff

Every changed path is one of:

- `apps/website/**`
- `docs/**`
- `formal/Website*` and `formal/Site*`, the models of the site
- `.astack/matrix.json` and `.astack/proof/*.json`

`docs/**` is in this set because those files are not inputs to the Swift, Xcode, Go, xcframework, or DMG jobs. A website pull request such as #96 also edits the plan and the website contract.

The matrix and the proof records are also in this set, because no job reads them. A change of the apps always has a second path that needs a Mac.

An empty diff, a missing base, or any other path runs the app jobs. That includes `Sources`, `Tests`, apps other than `apps/website`, `Package.swift`, `Packages/`, `project.yml`, `Config/`, `scripts/`, and `.github/workflows/`.

The rule is `app-path-filter.sh`. `app-path-filter.test.sh` covers a website-only list with the same paths as #96, and a diff that adds a workflow file.
