# B18/S4 Opt-In Biometric Lock Screen Unlock Contract

This document records the facts of `B18/S4` (`#63`), each with its file.
It maps the acceptance criteria of `B18/S4` to automated controls and the TLA+ safety model.
The plan in `docs/plans/vetro-v1/B18.md` and `docs/adr/0013-opt-in-biometric-lock-screen-unlock.md` record the decisions of this change.

## Protocol, Host unlock coordinator, and audit log

- `docs/adr/0011-protocol-versions-for-v1-features.md` and `docs/adr/0013-opt-in-biometric-lock-screen-unlock.md` keep protocol version `11` and allocate `ProtocolFeatureSet.biometricLockScreenUnlock` (`1 << 12`) plus `ControlMessage` tags `46` to `50`.
- `Sources/CoreProtocol/BiometricUnlock.swift` defines `HostLockStatePayload`, `UnlockChallengePayload` (32-byte nonce, 30-second TTL), `BiometricUnlockClientOutcome`, `UnlockApprovalPayload`, `UnlockActionStatus`, and `UnlockResultPayload` with 0 password fields.
- `Sources/CoreProtocol/ControlMessage+UnlockCodec.swift` encodes and decodes tags `46` to `50` with fixed lengths.
- `Sources/CoreProtocol/SessionStateMachine.swift` allows tags `46` to `50` only after `hello` or `welcome`, in the required peer direction, and when `.biometricLockScreenUnlock` negotiates.
- `Sources/VetroFuzz/BiometricUnlockFuzz.swift` fuzzes all five unlock control messages and rejects malformed frames.
- `apps/HostMac/Security/HostUnlockPasswordStore.swift` stores the opt-in login password only in the local Mac Keychain through `KeychainRecordBackend`. Each build uses the login Keychain (`docs/reference/host-keychain-contract.md`).
- `apps/HostMac/Security/HostBiometricUnlockCoordinator.swift` enforces single-use Session-bound nonces, 30-second expiry, 3-attempt 60-second rate limits, and all runtime gates. It wakes the display, releases inputs, types locally, restarts capture, and erases secrets on disable or revocation.
- `apps/HostMac/Power/HostPowerControl.swift` wakes an off display with `IOPMAssertionDeclareUserActivity` before typing.
- `apps/HostMac/State/HostSessionController+BiometricUnlock.swift` and `HostSessionController+Session.swift` broadcast `.hostLockState`, handle tags `47` and `49`, and restart `SCStream` capture after `-3815`. Revoking any paired iPhone immediately erases the Keychain secret (`B18 D12`).
- `apps/HostMac/State/HostCareState.swift` gives the unlock lines their own log in the folder `care-audit/unlock`. So the lines about the clean-up of the Mac cannot push them out.
- `apps/HostMac/Care/HostAuditTypes.swift` records typed `biometric_unlock_attempt`, `biometric_unlock_opt_in`, and `biometric_unlock_erase` entries in `HostAuditLog` with 0 password bytes.
- `apps/HostMac/UI/Settings/RemoteUnlockSection.swift` is the card Unlock and Passwords in **Settings** → **Approvals**. It has an opt-in setup sheet (off by default) and a destructive `"Turn Off and Delete Password"` button.
- The setup sheet says that the password stays in the Keychain of this Mac, and when Vetro deletes it. The card does not repeat this.

## Client iPhone-only biometrics, UI, and 9-language copy

- `apps/ClientApple/Security/MacUnlockBiometricAuthenticator.swift` stays strictly separate from `FaceIDLockController`, requires iPhone idiom (`UIDevice.current.userInterfaceIdiom == .phone`), and evaluates a fresh `LAContext` with `.deviceOwnerAuthenticationWithBiometrics` and `touchIDAuthenticationAllowableReuseDuration = 0`.
- `apps/ClientApple/State/WorkspaceStore+MacUnlock.swift` handles tags `46`, `48`, and `50` and reports cancelled or failed biometrics back to the Host. It cancels a pending unlock on disconnect, view-only, background, privacy lock, or the end of a plan.
- `apps/ClientApple/Security/ClientKeychainStore.swift` saves the biometric state of the iPhone at each Pairing (ADR 0017). `WorkspaceStore+MacUnlock.swift` compares it with the present state before each unlock request.
- `apps/ClientApple/Security/SessionBiometricTrust.swift` decides if an unlock needs a check. One match is enough for a visit, and Strict asks each time. With the choice Never in Customize, one tap sends the approval with no check (ADR 0034). `README.md`, `SECURITY.md` and the website say this.
- `apps/ClientApple/Security/FaceIDLockController.swift` keeps Vetro open when the unlock prompt ends while the app is not active. After a match the picture stays, and after each other end the cover shows. The background locks at once (ADR 0034).
- `apps/ClientApple/UI/BlockedPanelView.swift` shows the locked Mac in the place of the controls. The button Unlock is there on an iPhone only. App Lock hides the panel, and an iPad says that the unlock needs an iPhone.
- The panel also shows the result of a failed unlock. It adds no new way to unlock: the button calls `requestBiometricMacUnlock`, and the Host still decides.
- `apps/ClientApple/Localizable.xcstrings` provides all new unlock strings across all 9 locales without forbidden App Store terms.

