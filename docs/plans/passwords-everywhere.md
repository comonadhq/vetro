---
plan: passwords-everywhere
tier: standard
status: active
home: repo
tracker: none
delegate: off
checkpoints: report
owner-gates: [production merge, hosted migration, money, legal, accounts, secrets, client messages, destructive resets]
execute: S4
reviewed: 2026-12-30
terms: [Host, Client, Pairing, Session, Approval, Ask Step, Skill, Menu Command, Sharing]
---

# A person fills any Mac password and answers macOS prompts from iPhone or iPad

Vetro blocked manual typing, clicking, and Client paste during macOS Secure Input. It also kept system prompts and TCC Approval dialogs local-only.
This plan adds biometric Mac password fill and manual password entry on unlocked Macs. It also adds an AutoFill-compliant secure field on iPhone and iPad.
It adds disconnected-Mac prompt pushes and remote biometric Allow or deny actions for macOS Approval and system dialogs.
FileVault, logged-out LoginWindow, un-opted-in Lock Screen, Host clipboard sync during prompts, and gated automated paths stay closed.

## Context

- `InputEngine.validateInputGate`, `HostSessionController.currentInputBlock`, and `regularInputBlockReason` blocked all manual Session input while `IsSecureEventInputEnabled()` was true.
- `HostSessionController+Ask`, `+Menus`, `+Jobs`, `+Companion`, and `DesktopSkillRecorder.canRecord` read `currentInputBlock` directly. Removing Secure Input there without a split gate opens gated paths and Skill recording.
- `MacPrompt.needsLocalAnswer` coupled Host clipboard pause, Client paste block, Job pause, and `finishPhoneText()` into one boolean.
- `TextFocusReading.password` dropped field bounds and cursor data. `ControlMessage.decode` calls `ensureEmpty()`, so Tag 56 bytes must stay unchanged for older Protocol 11 peers.
- `PhoneKeyboardInputView` is a transparent offscreen `UITextView` inside a zero-frame view. That layout breaks iOS QuickType Passwords and third-party Credential Provider AutoFill.
- `VetroHost.entitlements` already holds `com.apple.developer.hid.virtual.device`. `HostMousePort` and `HostGamepadPort` show the `IOHIDUserDevice` pattern, and `RelativeMouseState` can carry 3-bit hardware button masks for clicking hardened dialogs.
- Vetro already has E2E-encrypted private CloudKit push (`CloudAlert`, `ApprovalAlertSeal`, `CloudAlertSender`, `CloudAlertReceiver`, `CloudAlertDelivery`). Adding notification category `vetro.mac.prompt` brings foreground `Allow`, `Don't Allow`, and `Show Mac` actions with zero new App Store provisioning profiles.
- Branch `alex/passwords-everywhere` starts on branch `alex/voice-and-host-rollup` (open PR `#317`). Hosted `xcode-27` slots are shared, so this branch stays local until PR `#317` merges.

## Goal

Goal. A person fills macOS password prompts with Face ID or Touch ID, types or pastes into unlocked fields, and uses any iOS password manager. They also receive push alerts to Allow or deny macOS Approval and system dialogs when disconnected.
Decision. Can Vetro deliver full day-to-day password entry and remote macOS prompt handling while keeping FileVault, un-opted-in Lock Screen, Host clipboard sync, and automated paths sealed?
Done when. Criteria `PW-1` to `PW-12` pass in SwiftPM, `VetroFuzz`, `VetroHostTests`, and `VetroClientTests`, and two rounds of `astack-sol-loop` approve. A real-Mac walk fills `SecurityAgent`, `coreautha`, `sudo`, Safari, and answers a disconnected TCC dialog (0 of 5 work before this branch).

## Scope

- In. Biometric fill of the stored Mac password for verified Apple-signed `SecurityAgent` and `coreautha` prompts and unlocked Secure Input fields. Zero password bytes cross the wire or logs.
- In. Separate manual and gated input checks in `InputEngine` and `HostSessionController`, plus single-scalar `CGEvent` typing. Also `VirtualKeyboardPort` (`IOHIDUserDevice`) with layout mapping, held-key affinity, and 3-bit mouse button clicks.
- In. Directional clipboard rules. Client text paste works during unlocked Secure Input and macOS prompts. Host polling stays paused.
- In. `TextFocus.isPassword` on Tag 112 (bit 46), synthesized password focus during unlocked Secure Input, and a visible `PhonePasswordInputView` (`UITextField`) above the iOS keyboard.
- In. Background disconnected-Mac prompt watcher, `ApprovalSubject.macPrompt(MacPromptApproval)` (bit 47), and `SystemMacPromptInspector` (Accessibility plus Virtual HID click or key fallback). Also `HostApprovalDesk` denial and `vetro.mac.prompt` notification actions over sealed `CloudAlert`.
- In. Amendments to ADRs 0011, 0013, 0020, and 0023, updates to `AGENTS.md`, `SECURITY.md`, contracts, and `Localizable.xcstrings`.
- Out. Bypassing FileVault, logged-out macOS screens, un-opted-in Lock Screen, or hardware Touch ID sensors.
- Out. Sending, caching, logging, or syncing the Mac password to the Client or iCloud Keychain, or putting prompt text inside CloudKit push payloads.
- Out. Allowing Ask Step, Menu Command, Job dialog press, Companion shortcuts, or Watch-and-Learn Skill recording during Secure Input.

