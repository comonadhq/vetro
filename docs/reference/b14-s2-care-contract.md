# B14/S2 Host Cleanup, App Uninstall, Care Policy, and Audit Log Contract

This document gives the facts of the B14/S2 code, each with its file.
It maps the acceptance criteria of B14/S2 to automated controls and the TLA+ model.
The plan in `docs/plans/vetro-v1/B14.md` records the decisions of this change.
This session raises `ControlMessage.currentProtocolVersion` from 9 to 10 (`docs/adr/0011-protocol-versions-for-v1-features.md`).

## Protocol v10 care wire messages

- `ControlMessage.currentProtocolVersion` is 10, and `hello` or `welcome` at version 9 fails with `unsupportedProtocolVersion(9)` (`Sources/CoreProtocol/ControlMessage.swift`).
- `CareControlTypes.swift` defines the wire types for app lists, cleanup and uninstall previews, denial reasons, and action results (`Sources/CoreProtocol/CareControlTypes.swift`).
- `ControlMessage+CareCodec.swift` encodes and decodes tags 33 to 39 and enforces the 60 KiB (`61440` byte) care payload cap (`Sources/CoreProtocol/ControlMessage+CareCodec.swift`).
- `SessionStateMachine` accepts care asks, confirms, and cancels only from a Client after negotiation. It accepts lists, previews, and results only from a Host (`Sources/CoreProtocol/SessionStateMachine.swift`).
- `CareControlFuzz` fuzzes tags 33 to 39 inside `VetroFuzz` for previews and app lists (`Sources/VetroFuzz/CareControlFuzz.swift`, `Sources/VetroFuzz/VetroFuzzCLI.swift`).

## Host audit log

- `HostAuditLog` appends one JSON Lines entry for each care attempt in Application Support (`apps/HostMac/Care/HostAuditLog.swift`).
- Each entry records timestamp, device name, peer key fingerprint, action, target paths or denial reason, removed count, freed bytes, and result status.
- `HostAuditLog` never writes file contents or passwords.
- When the active log reaches 1 MB, `HostAuditLog` rotates it atomically to `care-audit.1.jsonl` and opens a fresh file. It refuses mutations when the audit log is not writable.

## Pure care policy and preview ledger

- `CarePolicy.careVerdict` and top-level `careVerdict` evaluate each cleanup or uninstall candidate as a pure function with zero I/O (`apps/HostMac/Care/CarePolicy.swift`).
- Cleanup allows only regular files under `~/Library/Caches` and `~/Library/Logs`.
- Cleanup denies Documents, Desktop, Pictures, Movies, iCloud Drive, app containers, `com.apple` paths, the audit log directory, and symbolic links or symlink ancestors.
- Uninstall allows only closed third-party `.app` bundles with a valid `Info.plist` under verified `/Applications` or `~/Applications` roots.
- Uninstall denies `/System`, Apple `com.apple` bundles, restricted bundles, Vetro Host, open apps, non-bundles, symlinks, and unwritable bundles.
- `CarePreviewLedger` stores only the newest `CarePreview` for the active Session and rejects stale or cross-Session preview IDs.

## Host cleanup and uninstall execution

- `CareFiles` opens every path component with `O_NOFOLLOW`, verifies filesystem identities, unlinks relative to the parent descriptor, and trashes verified bundles (`apps/HostMac/Care/CareFiles.swift`, `apps/HostMac/Care/CareFilePorts.swift`).
- `HostCleanup` streams entries under a 5-second wall-clock cap and a 60 KiB wire cap, and removes 0 files during preview (`apps/HostMac/Care/HostCleanup.swift`, `apps/HostMac/State/HostSessionController+Cleanup.swift`).
- On confirm, `HostCleanup` re-checks policy and file identity under the revocable confirm gate, removes only listed entries of the newest preview, and reports skipped paths.
- `HostUninstall` lists installed apps under one 5-second and 60 KiB cap and previews one bundle with kept-data labels and partial-size state (`apps/HostMac/Care/HostUninstall.swift`, `apps/HostMac/Care/HostUninstall+Scanning.swift`, `apps/HostMac/State/HostSessionController+Uninstall.swift`).
- On confirm, `HostUninstall` re-checks open-app state, bundle identity, and policy, moves only that bundle to the Trash, and records 0 freed bytes.
- `HostSessionController+Care` refuses care actions in view-only, forced view-only, and pre-handshake states (`Sources/NetworkAdapters/PreNegotiationCareRejection.swift`, `apps/HostMac/State/HostSessionController+Care.swift`).
- It clears pending previews and bumps the confirm generation on Session end or view-only switch, and writes 1 audit log entry for each attempt.

## Client care sheets and Host App Management row

