# B14/S2 Host Cleanup, App Uninstall, Care Policy, and Audit Log Contract

This document gives the facts of the B14/S2 code, each with its file.
`docs/reference/b21-s3-clean-mac-contract.md` replaced the flat list of cache files with groups. This document keeps the rules for app removal and the audit log.
It maps the acceptance criteria of B14/S2 to automated controls and the TLA+ model.
The plan in `docs/plans/vetro-v1/B14.md` records the decisions of this change.
This session raises `ControlMessage.currentProtocolVersion` from 9 to 10 (`docs/adr/0011-protocol-versions-for-v1-features.md`).

## Protocol v10 care wire messages

- `ControlMessage.currentProtocolVersion` is 10, and `hello` or `welcome` at version 9 fails with `unsupportedProtocolVersion(9)` (`Sources/CoreProtocol/ControlMessage.swift`).
- `CareControlTypes.swift` defines wire types for app lists, the preview of an app removal, `CarePartialSizeReason`, denial reasons, and results (`Sources/CoreProtocol/CareControlTypes.swift`).
- `ControlMessage+CareCodec.swift` encodes and decodes tags 33 to 39 and enforces the 60 KiB (`61440` byte) care payload cap (`Sources/CoreProtocol/ControlMessage+CareCodec.swift`).
- `SessionStateMachine` accepts care asks, confirms, and cancels only from a Client after negotiation. It accepts lists, previews, and results only from a Host (`Sources/CoreProtocol/SessionStateMachine.swift`).
- `CareControlFuzz` fuzzes tags 33 to 39 inside `VetroFuzz` for previews and app lists (`Sources/VetroFuzz/CareControlFuzz.swift`, `Sources/VetroFuzz/VetroFuzzCLI.swift`).

## Host audit log

- `HostAuditLog` writes metadata-only JSON Lines records in Application Support through the serial background `CareAuditWriter` (`apps/HostMac/Care/HostAuditLog.swift`, `apps/HostMac/Care/HostAuditTypes.swift`, `apps/HostMac/State/HostCareState.swift`).
- Each record stores timestamp, device name, peer key fingerprint, action, target paths or denial reason, removed count, freed bytes, and result status.
- `HostAuditLog` never writes file contents or passwords. It opens files with `O_NONBLOCK` and `O_NOFOLLOW` and examines them as regular files.
- Before rotation or append, `HostAuditLog` repairs any incomplete trailing JSON line with `ftruncate` and `fsync`. It rolls back partial writes on error.
- The log in `care-audit` keeps each removal, each Quit, each update and each lock at the end of a Session. Lines about no change go to `care-audit/requests`. These are refusals, cancels, lists, scans, previews and a Session end that locks nothing. So a phone in View-Only cannot push the record of a removal out (`apps/HostMac/State/HostCareState.swift`).
- Cancels and pre-reservation refusals write 1 entry.
- Lists, previews, and confirmed mutations reserve a durable `fsync` `"started"` entry first and return a Host-issued `CareAuditReservationToken`. The reservation holds headroom for skipped denials and JSON-encoded recovery paths, and blocks rotation while pending.
- A post-reservation refusal or transport failure consumes the token, writes the final outcome (`"refused_*"` or `"failed"`), and removes nothing.
- If rotation or reservation fails, the Host refuses the operation and sends `.failed`. If the final append fails later, the Host releases the token, sets `lastError`, and keeps the `"started"` record on disk. Confirmed mutations also return `.failed`.
- When a write exceeds 1 MB, `HostAuditLog` examines the backup path and rotates atomically to `care-audit.1.jsonl`.

## Pure care policy and preview ledger

- `CarePolicy.uninstallVerdict` evaluates each uninstall candidate as a pure function with zero I/O (`apps/HostMac/Care/CarePolicy.swift`).
- Uninstall allows only closed third-party `.app` bundles with a non-empty name under `/Applications` or `~/Applications`. Each bundle must have a valid `Info.plist` and a regular executable basename in `Contents/MacOS` with zero slash or NUL bytes.
- Uninstall denies `/System`, Apple `com.apple` bundles, restricted bundles, Vetro for Mac, open apps, non-bundles, symlinks, and unwritable bundles.
- A bundle that belongs to `root` is unwritable. Most apps from the App Store and many apps from an installer package are of this kind. Vetro asks for no administrator password, so it cannot remove them.
- An app that belongs to the person can be unwritable too, and the Host sends the same reason for both. So the row on the phone tells the person to move the app to the Trash on the Mac. It adds that macOS can ask for an administrator password.
- An app is also open when a program inside its bundle runs, or when the Mac cannot read its programs. The Mac reads them one time for each list, each preview and each confirm (`apps/HostMac/Care/CareFilePorts.swift`).
- `CarePreviewLedger` stores the newest `CarePreview` of each page, Free Up Space and Remove App, for the active Session. It validates the preview ID, the Session ID and the kind on confirm and cancel. A confirm also needs a preview that is younger than 10 minutes.

