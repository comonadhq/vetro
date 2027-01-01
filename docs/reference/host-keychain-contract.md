# The Host records in the Keychain

This contract gives the facts of issue #106 for the Keychain. ADR 0013 records the decision.

## Two Keychains

- macOS has the login Keychain, which is a file, and the Data Protection Keychain. Only an app with an entitlement and a profile can save in the second one.
- A query that names no Keychain searches both in an app with the entitlement. It searches only the login Keychain in an app with no entitlement.
- The Host saves 8 records: its key, the paired devices, the revoke marks, the Tailscale key, 3 records of Cloudflare and the unlock password.

## The rule

- Each query names its Keychain (`apps/HostMac/Security/SystemKeychainRecordBackend.swift`). No entitlement changes the place of a record.
- The Host reads and writes the login Keychain only. So a release with the entitlement keeps each Pairing.
- When the login Keychain has no record, the Host looks into the other Keychain. A record there gives an error and no new key. When macOS cannot tell, the Host also gives an error.
- Only an app with the entitlement sees a record in the other Keychain. So a version that moves a record leaves a marker in the login Keychain.
- A delete tries both Keychains and reports each failure.
- A write first looks for the marker below, and it never replaces the marker.

## The mark of the first key

- When the Host makes or reads its key, it sets a mark in its settings (`HostKeyMark`). The mark holds no secret.
- With the mark and no key, the Host makes no second key. A person can reset the Keychain, or a build tool can change the list of Keychains of the person.
- The status line, Devices and Pair Device then say that the key is missing. The next step is a restart. If the text stays, Start Again removes the mark after a question, and the Host makes a new key.
- The Host looks for the missing key again after 10 seconds. When the key is back, it listens again and keeps each device, with no action of a person.
- After Start Again with a new key, the Host removes the saved devices, because each of them waits for the earlier key.
- No query names the file of the login Keychain, because each call for this is deprecated.

## The marker of a moved record

- A version that moves a record replaces the old copy with one byte, `0xFF`. It also gives the record the attribute `kSecAttrGeneric` with the text `moved` (`SystemKeychainRecordBackend.movedRecordLabel`). It never only deletes the old copy.
- This release finds the marker by the attribute only, so an erase and a write never read a secret. macOS gives an attribute with no question, also to another app and with a locked Keychain. A small program with a temporary Keychain file showed this on macOS 27.3.
- This release reads the marker as "a newer version moved the record". It makes no new key and shows no empty list of devices.
- An earlier release does not know the attribute, but it refuses this byte as each kind of record. So it also makes no new key.
- An erase of a moved record fails when the Host cannot delete the moved copy. This is the case in an app with no entitlement. The marker stays, and the page says that the password is still in the Keychain.
- A retry of an erase that no person started does not run on the main thread, and the Host starts with no wait (`HostBiometricUnlockCoordinator.startAutomaticErase`).
- When the Host cannot read the old record, it does not know if this is the marker. An erase then also fails and deletes nothing in the login Keychain.
- No version moves a record yet. The marker must be in this release, because nobody can add it to this release later.

## What the person reads

- When a newer version moved the key or the devices, the status line, Remote Access, Pair Device, Devices and the Tailscale card say so. The next step is to update Vetro for Mac.
- Before the first read ends, the pages say that Vetro reads its devices. A locked Keychain can make this read slow.
- When the Host cannot read the devices for another reason, it keeps the devices that it knows. No page then says that no device is paired. Pair Device shows no code, because a pairing cannot succeed.
- The Host reads the devices again after 10 seconds, also while it listens.
- While an erase of the unlock password runs, the page says that the password is still in the Keychain.

## Order of the releases

- This rule ships before the first release with a profile. An earlier Host with the entitlement reads the other Keychain, finds nothing and makes a new key. Each paired device is then lost.
- `docs/reference/host-dmg-release.md` holds the same order for the release script.

## Limits

- A newer version can stop after the copy and before the marker. A release with no entitlement does not see this copy, so its erase leaves the copy and reports nothing. The newer version must then finish the move or delete the copy.
- After a reset of the login Keychain, a Host with no entitlement cannot know that a newer version moved the records. It then says that its key is missing. An erase in this state leaves the moved copy and reports nothing, because the marker is also gone.
- A Host that never started with the mark makes a new key after such a reset, as before. One start with this release is sufficient.
- Each release since `v1.0.0-rc.10` has the entitlement and a profile. On 28 December 2026, an update from RC9 to RC10 on a separate Mac kept its Pairing (`b18-s3-virtual-hid-probe.md`). Row A5 of `first-day-device-walk.md` does this update again.
- The tests use a simulated Keychain with the answers that macOS 27.3 gave to a small program with no entitlement.
- The move of the records to the Data Protection Keychain is issue #142. It comes after version 1.0 (`docs/roadmap.md`).

## Formal model

- `formal/HostKeychainChoice.tla` has an update with the entitlement, a newer version that moves the record, a return to a release with no entitlement and an erase.
- The model also has a reset of the login Keychain, the mark of the first key and Start Again. It has no reset after a finished move, because of the limit above.

## Acceptance criteria

- Given different data in both Keychains, when the Host reads its 8 records, then it gets the data of the login Keychain. Each query names its Keychain. A record that is only in the other Keychain, or that a newer version moved, gives an error and no new key. A missing key after the first start gives the same [criterion:HID-KEYCHAIN-1].
- Given an erase, then the Host tries both Keychains. It reports each failed delete, and each copy of a finished move that it cannot delete [criterion:HID-KEYCHAIN-2].
- Given devices that the Host cannot read, also after a newer version, then no window says that no device is paired [criterion:HID-KEYCHAIN-3].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| HID-KEYCHAIN-1 | `host-keychain-entitlement-independent`, `host-keychain-other-only`, `host-keychain-no-second-key`, `host-keychain-first-start`, `host-keychain-moved-marker`, `host-keychain-marker-unreadable` | `apps/HostMacTests/HostKeychainPartitionTests.swift` |
| HID-KEYCHAIN-2 | `host-unlock-dual-keychain-erase`, `host-erase-keeps-marker`, `host-erase-reads-no-secret`, `host-erase-off-main`, `host-erase-runs-words` | `apps/HostMacTests/HostBiometricUnlockKeychainEraseTests.swift` |
| HID-KEYCHAIN-3 | `host-newer-keychain-words`, `host-unreadable-devices-stay`, `host-moved-marks-words`, `host-unread-devices-words` | `apps/HostMacTests/HostKeychainPartitionTests.swift` |
| HID-KEYCHAIN-3 | `host-share-read-again` | `apps/HostMacTests/HostSharingTests.swift` |
| HID-KEYCHAIN-1 | `host-key-mark-no-second-key` | `apps/HostMacTests/HostKeyMarkTests.swift` |
| HID-KEYCHAIN-3 | `host-key-missing-words`, `host-key-comes-back` | `apps/HostMacTests/HostKeyMarkTests.swift` |
