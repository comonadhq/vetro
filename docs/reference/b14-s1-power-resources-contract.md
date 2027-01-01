# B14/S1 Host Keep-Awake, Lock, Sleep, Resources, and Typed Revoke Contract

This document gives the facts of the B14/S1 code, each with its file.
It maps the acceptance criteria of B14/S1 to automated controls and the TLA+ model.
The plan in `docs/plans/vetro-v1/B14.md` records the decisions of this change.
This session raises `ControlMessage.currentProtocolVersion` from 8 to 9 (`docs/adr/0011-protocol-versions-for-v1-features.md`).

## Host Session Hold

- `HostSessionHold` keys system and display idle-sleep assertions to the active `sessionID` (`apps/HostMac/Power/HostSessionHold.swift`).
- `IOKitPowerAssertionPort` creates `kIOPMAssertionTypePreventUserIdleSystemSleep` and `kIOPMAssertionTypePreventUserIdleDisplaySleep` assertions in live `VetroHost` runs (`apps/HostMac/Power/HostSessionHold.swift`).
- `HostSessionController+Session` acquires the hold after `hello` negotiation succeeds, including in view-only and forced view-only Sessions (`apps/HostMac/State/HostSessionController+Session.swift`).
- Disconnect, peer revocation, same-key preemption, sleep, and Stop Hosting release every hold through `clearActiveSessionState` and `releaseSessionHold` (`apps/HostMac/State/HostSessionController.swift`, `apps/HostMac/State/HostSessionController+Power.swift`).
- `HostSessionHold.deinit` releases all remaining assertion handles so teardown leaves 0 assertions.

## Protocol v9 wire messages and typed revoke reasons

- `ControlMessage.currentProtocolVersion` is 9, and `hello` or `welcome` at version 8 fails with `unsupportedProtocolVersion(8)` (`Sources/CoreProtocol/ControlMessage.swift`).
- `PowerAndResourcesTypes.swift` defines `RevokeSessionReason` (`1` to `7`), `PowerActionKind`, `PowerActionStatus`, `PowerActionResult`, `HostBatteryState`, and `HostResourceSnapshot` (`Sources/CoreProtocol/PowerAndResourcesTypes.swift`).
- Tag 10 `revokeSession(reason:)` carries a 1-byte `RevokeSessionReason` code with 0 free text (`Sources/CoreProtocol/ControlMessage.swift`).
- Tags 28 to 32 encode `lockMac`, `sleepMac`, `powerActionResult`, `setResourceWatch`, and `resourceSnapshot` (`Sources/CoreProtocol/ControlMessage+PowerResourcesCodec.swift`).
- `SessionStateMachine` enforces Host or Client direction and negotiation state for tags 28 to 32 (`Sources/CoreProtocol/SessionStateMachine.swift`).
- `PowerResourcesFuzz` fuzzes tags 10 and 28 to 32 inside `VetroFuzz` (`Sources/VetroFuzz/PowerResourcesFuzz.swift`).

## Host lock, sleep, and resource sampler

- `SystemHostPowerControlPort` calls `SACLockScreenImmediate` through a runtime `dlopen` and `dlsym` shim with `Control-Command-Q` fallback. The fallback presses the key that has Q on the layout of the Mac. It reads `CGSSessionScreenIsLocked` and sleeps with `IOPMSleepSystem` (`apps/HostMac/Power/HostPowerControl.swift`).
- `HostSessionController+Power` refuses lock and sleep in view-only, in forced view-only, and before negotiation with 0 power port calls (`apps/HostMac/State/HostSessionController+Power.swift`).
- An allowed lock calls the port 1 time, waits until the screen reads locked, releases only the display hold, and sends `.done`.
- An allowed sleep locks the Mac first and waits until the screen reads locked (`docs/reference/b22-s2-session-end-contract.md`). It rechecks Session ownership and permissions, releases all holds, and calls `sleepSystem`. When macOS accepts sleep, the Host sends `.done` and ends the Session with `.hostSleeping`. When macOS rejects sleep, the Host restores the Session Hold and returns `.failed`.
- `HostResourceCalculator` computes `availableBytes` from free, inactive, speculative, and purgeable pages and clamps CPU permille to `0...1000` (`apps/HostMac/Power/HostResourceSampler.swift`).
- `SystemHostResourceSampler` subtracts `speculative_count` from Mach `free_count` to avoid counting speculative pages twice, and reads root volume free space, uptime, and optional internal battery charge (`apps/HostMac/Power/HostResourceSampler.swift`).
- `HostSessionController+Resources` sends one snapshot on watch start and every 2 seconds while active, also in view-only. It sends 0 snapshots after unwatch or Session end (`apps/HostMac/State/HostSessionController+Resources.swift`).

## Client power actions, sleep no-redial, and Mac Resources sheet