## Host uninstall execution

- `CareFiles` and `CareFiles+Lookup` split paths on slash bytes and inspect attributes relative to the verified root descriptor with `O_NOFOLLOW` (`apps/HostMac/Care/CareFiles.swift`, `apps/HostMac/Care/CareFiles+Lookup.swift`, `apps/HostMac/Care/CareFilePorts.swift`).
- `CareFiles` clears `errno` before `readdir`, propagates read errors into `CarePartialSizeReason`, and reads `Info.plist` with `O_NONBLOCK` under the scan deadline, reporting metadata timeouts as `walkTimedOut`.
- `CareFiles+Staging` opens nested app parent folders from the verified root descriptor and stages targets in a private `0700` directory (`apps/HostMac/Care/CareFiles+Staging.swift`).
- Before `unlinkat` and every Trash `renameatx_np` attempt, including collision retries, it checks that parent and staging descriptors remain inside the allowed root. It walks the home or source-volume Trash directory without symlinks, captures the Trash path before the rename, and keeps collision names bounded with `.app`. On rollback collision, it moves the item to a bounded visible `vetro-recovered-*` name and audits that path.
- On confirm, the Host captures a revocable `CareConfirmGrant` when it consumes the preview (`apps/HostMac/State/HostCareState.swift`, `apps/HostMac/State/HostSessionController+Care.swift`).
- The Host then reserves the `"started"` audit entry and re-checks the policy and the staged identity.
- A removal starts only on an open Mac. A locked Mac refuses the list, the preview and the confirm, and the phone names the lock. A removal that runs goes on when the Mac locks itself.
- `HostUninstall` requires a matching Applications root before it reads candidate paths (`apps/HostMac/Care/HostUninstall+Scanning.swift`, `apps/HostMac/Care/HostUninstall.swift`).
- It lists apps under one 5-second and 60 KiB cap, and previews one bundle with kept-data labels and `CarePartialSizeReason` (`apps/HostMac/State/HostSessionController+Uninstall.swift`).
- On confirm, `HostUninstall` re-checks open-app state, staged bundle identity, metadata, and policy, moves only that bundle to the Trash, and records 0 freed bytes.
- `HostSessionController+Care` refuses care actions in view-only, forced view-only, and pre-handshake states. It holds the `HostCareAuthorityGate` lock across the grant test and each QUIC or WebSocket `NWConnection.send` submit. If a Session loses authority after encryption, `terminateSession` closes active and displaced Sessions so reconnect rollback cannot restore a skipped nonce. It preserves revocation reasons and genuine transport failures across Session teardown. Each refusal echoes the action of the request (`Sources/NetworkAdapters/PreNegotiationCareRejection.swift`, `Sources/NetworkAdapters/HostSessionArbiter+ControlWriter.swift`, `Sources/NetworkAdapters/HostSessionArbiter+Termination.swift`, `Sources/NetworkAdapters/QuicFraming.swift`, `Sources/NetworkAdapters/LoopbackWebSocketStream.swift`, `apps/HostMac/State/HostCareState.swift`, `apps/HostMac/State/HostSessionController+Care.swift`).
- It clears pending previews and bumps the confirm generation on Session end or view-only switch.

## Client care sheets and Host App Management row

- `MacPanelView` keeps `Free Up Space` and `Remove App` in their place. They are dim with a reason when `canControlHostCare` is false (`apps/ClientApple/State/WorkspaceStore+Care.swift`, `apps/ClientApple/UI/Deck/MacPanelView.swift`).
- `WorkspaceStore+Care` requires `canControlHostCare` on incoming lists, previews, and results. It binds Cancel to the displayed preview ID.
- Both care requests and cancels use the care queue with generation checks. Repeated `closeCareSheet` calls leave a pending queued cancel intact (`apps/ClientApple/State/WorkspaceStore+Outbound.swift`).
- `RemoveAppSheetView` lists apps with denial reasons and previews one bundle with the kept-data notice (`apps/ClientApple/UI/Care/RemoveAppSheetView.swift`).
- It shows partial-size causes and send errors beside the preview, and sends confirm or cancel with that preview ID.
- `PermissionsPane` has an `App Management` row below Optional, with an `Open Settings` button (`apps/HostMac/UI/Settings/PermissionsPane.swift`). `README.md`, `SECURITY.md`, and `apps/website/src/lib/guides.ts` name App Management.

