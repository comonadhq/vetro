# B06/S3 Remote Host Update Contract

This document records the facts of `#187` in `B06/S3`.
It maps each remote Host update criterion to automated tests, localization checks, and the formal model.
The ADR in `docs/adr/0011-protocol-versions-for-v1-features.md` records the wire allocations.

## Wire protocol and feature gating

- `ProtocolFeatureSet` allocates bit 9 (`hostRemoteUpdate`) inside `v1Baseline` on protocol version 11.
- Older protocol 11 peers that omit bit 9 stay interoperable without remote update messages.
- `ControlMessage` adds tag 41 (`checkHostUpdate`), tag 42 (`hostUpdateStatus`), tag 43 (`installHostUpdate`), and tag 44 (`cancelHostUpdate`).
- `RevokeSessionReason` adds raw value 6 (`hostUpdating`).
- `RevokeSessionReason.wireReason(for:)` emits `.hostUpdating` only when both peers negotiate bit 9, and falls back to `.hostStopped` otherwise.
- `SessionStateMachine` enforces post-`hello` and post-`welcome` ordering, direction rules, and negotiated bit 9 for tags 41 to 44.
- `Sources/VetroFuzz/HostRemoteUpdateFuzz.swift` fuzzes tags 41 to 44 and wire bounds.

## Host headless Sparkle driver and authority

- `CryptoNoise`, `CoreProtocol`, `RateControl`, and `TransportCore` keep zero UI, Sparkle, or OS capture imports.
- `DualModeSparkleUserDriver` drives Sparkle 2 headlessly in remote mode with zero macOS modal windows.
- Local Settings update checks continue to use `SPUStandardUserDriver` in local mode.
- `HostSessionController+HostUpdate.swift` gates check, install, and cancel behind an active Session, arbiter synchronization, live macOS Accessibility trust, and non-view-only policy.
- `installHostUpdate` matches the exact staged `(version, build)` pair and accepts zero URLs from the Client.
- `SparkleHostUpdateController` probes with `checkForUpdateInformation()` and installs with silent `checkForUpdatesInBackground()` to prevent desktop windows and prompts.
- `SystemHostUpdateArchivePreflightVerifier` downloads the release archive once with streaming progress and verifies Ed25519 and Developer ID signatures on the unique app bundle.
- `SystemHostUpdateAuthChecker` preflights bundle ownership and group writability and maps authorization denial to `.requiresAdminAuth`.
- `HostUpdatePolicy` reports `.selfBuilt` or `.unconfigured` when Sparkle updates are inactive.
- `HostAuditLog` records every check, install request, relaunch, cancel, and typed denial with zero secret bytes.
- After preflight passes, the Host writes a durable audit entry and commits atomically with `HostSessionArbiter` before Sparkle starts staging.
- `HostUpdateLoopbackArchiveServer` delivers that verified archive to Sparkle over `127.0.0.1`. `SystemHostUpdateSignatureVerifier` verifies the downloaded and staged copies again before relaunch.
- The Host keeps hosting and the active Session open through Sparkle preparation so preparation errors clear commit and reach the Client. If the Client disconnects during committed preparation, the Host still finishes or clears the commit safely.
- When Sparkle is ready to restart, the Host saves a bounded resume marker, sends `.relaunching`, closes with `.hostUpdating`, and stops hosting.
- If Sparkle fails after restart teardown while the Host stays open, the Host clears the commit and restores hosting.
- A stop of the Host returns only when its direct port and the port of its tunnel are free (`ListenerReleases`). The wait ends when each listener reports its end, and after 2 seconds at most. A server starts its listener before a stop can cancel it, because a listener that starts after its cancel reports nothing. So the Host gets the same two ports again after a failed update, and also when a person turns the tunnel off and on.
- After relaunch, `HostApplicationDelegate` restores the active hosting configuration once so paired Clients reconnect automatically and confirm the installed version.

## Client UI, auto-reconnect, and localization

- The page Care in This Mac always shows `Update Vetro on this Mac`. It works only when the Session negotiates bit 9 and has full control. At other times it is dim and gives the reason.
- `HostUpdateSheetView` has one card with the current version and the state, and one button that follows the state. It also shows sanitized release notes, progress and typed errors.
- `Install & Restart` stays disabled in view-only Sessions and when the plan ended.
- When the Host relaunches, `WorkspaceStore` enters bounded updating-and-reconnecting retries and tolerates transient `.hostUpdating` revocations. The last screen stays as a blur during this time.
- User Disconnect, app backgrounding, and Privacy Lock cancel post-update auto-reconnect immediately.
- `apps/ClientApple/Localizable.xcstrings` provides all new strings in 9 languages with zero self-build words or web URLs.

## Acceptance criteria