## Decisions

| # | Kind | Decision | Rejected | Door | Settled | Record |
|---|---|---|---|---|---|---|
| D1 | tech | Group prompt fill on Tag 111 `PasswordFillMessage` (bit 45) and put password `TextFocus` on Tag 112 (bit 46) with Tag 56 unchanged | Five top-level tags or a trailing byte on Tag 56 | one-way | user R1 | ADR 0023 D1 |
| D2 | rule | Share `HostUnlockPasswordStore`, add a separate **Fill Mac Password Prompts** switch (off on upgrade), and erase Keychain on disable or peer revoke | One switch that silently elevates ADR 0013 upgrades | one-way | user R1 | ADR 0023 D3 |
| D3 | rule | Allow iPhone and iPad with fresh biometrics matching `PairingBiometrics` for unlocked prompt fill and macOS dialog approvals, keeping Lock Screen unlock iPhone-only | Restrict unlocked prompt fill to iPhone only | two-way | user R1 | ADR 0020 D3 |
| D4 | rule | Auto-press Return for `.systemPrompt` (`SecurityAgent` or `coreautha`) and omit auto-Return for generic `.secureField` such as `sudo` | Auto-press Return in every Secure Input field | two-way | user R1 | ADR 0023 D3 |
| D5 | tech | Split `currentInputBlock` (manual) from `automatedInputBlock` (manual plus Secure Input) and split the two `InputEngine` gates | Check Secure Input ad hoc inside each gated caller | two-way | evidence | branch `alex/passwords-everywhere` |
| D6 | tech | Split `MacPrompt` into `isPermissionPrompt`, `pausesHostClipboardSync`, `supportsBiometricPasswordFill`, and `supportsRemoteDialogAction`, and keep `LeaveField` for older peers | Overload `needsLocalAnswer` or drop `LeaveField` | two-way | evidence | branch `alex/passwords-everywhere` |
| D7 | tech | Use `VirtualKeyboardPort` (`IOHIDUserDevice` with `AppleVendorSupported`) for Secure Input and prompt fill with single-scalar `CGEvent` fallback | Route all normal non-secure typing through virtual HID | two-way | evidence | `docs/reference/b18-s3-virtual-hid-probe.md` |
| D8 | tech | Mount `PhonePasswordInputView` (`UITextField`) in a visible Password Input Bar via `SessionPlaces` under one 3-case `KeyboardResponderMode` | Flip `isSecureTextEntry` on offscreen `PhoneKeyboardInputView` or use `inputAccessoryView` | two-way | evidence | branch `alex/passwords-everywhere` |
| D9 | tech | Stream password text from `editingDidChange` via `typePasswordOnPhone` (no Shift uppercasing, no thin-space edit, instant clear of text and undo) | Intercept in `shouldChangeCharactersIn` and reuse `sendTypedText` | two-way | evidence | branch `alex/passwords-everywhere` |
| D10 | rule | Allow push alert, auto-connect, and biometric Allow or deny for all Apple-signed macOS prompts including TCC (`AuthorizationPromptService`) via Virtual HID on signed builds | Keep TCC dialogs local-only on the Mac | one-way | user R2 | ADR 0023 D2 |
| D11 | tech | Reuse existing sealed 25-byte `CloudAlert` and bump `AlertSubscriptions` from `v1` to `v2` with `UNNotificationCategory` `vetro.mac.prompt` (`Allow`, `Don't Allow`, `Show Mac`) | Add a Notification Service Extension target requiring a new App Store profile | two-way | user R2 | ADR 0020 |
| D12 | tech | Add `ApprovalSubject.macPrompt(MacPromptApproval)` on subject byte 4 (bit 47) and optional `onDeny` handler on `HostApprovalDesk` with live TOCTOU window and PID checks | Invent a separate approval channel for macOS dialogs | one-way | user R2 | ADR 0020 D1 |

