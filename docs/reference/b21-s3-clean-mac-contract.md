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

## Acceptance criteria

- Given a folder that becomes a link during the walk, then the size adds no byte of the target [criterion:CLEAN-SIZE-1].
- Given a preview that is 10 minutes old, when the phone confirms it, then the Mac refuses and removes nothing [criterion:CLEAN-AGE-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| CLEAN-SIZE-1 | `care-size-descriptor` | `apps/HostMacTests/CareDirectorySizeTests.swift` |
| CLEAN-AGE-1 | `care-preview-age` | `apps/HostMacTests/HostUninstallPreviewAgeTests.swift` |
