# 0013. Opt-in iPhone biometric approval unlocks a locked Mac login window

Status: Accepted
Date: 2026-12-20
Ticket: #63
Supersedes: none
Amends: 0011
Amended by: 0017, 0023, 0034

## Context

A Mac owner who locks a paired Mac from an iPhone cannot unlock it remotely without physical keyboard access (`#63`).
In `B18/S2`, physical macOS 27.2.1 testing confirmed three facts in `docs/reference/b18-s2-lock-screen-probe.md`:

- User-space `CGEventPost` to `.cghidEventTap` delivers keystrokes into `loginwindow` with Accessibility TCC and 0 root helpers.
- Turning the display off while locked stops `ScreenCaptureKit` with `-3815` (`SCStreamErrorNoCaptureSource`) until capture restarts.
- Under macOS Data Protection Keychain, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` fails with `errSecInteractionNotAllowed` (`-25308`) while the screen is locked. Unprofiled Developer-ID `VetroHost` builds use `login.keychain-db`, and future profiled builds (`#106`) must use `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`.

## Decisions

### D1. Keep protocol version 11 and allocate feature bit 12 and ControlMessage tags 46 to 50

`ControlMessage.currentProtocolVersion` stays at 11 (`index D33`).
`ProtocolFeatureSet` allocates bit 12 (`biometricLockScreenUnlock = 1 << 12`) inside `v1Baseline`.
Older protocol 11 peers stay interoperable without bit 12 and reject tags 46 to 50 cleanly.

`ControlMessage` adds five typed messages with 0 password bytes and 0 free-text fields:

- Tag `46` (`hostLockState`, Host to Client): `isScreenLocked`, `isRemoteUnlockEnabled`, and `isRemoteUnlockConfigured`.
- Tag `47` (`requestUnlockChallenge`, Client to Host): `requestID`.
- Tag `48` (`unlockChallenge`, Host to Client): `requestID`, `challengeID`, 32-byte CSPRNG `nonce`, and `expiresAtUnixSeconds` (30-second TTL).
- Tag `49` (`submitUnlockApproval`, Client to Host): `requestID`, `challengeID`, 32-byte `nonce`, and typed `BiometricUnlockClientOutcome` (`authenticated`, `cancelled`, `failed`, `unavailable`).
- Tag `50` (`unlockResult`, Host to Client): `requestID` and typed `UnlockActionStatus`.

`SessionStateMachine` rejects tags 46 to 50 before the Noise handshake and `hello` or `welcome` negotiation, on wrong peer direction, or when `.biometricLockScreenUnlock` is not negotiated.

### D2. Store the Mac password only on the Mac Keychain and erase it on disable or any peer revocation

Remote unlock starts disabled (`false`).
The Host stores the Mac login password only in the local Mac Keychain through `HostUnlockPasswordStore` (`apps/HostMac/Security/HostUnlockPasswordStore.swift`).
The Client never receives, stores, transmits, or displays password bytes.

Unprofiled `VetroHost` builds store the secret in `login.keychain-db` and return `failedKeychainUnavailable` if `login.keychain-db` locks under MDM or sleep hardening.
When `B18/S3` (`#106`) adds a Developer ID provisioning profile, `HostUnlockPasswordStore` uses Data Protection Keychain with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`.

> Amended 2026-12-25: `#106` keeps each Host record in the login Keychain, also in a build with the profile. No entitlement chooses the Keychain, because that lost each Pairing in an update. `#142` moves the records later, with its own ADR. An erase tries both Keychains. The contract is `docs/reference/host-keychain-contract.md`.

Turning off remote unlock or revoking any paired iPhone (`B18 D12`) immediately deletes the Keychain item and sets opt-in to `false`.
The Host also clears any active challenge and writes an audit entry.

### D3. Enforce single-use Session challenges, rate limits, fresh iPhone biometrics, display wake, and capture restart

On the Client, `MacUnlockBiometricAuthenticator` stays completely separate from `FaceIDLockController` (the Client privacy screen lock).
Unlock works on iPhone only (`UIDevice.current.userInterfaceIdiom == .phone`), never on iPad or a browser Client.
Each unlock evaluates a fresh `LAContext` with `.deviceOwnerAuthenticationWithBiometrics` and `touchIDAuthenticationAllowableReuseDuration = 0`, with 0 passcode fallback.