- `MacPanelView` shows `Mac Resources` in every connected Session. `Lock Mac` and `Sleep Mac` stay in their place. They are dim with a reason when `canControlHostPower` is false (`apps/ClientApple/State/WorkspaceStore+Power.swift`, `apps/ClientApple/UI/Deck/MacPanelView.swift`).
- `WorkspaceRootView` shows a confirmation dialog before it sends `sleepMac`, and clears power notices on Dismiss or Session end (`apps/ClientApple/UI/WorkspaceRootView.swift`, `apps/ClientApple/UI/WorkspaceRootView+Workspace.swift`).
- `WorkspaceStore+Power`, `WorkspaceStore+Failover`, and `WorkspaceStore+Session` stop automatic failover with 0 redials from sleep confirmation until a matching failure or refusal (`apps/ClientApple/State/WorkspaceStore+Power.swift`, `apps/ClientApple/State/WorkspaceStore+Failover.swift`, `apps/ClientApple/State/WorkspaceStore+Session.swift`).
- `SessionEnd.init(_:)` maps each `RevokeSessionReason` to its text on the Client (`apps/ClientApple/State/SessionEnd.swift`). `docs/reference/session-end-contract.md` holds the rules.
- `ResourceSheetView` and `WorkspaceStore+Resources` send `setResourceWatch(enabled: true)` on open, display 5 desktop counters or 6 laptop counters with battery, and send `setResourceWatch(enabled: false)` on close (`apps/ClientApple/UI/ResourceSheetView.swift`, `apps/ClientApple/State/WorkspaceStore+Resources.swift`).

## Acceptance criteria

- An active Session holds system and display idle-sleep assertions, also in view-only. Disconnect, revoke, Stop Hosting, and preemption leave the old Session with 0 assertions. A new Session holds 1, and a pre-handshake peer holds 0. After a lock and an unlock, an open Session holds the display again [criterion:HOLD-1].
- Protocol v9 tags 28 to 32 round-trip and reject short, extra, or invalid payloads. `SessionStateMachine` enforces peer direction, negotiation state, and version 9 on hello and welcome. This criterion tracks B14 `WIRE-1` [criterion:WIRE-POWER-1].
- Every `RevokeSessionReason` code round-trips as 2 bytes with 0 free text, rejects unknown codes, and maps to Client user copy [criterion:REVOKE-CODE-1].
- Allowed lock calls the port 1 time, releases only the display hold, and returns `.done` after the screen reads locked. Allowed sleep locks the Mac first, releases all holds, returns `.done`, ends the Session with `.hostSleeping`, and causes 0 Client failover redials. View-only, forced view-only, and pre-handshake peers cause 0 power port calls [criterion:POWER-1].
- A fixed sample of memory pages gives available bytes from free, inactive, speculative, and purgeable pages. Desktop snapshots omit battery, and view-only watch streams every 2 seconds on a test clock. Unwatch and Session end send 0 later snapshots, and the Client sheet toggles watch on and off [criterion:RES-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| HOLD-1 | `host-session-hold-lifecycle` | `apps/HostMacTests/HostSessionHoldTests.swift` | "Active Session holds system and display across view-only" |
| HOLD-1 | `power-unlock-hold` | `apps/HostMacTests/HostBiometricUnlockSurfaceTests.swift` | "An unlock in an open Session holds the display again" |
| WIRE-POWER-1 | `wire-b14-s1-v9` | `Tests/CoreProtocolTests/PowerAndResourcesProtocolTests.swift` | "Protocol v9 tags 28-32 round-trip and reject invalid bytes" |
| WIRE-POWER-1 | `vd-proto-version` | `Tests/CoreProtocolTests/SessionStateMachineTests.swift` | "Unsupported protocol version is rejected on hello and welcome" |
| REVOKE-CODE-1 | `revoke-reason-codes` | `Tests/CoreProtocolTests/PowerAndResourcesProtocolTests.swift` | "Typed revokeSession codes round-trip with 0 free text" |
| REVOKE-CODE-1 | `client-revoke-reason-copy` | `apps/ClientAppleTests/ClientPowerControlTests.swift` | "A sleep reason ends the Session with its own text" |
| POWER-1 | `host-lock-and-sleep` | `apps/HostMacTests/HostPowerControlTests.swift` | "Allowed Session locks Mac and releases display hold only" |
| POWER-1 | `host-lock-shortcut-layout` | `apps/HostMacTests/HostLockShortcutTests.swift` | "The lock shortcut presses the key for Q on a French Mac" |
| POWER-1 | `power-view-only-refused` | `apps/HostMacTests/HostPowerControlTests.swift` | "View-only and forced view-only refuse lock and sleep" |
| POWER-1 | `client-power-menu-and-sleep-no-redial` | `apps/ClientAppleTests/ClientPowerControlTests.swift` | "The last sleep result before a drop decides on a redial" |
| RES-1 | `host-resource-sampler-watch` | `apps/HostMacTests/HostResourceSnapshotTests.swift` | "View-only watch sends desktop snapshots every 2 s" |
| RES-1 | `client-resource-sheet-watch` | `apps/ClientAppleTests/ClientResourceViewTests.swift` | "Resource sheet toggles watch in view-only and updates" |

## Formal model

- `formal/HostSession.tla` and `formal/HostSession.cfg` add `sessionHold`, `SleepActive`, `StopHosting`, and the `NoHoldWithoutActiveSession` invariant.
- TLC passes `TypeOK`, `ActivePeerIsAuthorized`, `NoHoldWithoutActiveSession`, `SingleUsePairingTicket`, and `TicketEventuallyEnds` with 1 worker across 236 distinct states and 1,455 generated states.
- The negative control changes `DisconnectActive` in `formal/HostSession.tla` to leave `sessionHold` unchanged, and TLC fails on `Error: Invariant NoHoldWithoutActiveSession is violated.` in 3 states.
