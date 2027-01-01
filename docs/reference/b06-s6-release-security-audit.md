# B06/S6 Release Security Audit

This document records the last security audit before version 1.0 (`index D35`, `B06 D7`).
It covers all code since the audit of `docs/reference/b06-s4-delta-security-audit.md`.
The audited commit is `8f669da2c`.
For commits after `8f669da2c` through `25382676c` (password input, biometric persistence, dialog approval, Watch-and-Learn, and voiceprint), see `docs/reference/b06-s6-post-passwords-delta-audit.md`.
For the commits after that through `06335ee9c` (setup, privacy level, reconnect, and Ask), see `docs/reference/b06-s6-first-day-delta-audit.md`.

## Verdict

- Critical findings: 0.
- High findings: 1. Medium findings: 3. Low findings: 9.
- All 13 findings in the app, release tools, live privacy page, website copy, ADR 0006, and ADR 0016 are closed. Zero findings remain open.

## Method

- Six readers looked at one area each. They read the code, the contracts and the tests, and they wrote the way of an attack for each finding.
- Two other readers then tried to disprove each finding in the code. All 13 findings were real. Four of them got a lower severity.
- The audit read code. It did not attack a running Mac or phone, and it did not test the App Store.

## Findings and repairs

| Number | Severity | Area | What was wrong | Repair |
|---|---|---|---|---|
| 1 | High | Phone | App Lock was off after a person deleted Vetro and installed it again. The paired Macs stayed in the Keychain | App Lock has its place in the Keychain, next to the paired Macs |
| 2 | Medium | Pairing | A device had no limit for its tries at the six digits of one pairing code | A code that needs digits ends after 16 answers with no confirmation |
| 3 | Medium | Mac | The run lock followed a link, so another program was able to empty a file through Vetro | The Mac removes the link and makes a new file. The other file stays as it is |
| 4 | Medium | Pairing | The pairing code was visible in the picture of an open Session | A Session ends the code, and the Mac shows no code while a Session is open |
| 5 | Low | Mac care | Refused requests of a View-Only phone replaced the log lines of a removal | Requests that change nothing have their own log |
| 6 | Low | Mac care | A running scan sent more names after the Mac locked itself | Each send looks at the lock and at a stop of the sharing |
| 7 | Low | Ask | An app with slow answers was able to hold the input while Ask read its question again | The second read has a time limit and looks at the permission before each part |
| 8 | Low | Ask | Ask did not see a new part in an open question | Ask compares the control, each group with its children, the labels and the names of the other controls |
| 9 | Low | Mac | After a stop at the Mac, the sound, the copies and the name of the front app still went out | The stop ends them, and they come back with the picture |
| 10 | Low | Texts | No text said that the local network can see the name of the Mac | The website change adds this to ADR 0016 and the privacy page |
| 11 | Low | Texts | The privacy page did not name the login password and the log | The website change names both on the privacy page |
| 12 | Low | Release | The removal with Homebrew left two folders | The cask removes them |
| 13 | Low | Texts | Three texts said that the update feed is signed. Only the updates have a signature | This change corrects the README. The website change corrects ADR 0006 and the site |

## Decisions of the repairs

- App Lock is on when the Keychain or the preferences say so. A change goes to the Keychain first. If it fails, the switch keeps its old value and the person can try again. When the Keychain is closed at the start, the app starts locked and reads again when it becomes active (`apps/ClientApple/Security/FaceIDLockController.swift`).
- A new install was the only way out for a person whose Face ID does not work. So the passcode of the device can open App Lock. Since ADR 0034, this needs a tap on Use Passcode after a missed check. Only a choice with one check for each visit has that button. The unlock of the Mac and each approval still need the biometrics of the Pairing.
- The log of a removal keeps its folder `care-audit`. Refusals, cancels, lists, scans, previews and a Session end that changes nothing go to `care-audit/requests` (`apps/HostMac/State/HostCareState.swift`).
- After a stop at the Mac, a choice of a display or a window on the phone starts everything again. `docs/reference/b20-s1-screen-models-contract.md` holds this rule.
- A stop at the Mac does not end the steps that a person with control starts on the phone. A file, a copy to the Mac and a clean still work. One choice of a display gives the same person everything back, so a refusal protects nothing.

## Areas and verified controls

### Pairing and network

- A pairing code ends after 120 seconds on two clocks, and one confirmed use ends it. Two phones have one winner (`Sources/NetworkAdapters/PairingRegistry.swift`).
- Each kind of first message has its own confirmation, so a copied message cannot move to another kind or transport (`Sources/NetworkAdapters/HandshakeWireMode.swift`).
- A refusal outside the encrypted channel ends only one address (`Sources/NetworkAdapters/NetworkAdapterError.swift`).
- Quick Lock and Sleep look at the Pairing, the removal marks and View-Only also in the same step as the call to macOS (`Sources/NetworkAdapters/HostSessionArbiter+PowerAction.swift`).
- A record of the local network gives no trust. The Mac must prove its saved key (`Sources/NetworkAdapters/NearbyMacs.swift`).
- A removed phone loses its Sessions first and its key after that. An unreadable Keychain refuses each phone (`Sources/NetworkAdapters/HostSessionArbiter+PairingSaves.swift`).
- Connections, sizes and times have limits before the Mac knows the phone (`docs/reference/first-message-contract.md`).