On the Host, each challenge binds `(sessionID, peerPublicKey, challengeID, nonce)` for at most 30 seconds and is consumed before typing.
A second submission of a challenge fails with `refusedExpiredOrReplay` and types 0 keys.
A 60-second sliding window caps unlock attempts at 3 and returns `refusedRateLimited` above that limit.

Before typing, the Host verifies opt-in, a stored password, active control, Accessibility trust, and peer pairing.
It also requires `CGSSessionScreenIsLocked == true`, a valid single-use challenge, and `biometricOutcome == .authenticated`.
The Host wakes the display (`IOPMAssertionDeclareUserActivity`), releases held inputs, types the password plus Return locally, and releases all held inputs.
It then restarts `SCStream` capture to recover from `-3815` and broadcasts updated `hostLockState`.

Every unlock attempt, opt-in change, and revocation erasure writes a typed record to `HostAuditLog` with 0 password bytes.
Each record includes device name, SHA-256 peer fingerprint, timestamp, session ID, request ID, and typed result.

> Amended 2026-12-24: Each answer ends its challenge and counts as an attempt. The Host writes a record before it types, and types 0 keys when it cannot write. Each of the 3 attempts writes its own records, and all other requests write at most 10 records each minute. The unlock records have their own log. A monotonic clock measures the 30 and the 60 seconds. An unlock at the Mac ends the open challenge.

> Amended 2026-12-31: The Client adds `MacActionBiometricPolicy` (`oncePerSession`, `off`, `everyAction`) in Security Settings, defaulting to `oncePerSession`. In `oncePerSession`, unlocking Vetro with App Lock or finishing one foreground biometric check covers later Mac unlocks in that foreground visit. Backgrounding or locking Vetro clears foreground trust at once. Across every policy, `SessionBiometricTrust` still enforces `PairingBiometrics == .same` before each unlock request. Finishing a biometric prompt while the scene is briefly `.inactive` keeps live video visible and does not lock App Lock.
>
> Amended 2026-12-31 by ADR 0034: the three choices are now part of the Privacy setting. Relaxed and Private use `oncePerSession`, and Strict uses `everyAction`. `off` stays in Customize.

### D4. Threat model and forbidden boundaries

`SECURITY.md` and `AGENTS.md` allow this single opt-in Lock Screen unlock path and keep all other bypasses forbidden.

1. **Stolen phone, locked.** Fresh iPhone biometrics with no passcode fallback prevent an unlock approval, so the Host types 0 keys.
2. **Stolen phone, already unlocked at theft.** Unlock requires a fresh Face ID or Touch ID prompt separate from `FaceIDLockController`. If a thief passes biometrics, risk lasts until the owner disables unlock or revokes any paired iPhone. That action erases the Host Keychain password immediately and logs to `HostAuditLog`.
3. **Compromised pairing (copied Client static X25519 key).** Local iPhone biometric evaluation cannot be cryptographically proven to the Host. A holder of a copied Client static key can forge `biometricOutcome == .authenticated`. Mitigations are explicit Host opt-in, instant disable and revocation erasure, view-only refusal, rate limiting, `CGSSessionScreenIsLocked == true` gating, and `HostAuditLog`.
4. **Replay.** `Noise_IKpsk2` counters block transport replay, and single-use Session-bound 32-byte nonces with 30-second TTL block application replay across retries or reconnects.
5. **Keychain readability while locked.** `login.keychain-db` (today) and `AfterFirstUnlockThisDeviceOnly` (in `B18/S3`) stay readable across screen lock after first login, trading rest-while-locked isolation for unattended unlock capability.
6. **Non-Lock-Screen Secure Input.** Gating strictly on `CGSSessionScreenIsLocked == true` prevents typing into unlocked apps, password managers, `sudo`, or `SecurityAgent` prompts.
7. **Cold-boot FileVault and logged-out LoginWindow.** Both remain strictly out of scope and unsupported because `VetroHost` runs inside an unlocked user `Aqua` session only.
8. **Audit log hygiene.** Every attempt and erasure writes typed labels to fsync-backed `HostAuditLog` with 0 password bytes.

