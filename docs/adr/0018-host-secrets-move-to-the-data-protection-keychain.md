# 0018. The Host moves its secrets to the Data Protection Keychain and keeps no old copy

Status: Proposed
Date: 2026-12-25
Ticket: #142
Supersedes: none
Amends: none

## Context

The Host saves 8 records in the login Keychain. `docs/reference/host-keychain-contract.md` lists them.

- The login Keychain is a file. On a default Mac it opens at login and stays open while the screen is locked. macOS ignores the access class of a record in it.
- The Data Protection Keychain enforces the access class and the rule that a record stays on this device. An app needs an entitlement and a profile for it.
- A Host with the rule of the contract reads the login Keychain only. A Host with no entitlement cannot see a record in the other Keychain. It knows a moved record only by the marker that the contract gives.
- The move ships after v1.0. No v1.0 function needs it, and it changes each secret of the Host.

The owner decides D1 and D2 before anybody builds the move.

## Decisions

### D1. The Host can read all 8 records after the first unlock of the Mac

Each record gets `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`. An update can start the Host again on a locked Mac, and the Host then needs each record to answer a phone.

- **Risk.** A program of the same person can ask macOS for the records while the screen is locked. This is the same as today, because the login Keychain stays open. It is weaker than the text of `#142`, which asks for `WhenUnlocked`.
- **The other choice.** Only the devices, the revoke marks and the unlock password stay readable. The Host then has no key after an update on a locked Mac. The phone cannot reach that Mac until a person unlocks it at the Mac.

### D2. The Host replaces the old copy with a marker after it compares the new copy

The Host copies a record, reads it from the new Keychain, compares it and records the result. Only then it replaces the old copy with the marker of `docs/reference/host-keychain-contract.md`. A delete with no marker is not permitted, because an earlier Host then makes a new key.

- **Risk.** Nobody can undo this step. An earlier Host then does not start sharing. A Host with the rule of today says that a newer Vetro saved the records. A Host from before that rule says that it cannot read its key.
- **The other choice.** Both copies stay. An earlier Host then starts, but its list of devices is old. A phone that the owner removed after the move can then connect again.

### D3. The revoke marks move before the devices, and a stop at any step continues

The order is the revoke marks, the devices, the key of the Host and then the other records. After a stop, the Host reads both Keychains again. The new copy wins only after a recorded compare.

### D4. Only a Host with a profile moves its records

A Host with no profile stays on the login Keychain, so a self-built Host works as before. When a Host with a profile gets `errSecMissingEntitlement`, it reports the error and does not go back to the login Keychain.

## Domain and effects

Terms. Host, Client, Pairing

None. No code uses this decision before the owner answers. The session that builds the move adds the aggregate and its laws.

## Consequences

- macOS enforces that the records stay on this Mac.
- A return to an earlier version needs an update to the newer version before a phone can connect again. No device must pair again.
- The owner cannot open the records in Keychain Access any more.
- `#142` and ADR 0013 D2 need the access class of D1.
- Nobody measured yet which access classes a signed Host can read on a locked Mac. A test Mac must show it before the release.

## Alternatives considered

- Move the records before v1.0. Rejected because a fault then looks like a lost Pairing in the first release.
- Keep the login Keychain. Rejected because macOS ignores the access class there. A copy of the file holds each secret for a person who knows the login password.
- Ask the person before the move. Rejected because the person cannot judge this question, and each answer except yes keeps the weaker state.
