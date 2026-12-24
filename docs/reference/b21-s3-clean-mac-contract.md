# B21/S3 Clean Mac Contract

This document gives the rules of Clean Mac: a person frees disk space on the Mac from the phone.
`docs/reference/b14-s2-care-contract.md` holds the preview, the confirmation, View-Only and the audit log.

## Size of a folder

- `CareFiles` opens the folder one time and reads each child relative to that open folder (`apps/HostMac/Care/CareFiles+Size.swift`).
- Each deeper folder opens with no link in its path. It must have the same device and inode as at the first look.
- A link adds no bytes. A folder that changed during the walk marks the size as partial.

## Age of a preview

- `CarePreviewLedger` keeps the time of the newest preview (`apps/HostMac/Care/CarePolicy.swift`). A preview lives 10 minutes on a clock that a person cannot change.
- A later confirmation gets the answer for an old preview, removes nothing and writes one audit entry. A cancel works at each age.

## Messages

- ADR 0011 gives bit 16 and tags 60 and 61. `CleanupMessage` and `OpenAppsMessage` hold the kinds (`Sources/CoreProtocol/CleanupGroups.swift`, `Sources/CoreProtocol/OpenApps.swift`).
- One message holds one group, with at most 500 items and 60 KiB. The rest is a count and a size, and the Mac never removes it.
- `CleanupGroupKind.appsMakeItAgain` names the groups that can be on at the start. `CleanupGroupKind.ending` says if the Mac deletes a group or moves it to the Trash.

## Acceptance criteria

- Given a folder that becomes a link during the walk, then the size adds no byte of the target [criterion:CLEAN-SIZE-1].
- Given a preview that is 10 minutes old, when the phone confirms it, then the Mac refuses and removes nothing [criterion:CLEAN-AGE-1].
- Given a new scan, then only caches and logs, build data and package caches can be on at the start [criterion:CLEAN-DEFAULT-1].
- Given the messages, then each one keeps its bytes, its limits, its direction and bit 16 [criterion:CLEAN-WIRE-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| CLEAN-SIZE-1 | `care-size-descriptor` | `apps/HostMacTests/CareDirectorySizeTests.swift` |
| CLEAN-AGE-1 | `care-preview-age` | `apps/HostMacTests/HostUninstallPreviewAgeTests.swift` |
| CLEAN-DEFAULT-1 | `cleanup-default-groups` | `Tests/CoreProtocolTests/CleanupProtocolTests.swift` |
| CLEAN-WIRE-1 | `cleanup-wire`, `cleanup-wire-limits`, `cleanup-direction` | `Tests/CoreProtocolTests/CleanupProtocolTests.swift` |