- The setting has the name Unlock With iPhone on the Mac, and each text on the phone uses this name in nine languages.

## Acceptance criteria

- Given the owner did not opt in, then unlock requests refuse with 0 typed keys and record an audit entry [criterion:UNLOCK-1].
- Given opt-in and fresh iPhone biometrics, then the Host wakes the display, types locally, restarts capture, and sends 0 password bytes [criterion:UNLOCK-2].
- Given iPhone biometry fails or cancels, then the Host consumes the challenge, types 0 keys, and logs the refusal [criterion:UNLOCK-3].
- Given view-only, untrusted Accessibility, unlocked screen, pre-handshake, replay, expired nonce, or rate limit, then the Host refuses and types 0 keys [criterion:UNLOCK-4].
- Given the owner disables remote unlock or revokes any paired iPhone, then the Host deletes the Keychain password and clears active challenges [criterion:UNLOCK-5].
- Given `B18/S4` lands, then `ADR 0013`, `SECURITY.md`, `AGENTS.md`, `HostAuditLog`, and iPhone-only Client biometry stay consistent [criterion:UNLOCK-6].

- Given an unlock prompt that ends with no match while the app is not active, then the cover hides the picture at once. With App Lock on, the background locks Vetro [criterion:UNLOCK-7].
- Given other faces or fingers than at the Pairing, then an unlock request sends 0 messages and shows 0 prompts. One notice names the Mac and the next step. It asks for a new Pairing only when the Mac cannot confirm the device. After an unlock at the Mac, the notice stays and offers Confirm on Mac. Only a hand on the Mac can choose Allow there [criterion:UNLOCK-8].
- Given a plan that ends during an unlock prompt, then the Client stops the prompt and sends 0 authenticated approvals. An approval that waits behind another message goes away with the plan or the Session [criterion:UNLOCK-9].
- Given a clock of the Mac that somebody changes, then an unlock request still lives 30 seconds. A window of 60 seconds still holds 3 attempts [criterion:UNLOCK-10].
- Given a wrong answer, then the request ends and counts as an attempt. The Host writes a line before it types, and types 0 keys when it cannot write. Each of the 3 attempts writes its own lines, and all other requests write at most 10 lines each minute [criterion:UNLOCK-11].
- Given a Mac that unlocks and locks again, then an earlier unlock request types 0 keys. A Mac that opens during the prompt shows no failure on the phone [criterion:UNLOCK-12].
- Given a read of the stored password or a closed setup sheet, then the raw bytes and both fields are empty [criterion:UNLOCK-13].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| UNLOCK-1 | `biometric-unlock-protocol` | `Tests/CoreProtocolTests/BiometricUnlockProtocolTests.swift` | "ProtocolFeatureSet allocates bit 12 for biometricLockScreenUnlock" |
| UNLOCK-1 | `host-biometric-unlock` | `apps/HostMacTests/HostBiometricUnlockTests.swift` | "Default-off Host refuses unlock with 0 typed keys and logs refusal" |
| UNLOCK-2 | `host-biometric-unlock` | `apps/HostMacTests/HostBiometricUnlockTests.swift` | "Opted-in unlock wakes display, types locally, releases inputs, restarts capture, and logs 0 password bytes" |
| UNLOCK-2 | `client-biometric-unlock` | `apps/ClientAppleTests/ClientBiometricUnlockTests.swift` | "iPhone runs fresh biometrics separate from FaceIDLockController and submits approval" |
| UNLOCK-3 | `host-biometric-unlock` | `apps/HostMacTests/HostBiometricUnlockTests.swift` | "Biometry cancelled, failed, or unavailable consumes challenge, types 0 keys, and blocks replay" |
| UNLOCK-3 | `client-biometric-unlock` | `apps/ClientAppleTests/ClientBiometricUnlockTests.swift` | "Cancelled, failed, or unavailable biometry sends exact outcome to Host so challenge is consumed" |
| UNLOCK-4 | `biometric-unlock-protocol` | `Tests/CoreProtocolTests/BiometricUnlockProtocolTests.swift` | "SessionStateMachine enforces direction, post-handshake phase, and bit 12 for tags 46 to 50" |
| UNLOCK-4 | `host-biometric-unlock` | `apps/HostMacTests/HostBiometricUnlockTests.swift` | "Replay, expired nonce, wrong nonce, and 3-per-60s rate limit refuse with 0 keys" |
| UNLOCK-4 | `challenge-match` | `Tests/CoreProtocolTests/SingleUseChallengeTests.swift` | "Only the same phone in the same Session with the same value matches" |
| UNLOCK-4 | `sliding-window` | `Tests/CoreProtocolTests/SingleUseChallengeTests.swift` | "A window gives its places back one by one" |
| UNLOCK-5 | `host-biometric-unlock` | `apps/HostMacTests/HostBiometricUnlockTests.swift` | "Disable and ANY paired iPhone revocation immediately erase Keychain password and active challenges" |
| UNLOCK-5 | `host-tests-no-system-keychain` | `apps/HostMacTests/HostDefaultsCleanupTests.swift` | "Zero HostMacTests source files touch system Keychain by default" |
| UNLOCK-6 | `biometric-unlock-protocol` | `Tests/CoreProtocolTests/BiometricUnlockProtocolTests.swift` | "Tags 46 to 50 round-trip cleanly with exact fixed wire lengths and 0 password fields" |
| UNLOCK-6 | `client-biometric-unlock` | `apps/ClientAppleTests/ClientBiometricUnlockTests.swift` | "iPad idiom hides and refuses Mac unlock with 0 biometric prompts and 0 wire requests" |
| UNLOCK-6 | `client-localization-export` | `scripts/check-client-localizations.sh` | "VetroClient and VetroWidgets Release localizations verified" |
| UNLOCK-6 | `client-release-archive` | `scripts/verify-client-release-archive.sh` | "VetroClient and VetroWidgets Release archive verified" |
| UNLOCK-6 | `unlock-check-choice` | `apps/website/src/lib/copy-contract.test.tsx` | "Each text that promises a check before an unlock names the choice that turns it off" |
| UNLOCK-7 | `app-lock-after-prompt` | `apps/ClientAppleTests/ClientBiometricUnlockOwnerTests.swift` | "A check that ends while Vetro is inactive does not lock it" |
| UNLOCK-8 | `unlock-pairing-biometrics` | `apps/ClientAppleTests/ClientBiometricUnlockOwnerTests.swift` | "An iPhone with other biometrics than at the Pairing asks for no unlock" |
| UNLOCK-8 | `biometry-refusal-words` | `apps/ClientAppleTests/BiometryRefusalTests.swift` | "Only a set that changed says that it changed, and each way names its step" |
| UNLOCK-8 | `biometry-refusal-way` | `apps/ClientAppleTests/BiometryRefusalTests.swift` | "A Mac that can confirm never sends the person to a new Pairing" |
| UNLOCK-8 | `biometry-refusal-button` | `apps/ClientAppleTests/BiometryRefusalTests.swift` | "A stopped Ask and a stopped window tap offer the confirmation" |
| UNLOCK-8 | `biometry-refusal-privacy` | `apps/ClientAppleTests/BiometryRefusalTests.swift` | "A refused lower choice offers the confirmation on its page" |
| UNLOCK-8 | `biometry-refusal-lock` | `apps/ClientAppleTests/BiometryRefusalTests.swift` | "An open request follows the lock of the Mac with its next step" |
| UNLOCK-8 | `biometric-current-set`, `biometric-reconfirm` | `apps/ClientAppleTests/ClientBiometricReconfirmTests.swift` | "1-tap Confirm on Mac enrolls a fresh token on approval without re-pairing" |
| UNLOCK-8 | `biometric-reconfirm-hand` | `apps/HostMacTests/HostAnswerByHandTests.swift` | "A program cannot trust a changed face or finger, and a hand can" |
| UNLOCK-8 | `biometric-reconfirm-order` | `apps/ClientAppleTests/ClientBiometricReconfirmTests.swift` | "Confirm on Mac comes when the lock is over, in each order of its messages" |
| UNLOCK-8 | `unlock-pairing-saves-biometrics` | `apps/ClientAppleTests/ClientBiometricUnlockOwnerTests.swift` | "Each Pairing saves the biometrics of that moment" |
| UNLOCK-9 | `unlock-plan-ends` | `apps/ClientAppleTests/ClientBiometricUnlockOwnerTests.swift` | "A plan that ends stops an open unlock prompt" |
| UNLOCK-9 | `unlock-waiting-approval` | `apps/ClientAppleTests/ClientBiometricUnlockOwnerTests.swift` | "An approval that waits goes away with the plan or the Session" |
| UNLOCK-10 | `host-unlock-monotonic-expiry` | `apps/HostMacTests/HostUnlockChallengeTests.swift` | "A Mac clock that goes back does not extend an unlock request" |
| UNLOCK-10 | `host-unlock-monotonic-window` | `apps/HostMacTests/HostUnlockChallengeTests.swift` | "A Mac clock that jumps forward gives no fourth attempt" |
| UNLOCK-10 | `challenge-lifetime` | `Tests/CoreProtocolTests/SingleUseChallengeTests.swift` | "A challenge lives for its lifetime and no longer" |
| UNLOCK-11 | `host-unlock-wrong-answer` | `apps/HostMacTests/HostUnlockChallengeTests.swift` | "A wrong answer ends the unlock request and counts as an attempt" |
| UNLOCK-11 | `host-unlock-log-first` | `apps/HostMacTests/HostUnlockChallengeTests.swift` | "A Mac that cannot write its log types nothing" |
| UNLOCK-11 | `host-unlock-own-log` | `apps/HostMacTests/HostUnlockChallengeTests.swift` | "Lines about the clean-up of the Mac cannot push the unlock lines out" |
| UNLOCK-11 | `host-unlock-log-budget` | `apps/HostMacTests/HostUnlockChallengeTests.swift` | "A flood of refused requests writes 10 lines each minute" |
| UNLOCK-12 | `host-unlock-new-lock` | `apps/HostMacTests/HostUnlockChallengeTests.swift` | "An unlock request ends when the Mac unlocks and locks again" |
| UNLOCK-12 | `client-unlock-open-mac` | `apps/ClientAppleTests/ClientBiometricUnlockOwnerTests.swift` | "A Mac that opens during the prompt shows no failure on the phone" |
| UNLOCK-13 | `host-unlock-keychain-copy` | `apps/HostMacTests/HostUnlockChallengeTests.swift` | "The copy that the Keychain gives has no bytes of the password after a read" |
| UNLOCK-13 | `host-unlock-password-bytes` | `apps/HostMacTests/HostUnlockChallengeTests.swift` | "A read of the password leaves no bytes of it in memory" |
| UNLOCK-13 | `host-unlock-sheet-clear` | `apps/HostMacTests/HostUnlockChallengeTests.swift` | "The setup sheet forgets both password fields when it closes" |

## Formal model

- `formal/BiometricUnlockSafety.tla` and `formal/BiometricUnlockSafety.cfg` model opt-in, Keychain secret storage, screen lock, view-only, Accessibility, and peer revocation (`MaxAttempts = 3`). They also model iPhone idiom, Client App Lock, single-use challenges, expiry, and 3-attempt rate limiting.
- TLC verifies `TypeOK` and `UnlockSafety`.
- `formal/UnlockRequest.tla` models one request over two locks, a clock that somebody changes, and a log that can fail. Its five rules cover the 30 seconds of UNLOCK-10, UNLOCK-12, and the end of a request, the line before typing and the line limit of UNLOCK-11. The tests hold the 3 attempts in 60 seconds.
- `formal/ClientAppLock.tla` models App Lock, its cover and each prompt. An app that is not active is covered, unless a prompt or a question of Vetro is open. The background is locked.
- Seven negative controls in `.astack/proof/b18-s4-biometric-unlock.json` verify that each injected defect breaks `UnlockSafety`.