### Phone, secrets and App Lock

- At the time of the audit, App Lock locked at each inactive moment. Since ADR 0034 it locks in the background, and each inactive moment shows a cover with App Lock on and off (`apps/ClientApple/Security/WindowPrivacyCoverCoordinator.swift`).
- After a lost Session, the phone keeps only the color cells of the last screen. It deletes them in the background, at a lock and at the end of the tries (`apps/ClientApple/State/HeldPlace.swift`).
- All secrets of the phone need an unlocked device and never move to another device (`apps/ClientApple/Security/ClientKeychainStore.swift`).
- An approval goes out only for the open request that the person read to its end, after a fresh match (`apps/ClientApple/State/WorkspaceStore+Approvals.swift`).
- Each Siri action and each control needs an unlocked phone (`apps/ClientApple/WidgetShared/VetroControlIntents.swift`).
- A link opens only one known page with one strict ID. A pairing link carries no data into the app (`apps/ClientApple/WidgetShared/WidgetLaunchRoute.swift`).

### Files and care of the Mac

- Before each step of a removal, the Mac looks at Stop, Accessibility, the Session and the permission (`apps/HostMac/State/HostSessionController+Cleaning.swift`).
- The phone never names a path to clean. It sends places in the newest list of the same Session (`apps/HostMac/Care/CarePolicy.swift`).
- A link goes and its target stays. The Mac compares the item again in a private folder before the first deletion (`apps/HostMac/Care/CareFiles+RemoveTree.swift`).
- With no start line in the log, nothing goes away (`apps/HostMac/Care/HostAuditLog.swift`).
- A received file gets the quarantine mark before it has a name in Downloads, and it never replaces a file (`apps/HostMac/FileDrop/LocalDownloadsStaging.swift`).

### Approvals, coding agent and Ask

- One request takes one answer and gives one action (`Sources/CoreProtocol/ApprovalLedger.swift`).
- The Mac cuts no command. A command that is too long asks nobody (`Sources/CoreProtocol/AgentCommand.swift`).
- The phone shows the exact command, with a number for each hidden character (`Sources/CoreProtocol/ShownText.swift`).
- The socket of the agent belongs to one user, and each end looks at the user of the other end (`Sources/AgentHook/AgentHookServer.swift`).
- Ask reads no terminal, no password app and no prompt of macOS (`Sources/CoreProtocol/ProtectedApps.swift`).

### Input and windows

- The Mac looks at the Session, View-Only, Accessibility, the lock and Secure Input before each event (`Sources/InputEngine/InputEngine.swift`).
- Menu commands and window moves use the same gate (`Sources/InputEngine/InputEngine+GatedAction.swift`).
- Held keys and buttons go up after a loss of the phone (`Sources/InputEngine/HeldInputTracker.swift`).
- Lock and Sleep need a live permission at the moment of the call (`apps/HostMac/Power/HostPowerControl.swift`).

### Updates, release and website

- A pull request from a fork gets no secret (`.github/workflows/ci.yml`).
- A release builds only the commit of its tag (`.github/workflows/release-host-dmg.yml`).
- An update from the phone passes the signature, the Developer ID and the bundle ID before the Mac uses it (`apps/HostMac/Updates/HostUpdateArchivePreflightVerifier.swift`).
- The website takes only a strict version number from the feed (`apps/website/src/lib/mac-release.ts`).

## Acceptance criteria

- Given App Lock and a new install, then Vetro starts locked. Only a match opens it, or on Private the passcode of the device after a missed check (ADR 0034) [criterion:REL-LOCK-1].
- Given a link in the place of the run lock, then the Mac gets its own lock. The target keeps its bytes [criterion:REL-LOCK-2].
- Given a View-Only phone that sends many requests, then the log lines of each removal stay [criterion:REL-LOG-1].
- Given a lock of the Mac or a stop of the sharing during a scan or a list, then no more names go out. The Session stays open [criterion:REL-NAMES-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| REL-LOCK-1 | `client-applock-reinstall`, `client-applock-earlier-version`, `client-applock-save`, `client-applock-no-keychain`, `client-applock-passcode` | `apps/ClientAppleTests/AppLockReinstallTests.swift` |
| REL-LOCK-2 | `host-run-lock-link` | `apps/HostMacTests/HostKeeperTests.swift` |
| REL-LOG-1 | `clean-log-keeps-removals` | `apps/HostMacTests/HostCleanMacHardeningTests.swift` |
| REL-LOG-1 | `session-end-own-log` | `apps/HostMacTests/HostAfterSessionTests.swift` |
| REL-NAMES-1 | `clean-locked-scan` | `apps/HostMacTests/HostCleanLockedMacTests.swift` |
| REL-NAMES-1 | `uninstall-locked-read`, `uninstall-locked-send` | `apps/HostMacTests/HostUninstallWaitingTests.swift` |
| REL-NAMES-1 | `open-apps-stopped` | `apps/HostMacTests/HostOpenAppsTests.swift` |

`docs/reference/b20-s1-screen-models-contract.md` holds the test of the stop at the Mac. `docs/reference/first-message-contract.md` and `docs/reference/ask-contract.md` hold the tests of the other areas.

## Formal model

`formal/ClientAppLock.tla` has a start with a closed Keychain. The app is then locked until it can read the setting, and an active app always agrees with the saved setting.