## Domain and effects

```domain
context Host
agg  PasswordPolicy @ apps/HostMac/Security/HostPasswordPromptFillCoordinator.swift: HostPasswordPromptFillCoordinator
inv  PE1 PasswordPolicy: Secure Input allows manual input and blocks Ask Step, Menu Command, Jobs, and Skill recording
inv  PE2 PasswordPolicy: replays, rate limits, target changes, or log failures type 0 keys and revoke erases Keychain
inv  PE3 PasswordPolicy: 0 password bytes cross the wire or logs, Host clipboard pauses, and prompt actions re-verify live Apple-signed windows
cap  PasswordKeychain [fs-read, fs-write] @ apps/HostMac/Security/HostUnlockPasswordStore.swift: loadPassword(read), erasePassword(write)
cap  VirtualKeyboard [spawn] @ apps/HostMac/State/HostKeyboardPort.swift: send(write), close(write)
step validateManualInputGate : InputEvent -> Eff<never, InputEngineError, InputEvent>
step sendVirtualReport : InputEvent -> Eff<VirtualKeyboard.send, InputEngineError, void>
law  L1 PE1 manual input passes in Secure Input while gated actions and Skill recording block  check: prop input-gate-split
law  L2 PE2 target change, replay, rate limit, or log failure types 0 keys  check: prop prompt-fill-safety
law  L3 PE3 Tag 111, Tag 112, and CloudAlert carry 0 secrets, Host clipboard pauses, and prompt actions check live targets  check: prop password-wire-and-clipboard
law  L4 PasswordKeychain disable and peer revoke erase Keychain at once  check: prop prompt-fill-erase
law  L5 VirtualKeyboard held keys release on original backend and close sends neutral report  check: prop virtual-keyboard-affinity
rung R3
```

## Sessions

### S1 Protocol v11 extensions, InputEngine gate split, Virtual HID keyboard and mouse click, and AccessibilityReader focus

State. done

### S2 Host biometric prompt fill, manual Secure Input policy, background prompt watcher, and remote dialog approval

State. done

### S3 Client AutoFill `PhonePasswordInputView`, Password Input Bar, biometric prompt fill UI, interactive notifications, and localizations

State. done

### S4 ADRs, contracts, full repo gates, 2-round sol-loop, rebase, and PR delivery

State. now
Depends on. S2, S3.
Exit.
- Given amended ADRs 0011, 0013, 0020, and 0023, updated `AGENTS.md`, `SECURITY.md`, and contracts, then `astack check plan`, `adr`, and `ste` pass [criterion:PW-1].
- Given all SwiftPM, `VetroFuzz`, `swiftlint --strict`, `swiftformat --lint .`, `VetroHostTests`, and `VetroClientTests` runs, then 0 failures occur [criterion:PW-2].
- Given two independent `astack-sol-loop` review rounds, then `VERDICT: APPROVE` holds with 0 open blockers or should findings [criterion:PW-3].
- Given PR `#317` status, then this branch stays local while PR `#317` runs on `xcode-27`. After merge, it rebases onto `origin/main` [criterion:PW-4].
Proof. `swift build -Xswiftc -warnings-as-errors && swift test -Xswiftc -warnings-as-errors && swift test -Xswiftc -warnings-as-errors -Xswiftc -DVETRO_DISABLE_BILLING --filter SessionStateMachineTests && swift run -c release -Xswiftc -warnings-as-errors VetroFuzz --iterations 25000 --seed 20261130 && swiftlint lint --strict && swiftformat --lint . && astack check plan --all --strict && astack check adr --base main`