> Amended 2026-12-26: `#257` gives the rule for a password field of an app on the unlocked Mac. While Secure Input is on, the Host takes no key, no click, no pointer move, no paste and no menu command. So a tap on the phone also presses no key of the keyboard of macOS on the screen. The clipboard of the Mac can change through Clipboard Sync, but Vetro pastes nothing.
>
> The phone has one way out, the button Leave the Field. The Host then brings a different normal app to the front one time, and it sends no key and no click. This is no bypass of Secure Input, because the field gets nothing and macOS itself ends Secure Input. It never works on the Lock Screen, in View-Only or for a prompt of macOS.
>
> The limit is known: some apps keep Secure Input on in the background. The phone then says that the field is still open, and the Host does not try again by itself. The alternatives were a free pointer and a pointer after Face ID. Both can press a button of a password dialog, so we rejected them. The contract is `docs/reference/leave-field-contract.md`.

> Amended 2026-12-30: The owner authorized full day-to-day password entry on an unlocked Mac in ADR 0023. Manual authenticated Session input and Client-to-Host text paste now pass during unlocked Secure Input. Opt-in biometric password prompt fill shares `HostUnlockPasswordStore` under its own Host switch and uses tag 111 (`PasswordFillMessage`). Lock Screen unlock stays gated on `CGSSessionScreenIsLocked == true` and iPhone only. Disabling either opt-in or revoking any paired device erases `HostUnlockPasswordStore` immediately and turns both switches off. FileVault, logged-out LoginWindow, and un-opted-in Lock Screen stay closed. Automated paths, Watch-and-Learn Skill recording, and Host-to-Client clipboard polling stay blocked or paused during Secure Input. Leave the Field stays active for older Hosts that still report `InputBlockReason.passwordField`.

## Domain and effects

Terms. Host, Client, Pairing, Session

```domain
context Protocol
agg  MacUnlockPolicy @ apps/HostMac/Security/HostBiometricUnlockCoordinator.swift: HostBiometricUnlockCoordinator
inv  UL1 MacUnlockPolicy: blocked gates, replays, or rate limits type 0 keys and disable or peer revocation erases Keychain immediately
inv  UL2 MacUnlockPolicy: 0 password bytes appear on the wire or in HostAuditLog
cap  UnlockKeychain [fs-read, fs-write] @ apps/HostMac/Security/HostUnlockPasswordStore.swift: loadPassword(read), erasePassword(write)
cap  UnlockAudit [fs-write] @ apps/HostMac/Care/HostAuditLog.swift: record(write)
step issueChallenge : UUID -> Eff<UnlockAudit.record, UnlockError, UnlockChallengePayload>
step submitApproval : UnlockApprovalPayload -> Eff<UnlockKeychain.loadPassword, UnlockError, UnlockResultPayload>
law  L1 UL1 blocked states and replays type 0 keys and record an audit entry  check: tla BiometricUnlockSafety.UnlockSafety
law  L2 UnlockKeychain disable and peer revocation erase stored password immediately  check: prop host-biometric-unlock
law  L3 UnlockAudit every unlock attempt and erasure logs 0 password bytes  check: prop host-biometric-unlock
law  L4 UL2 protocol tags 46 to 50 carry 0 password bytes and enforce direction plus bit 12  check: prop biometric-unlock-protocol
rung R4
```

## Consequences

- Opted-in Mac owners unlock a locked Mac from a paired iPhone over any encrypted transport route with fresh biometrics.
- Turning off the switch or revoking any paired iPhone erases the stored Mac password immediately.
- `SCStream` recovers automatically after `-3815` when the Mac display was turned off while locked.
- FileVault at cold boot, iPad or browser unlock, non-Lock-Screen Secure Input, and un-opted-in Lock Screen bypasses remain strictly forbidden.

## Alternatives considered

- **Send the password from the iPhone.** Rejected because `#63` forbids storing or transmitting the Mac password on the Client or in iCloud Keychain.
- **Reuse `FaceIDLockController`.** Rejected because `FaceIDLockController` is the Client privacy screen blanker and must stay independent from Mac unlock approval.
- **Wait for `SMAppService.daemon` or `AuthorizationPlugin`.** Rejected because `B18/S2` proved user-space `CGEventPost` works with 0 root code, and `B18/S3` adds optional virtual HID once Apple grants `#106`.