## Acceptance criteria

- Protocol v10 tags 33 to 39 round-trip and reject malformed or over-60-KiB payloads. `SessionStateMachine` enforces direction, negotiation, and version 10. `VetroFuzz` fuzzes previews and app lists. This criterion tracks B14 `WIRE-2` [criterion:WIRE-CARE-1].
- `HostAuditLog` writes JSON Lines entries for each attempt, stores 0 file bytes, and rotates at 1 MB with 1 backup file [criterion:AUDIT-1].
- `uninstallVerdict` passes only closed third-party app bundles in an Applications folder. It denies `/System`, restricted bundles, Vetro for Mac, open apps, apps with a program that runs, and symlinks [criterion:CARE-1].
- Uninstall preview names the app, path, size, and kept user data. Confirm moves only that bundle to the Trash. Stale confirms, wrong apps, D11 refusals, and view-only calls move 0 files and write 1 audit entry. Host Permissions and docs name App Management [criterion:UNINSTALL-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| WIRE-CARE-1 | `wire-b14-s2-v10` | `Tests/CoreProtocolTests/CareControlCodecTests.swift` | "Protocol v10 tags 33 to 39 round-trip and reject malformed or over-cap payloads" |
| WIRE-CARE-1 | `vd-proto-version` | `Tests/CoreProtocolTests/SessionStateMachineTests.swift` | "Unsupported protocol version is rejected on hello and welcome" |
| AUDIT-1 | `host-audit-log` | `apps/HostMacTests/HostAuditLogTests.swift` | "Audit log records metadata as JSON Lines with zero file bytes" |
| CARE-1 | `care-policy-uninstall` | `apps/HostMacTests/CarePolicyTests.swift` | "Uninstall policy refuses Vetro, open, system and linked bundles" |
| CARE-1 | `uninstall-helper-runs`, `care-running-programs` | `apps/HostMacTests/HostUninstallWaitingTests.swift` | "An app stays while a program inside it runs" |
| UNINSTALL-1 | `host-uninstall-lifecycle` | `apps/HostMacTests/HostUninstallTests.swift` | "Uninstall previews one bundle, trashes only it, and keeps user data" |
| UNINSTALL-1 | `uninstall-locked-start` | `apps/HostMacTests/HostUninstallLockedMacTests.swift` | "A locked Mac starts no removal of an app until the unlock" |
| UNINSTALL-1 | `uninstall-waiting-locked` | `apps/HostMacTests/HostUninstallWaitingTests.swift` | "A request that waits does not start on a Mac that locked itself" |
| UNINSTALL-1 | `uninstall-locked-running` | `apps/HostMacTests/HostUninstallLockedMacTests.swift` | "A removal that runs goes on when the Mac locks itself" |
| UNINSTALL-1 | `client-remove-mac-locked` | `apps/ClientAppleTests/ClientCareTests.swift` | "When the Mac is locked, Remove App says why the app stays" |
| UNINSTALL-1 | `problem-administrator-app` | `apps/ClientAppleTests/ProblemTextTests.swift` | "An app that Vetro cannot remove says what to do and promises no cause" |
| UNINSTALL-1 | `client-care-sheets` | `apps/ClientAppleTests/ClientCareTests.swift` | "Free Up Space and Remove App send nothing when input is off or the plan ended" |

## Formal model

- `formal/HostCareSafety.tla` and `formal/HostCareSafety.cfg` model Session negotiation, view-only preview reset, revocable confirm generations, policy changes, previews, confirms, cancels, and refusals.
- `Next` computes `prevStepAllowed` from pre-state preview, policy, and grant variables independently of `removed'`.
- TLC passes `TypeOK`, `ConfirmRemovesOnlyNewestPreview`, and `RefusalRemovesNothing` with 1 worker across 65,308 distinct states and 441,451 generated states.
- The manifest negative control removes generation and revocation guards from `CommitInFlightConfirm`. TLC then fails on `Error: Invariant ConfirmRemovesOnlyNewestPreview is violated.`
- `scripts/verify-host-care-tla-negatives.sh` verifies 5 negative controls against `ConfirmRemovesOnlyNewestPreview`: policy ignore, older preview removal, revocation bypass, stale confirm mutation, and view-only refusal mutation.