| # | Step | Wave | Lane | Files | Covers | Exit | Proof | Checkpoint |
|---|---|---|---|---|---|---|---|---|
| 1 | Amend ADRs 0011, 0013, 0020, and 0023, update `AGENTS.md`, `SECURITY.md`, and contracts | W1 | a | docs/adr/0011-protocol-versions-for-v1-features.md, docs/adr/0013-opt-in-biometric-lock-screen-unlock.md, docs/adr/0020-one-approval-on-the-phone.md, docs/adr/0023-a-password-prompt-of-macos.md, AGENTS.md, SECURITY.md, docs/reference/mac-prompt-contract.md, docs/reference/approval-alert-contract.md, docs/reference/leave-field-contract.md | D1, D2, D3, D4, D10, D11, D12 | `astack check plan --all --strict`, `astack check adr --base main`, and `astack check ste` pass | `astack check plan --all --strict && astack check adr --base main` | report |
| 2 | Run all repo, lint, format, localization, Host, and iOS Simulator Client suites | W2 | b | Sources/InputEngine/InputEngine.swift#validateManualInputGate, apps/HostMac/State/HostKeyboardPort.swift#sendVirtualReport, Sources/, Tests/, apps/HostMac/, apps/ClientApple/, apps/Shared/ | D5, D6, D7, D8, D9 | Every gate passes with 0 failures and 0 warnings | `swift test -Xswiftc -warnings-as-errors && swiftlint lint --strict && swiftformat --lint .` | report |
| 3 | Run 2-round independent `astack-sol-loop` review and fix verified findings | W3 | c | Sources/, Tests/, apps/ | D1, D2, D3, D4, D10, D11, D12 | Round 2 reviewer returns `VERDICT: APPROVE` with 0 blockers or should findings | `swift test -Xswiftc -warnings-as-errors && swiftlint lint --strict && swiftformat --lint .` | report |
| 4 | Commit green slices locally and check PR `#317` before any push or rebase | W4 | integrator | docs/plans/passwords-everywhere.md | D10, D11, D12 | Every commit is green and hosted `xcode-27` pool stays uncontended | `git status --short` | report |

## How each step runs

- Keep all commits local until PR `#317` merges into `origin/main`.
- Keep `CryptoNoise`, `CoreProtocol`, `RateControl`, and `TransportCore` free of UI and OS capture imports.
- Never write `!`, `as!`, `try!`, or implicitly unwrapped optionals. Build under Swift 6 strict concurrency with `-warnings-as-errors`.
- Keep all prose and identifiers clean-room with zero external commercial origin references.

## Proof

- `swift build -Xswiftc -warnings-as-errors`, `swift test -Xswiftc -warnings-as-errors`, billing-disabled `SessionStateMachineTests`, and `VetroFuzz` (25000 iterations) pass.
- `swiftlint lint --strict`, `swiftformat --lint .`, `astack check plan --all --strict`, `astack check adr --base main`, and `astack check ste` pass.
- `VetroHostTests`, iOS Simulator `VetroClientTests`, `scripts/check-client-texts.py`, and `./scripts/check-client-localizations.sh` pass.
- Two-round independent `astack-sol-loop` returns `VERDICT: APPROVE` with 0 open blockers or should findings.

## Premises

- P1. `IOHIDUserDevice` virtual keyboard and relative mouse button reports reach hardened `SecurityAgent`, `coreautha`, and `AuthorizationPromptService` windows on macOS 27.3 without opening Keyboard Setup Assistant. Falsifier. On physical macOS 27.3, a prompt receives 0 dots or clicks from virtual HID or Keyboard Setup Assistant opens. Then fall back to Accessibility or single-scalar `CGEvent` and record the probe row.
- P2. One visible `UITextField` (`textContentType = .password`, height 36 pt or more, width 160 pt or more) activates Apple Passwords and third-party AutoFill. Falsifier. QuickType Passwords does not appear on physical iOS 27, or a manager writes a username into a password box.
- P3. `IsSecureEventInputEnabled()` stays true across `SecurityAgent`, `coreautha` password mode, and Terminal `sudo` so synthesized password `TextFocus` opens the bar. Falsifier. One prompt clears `IsSecureEventInputEnabled()` while focused. The person then opens the bar with the manual key button.
- P4. `CKQuerySubscription.NotificationInfo.category = "vetro.mac.prompt"` attaches foreground `Allow`, `Don't Allow`, and `Show Mac` buttons on iOS lock screen and Apple Watch without a Notification Service Extension. Falsifier. iOS ignores the category on CloudKit push alerts. Then fall back to tap-to-open inside Vetro.

## Risks

- Manual input during Secure Input lets a compromised paired Client key type into unlocked password fields. `Noise_IKpsk2`, View-Only, instant peer revocation, paused Host clipboard sync, and blocked gated paths limit this risk.
- Remote TCC dialog Approval lets a compromised paired Client key answer a system Approval dialog. Fresh `PairingBiometrics`, View-Only, live Apple-signed window and PID re-verification, instant withdrawal on local close, and fsync audit logging limit this risk.
- Non-US Mac keyboard layouts can differ between the active layout and macOS Secure Input. Building `ASCIICapableLayoutMap` from `TISCopyCurrentASCIICapableKeyboardLayoutInputSource` and falling back to single-scalar `CGEvent` for unmapped scalars handles this.
- Swapping first responder between `PhysicalKeyboardResponderView`, `PhoneKeyboardInputView`, and `PhonePasswordInputView` can bounce the iOS keyboard. One `KeyboardResponderMode` state with `isLeaving` guards prevents false closes.

## Unresolved questions

None.