- Protocol 11 allocates bit 9, tags 41 to 44, and bit-9-gated `hostUpdating` revocation with direction, handshake, arbiter, and fuzz tests [criterion:HOST-UPDATE-WIRE-1].
- The Host drives Sparkle 2 headlessly under live Accessibility and non-view-only authority. It matches exact version and build, writes `HostAuditLog`, and closes cleanly before relaunch [criterion:HOST-UPDATE-DRIVER-1].
- The Client gates the update sheet on bit 9 and disables installs in view-only mode and when the plan ended. It auto-reconnects after relaunch, cancels cleanly, passes VoiceOver audit, and ships 9-language safe strings [criterion:HOST-UPDATE-CLIENT-1].
- Given a stop of the direct server or of the tunnel server, then its port is free when the stop returns. This also holds during a start and for two stops at the same time. A listener that never reports its end holds the stop only for the limit. A start never hangs because of a stop or of a cancelled task [criterion:HOST-UPDATE-PORT-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| HOST-UPDATE-WIRE-1 | `proto-host-update-bit9` | `Tests/CoreProtocolTests/HostRemoteUpdateProtocolTests.swift` | "ProtocolFeatureSet allocates bit 9 for hostRemoteUpdate inside v1Baseline" |
| HOST-UPDATE-WIRE-1 | `wire-host-update-tags` | `Tests/CoreProtocolTests/HostRemoteUpdateProtocolTests.swift` | "ControlMessage tags 41 to 44 round-trip across every state and reason" |
| HOST-UPDATE-WIRE-1 | `session-host-update-gate` | `Tests/CoreProtocolTests/HostRemoteUpdateProtocolTests.swift` | "SessionStateMachine gates tags 41 to 44 on direction, hello/welcome, and negotiated bit 9" |
| HOST-UPDATE-WIRE-1 | `arbiter-host-update-gate` | `Tests/NetworkAdaptersTests/HostRemoteUpdateArbiterTests.swift` | "Arbiter authorizes host update only when active, negotiated bit 9, and input enabled" |
| HOST-UPDATE-DRIVER-1 | `host-remote-update-flow` | `apps/HostMacTests/HostRemoteUpdateTests.swift` | "Authorized check, exact version install, progress, audit log, and hostUpdating relaunch teardown" |
| HOST-UPDATE-DRIVER-1 | `host-remote-update-guards` | `apps/HostMacTests/HostRemoteUpdateTests.swift` | "Install rejects version mismatch, view-only, live Accessibility loss, admin auth, and self-built Host" |
| HOST-UPDATE-CLIENT-1 | `client-host-update-sheet` | `apps/ClientAppleTests/ClientHostUpdateTests.swift` | "Update sheet drives check, install, progress, cancel, view-only guards, and typed copy" |
| HOST-UPDATE-CLIENT-1 | `client-host-update-reconnect` | `apps/ClientAppleTests/ClientHostUpdateTests.swift` | "Host relaunch enters post-update auto-reconnect, survives transient hostUpdating revoke, and reconnects" |
| HOST-UPDATE-CLIENT-1 | `mac-update-version` | `apps/ClientAppleTests/ClientHostUpdateTests.swift` | "A build number shows only between two builds of one version" |
| HOST-UPDATE-PORT-1 | `host-port-free` | `Tests/NetworkAdaptersTests/HostListenerLifecycleTests.swift` | "Each stop returns only when its port is free" |
| HOST-UPDATE-PORT-1 | `host-port-start` | `Tests/NetworkAdaptersTests/HostListenerLifecycleTests.swift` | "A stop during a start frees the port" |
| HOST-UPDATE-PORT-1 | `host-port-limit` | `Tests/NetworkAdaptersTests/HostListenerLifecycleTests.swift` | "A listener that never reports its end holds a stop only for the limit" |
| HOST-UPDATE-PORT-1 | `host-port-each` | `Tests/NetworkAdaptersTests/HostListenerLifecycleTests.swift` | "A wait for the ports ends only after each listener ended" |
| HOST-UPDATE-PORT-1 | `host-port-race` | `Tests/NetworkAdaptersTests/HostListenerLifecycleTests.swift` | "A start never hangs when a stop comes at the same time" |
| HOST-UPDATE-PORT-1 | `host-port-cancelled-start` | `Tests/NetworkAdaptersTests/HostListenerLifecycleTests.swift` | "A cancelled task starts no listener and does not hang" |

## Formal model

- `formal/HostRemoteUpdate.tla` and `formal/HostRemoteUpdate.cfg` model the Host authority gate, commit-before-staging safety, disconnected committed prep, and all three verification stages. They also model failed-handoff recovery, admin-auth safety, revocation compatibility, and reconnect cancellation.
- Nine negative controls test these invariants. They drop the install guard, stage without commit, drop Sparkle download checks, and drop staged app checks. They also block Sessions after disconnected failure, leave hosting off after recovery, and emit `hostUpdating` without bit 9. The last two skip idle reset after admin-auth denial and keep reconnect active after lock.