- `DeckBarView` shows `Clear Caches` and `Remove App` under More only when `canControlHostCare` is true (`apps/ClientApple/State/WorkspaceStore+Care.swift`, `apps/ClientApple/UI/Deck/DeckBarView.swift`).
- It hides both actions when input is off or access is `readOnlyDueToTierLimit`.
- `CleanupSheetView` shows each file path, size, total, and skipped path before approval. It replaces older previews and sends the newest preview ID (`apps/ClientApple/UI/Care/CleanupSheetView.swift`).
- `RemoveAppSheetView` lists apps with denial reasons, previews one bundle with the kept-data notice, and sends confirm or cancel with that preview ID (`apps/ClientApple/UI/Care/RemoveAppSheetView.swift`).
- `PermissionsPane` adds an optional `App Management` row with an `Open Privacy & Security` button (`apps/HostMac/UI/Settings/PermissionsPane.swift`). `README.md`, `SECURITY.md`, and `apps/website/src/lib/guides.ts` name App Management.

## Acceptance criteria

- Protocol v10 tags 33 to 39 round-trip and reject malformed or over-60-KiB payloads. `SessionStateMachine` enforces direction, negotiation, and version 10. `VetroFuzz` fuzzes previews and app lists. This criterion tracks B14 `WIRE-2` [criterion:WIRE-CARE-1].
- `HostAuditLog` writes JSON Lines entries for each attempt, stores 0 file bytes, and rotates at 1 MB with 1 backup file [criterion:AUDIT-1].
- `careVerdict` passes only regular files under `~/Library/Caches` and `~/Library/Logs`. It denies documents, containers, `com.apple` paths, the audit log, symlinks, `/System`, restricted bundles, Vetro Host, and open apps [criterion:CARE-1].
- Cleanup preview removes 0 files and lists paths, sizes, totals, and skipped entries. Confirm of the newest preview removes only those paths. Stale confirms, cancels, and view-only calls remove 0 files and write 1 audit entry. Client More hides cleanup when input is off or tier-limited [criterion:CLEAN-1].
- Uninstall preview names the app, path, size, and kept user data. Confirm moves only that bundle to the Trash. Stale confirms, wrong apps, D11 refusals, and view-only calls move 0 files and write 1 audit entry. Host Permissions and docs name App Management [criterion:UNINSTALL-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| WIRE-CARE-1 | `wire-b14-s2-v10` | `Tests/CoreProtocolTests/CareControlCodecTests.swift` | "Protocol v10 tags 33 to 39 round-trip and reject malformed or over-cap payloads" |
| WIRE-CARE-1 | `vd-proto-version` | `Tests/CoreProtocolTests/SessionStateMachineTests.swift` | "Unsupported protocol version is rejected on hello and welcome" |
| AUDIT-1 | `host-audit-log` | `apps/HostMacTests/HostAuditLogTests.swift` | "Audit log records metadata as JSON Lines with zero file bytes" |
| CARE-1 | `care-policy-allowlist` | `apps/HostMacTests/CarePolicyTests.swift` | "Care policy allows regular files in Caches/Logs and denies protected paths" |
| CLEAN-1 | `host-cleanup-lifecycle` | `apps/HostMacTests/HostCleanupTests.swift` | "Cleanup preview removes 0 files and confirm removes newest preview" |
| CLEAN-1 | `client-care-sheets` | `apps/ClientAppleTests/ClientCareTests.swift` | "More hides Clear Caches and Remove App when input is off or tier-limited" |
| UNINSTALL-1 | `host-uninstall-lifecycle` | `apps/HostMacTests/HostUninstallTests.swift` | "Uninstall previews one bundle, trashes only it, and keeps user data" |
| UNINSTALL-1 | `client-care-sheets` | `apps/ClientAppleTests/ClientCareTests.swift` | "More hides Clear Caches and Remove App when input is off or tier-limited" |

## Formal model

- `formal/HostCareSafety.tla` and `formal/HostCareSafety.cfg` model Session negotiation, view-only preview clearing, revocable confirm generations, policy changes, previews, confirms, cancels, and refusals.
- TLC passes `TypeOK`, `ConfirmRemovesOnlyNewestPreview`, and `RefusalRemovesNothing` with 1 worker across 61,824 distinct states and 415,161 generated states.
- The negative control mutates `ConfirmStalePreview` in `formal/HostCareSafety.tla` to add `olderPreviewEntries` to `removed`, and TLC fails on `Error: Invariant ConfirmRemovesOnlyNewestPreview is violated.`
- Additional scratch checks mutate `RefuseViewOnlyCare`, revoked confirm commits, and view-only preview retention, and TLC catches each violation.
