# B21/S3 Clean Mac Contract

This document gives the rules of Clean Mac: a person frees disk space on the Mac from the phone.
`docs/reference/b14-s2-care-contract.md` holds the preview, the confirmation, View-Only and the audit log.

## Size of a folder

- `CareFiles` opens the folder one time and reads each child relative to that open folder (`apps/HostMac/Care/CareFiles+Size.swift`).
- Each deeper folder opens with no link in its path. It must have the same device and inode as at the first look.
- A link adds no bytes. A folder that changed during the walk marks the size as partial.

## Acceptance criteria

- Given a folder that becomes a link during the walk, then the size adds no byte of the target [criterion:CLEAN-SIZE-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| CLEAN-SIZE-1 | `care-size-descriptor` | `apps/HostMacTests/CareDirectorySizeTests.swift` |
