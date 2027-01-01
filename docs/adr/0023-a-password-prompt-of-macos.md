# 0023. The phone names the known prompts of macOS, and Vetro types a password there only after a probe

Status: Accepted
Date: 2026-12-25
Ticket: #200
Supersedes: none
Amends: 0011, 0013, 0020
Amended by: 0034

## Context

macOS opens three kinds of prompts during a Session: a password prompt, a Touch ID prompt and a question about a permission. A person on the phone sees them in the picture, but the phone does not say what they can do.

ADR 0013 lets Vetro type the Mac password on the Lock Screen after an opt-in and a fresh Face ID. `#200` asks for the same at the password prompt of macOS (`SecurityAgent`).

A password prompt is not the Lock Screen. Each app can open one. A typed password gives that app the rights of an administrator.

Nobody measured if a key of Vetro arrives in that prompt. `docs/reference/b18-s3-virtual-hid-probe.md` has the row for it, and the probe `B18/S3` needs the owner.

## Decisions

### D1. The Host tells the phone which prompt is open

`ProtocolFeatureSet` gets bit 30 (`macPrompts`). `ControlMessage` gets tag 108 (`macPrompt`) with one byte:

- 0 for no prompt
- 1 for a password
- 2 for Touch ID or a password in the same window
- 3 for a question

The Host looks at the owners of the windows on the screen, two times each second in a Session. It counts only seven programs of macOS by their path in the sealed folder `/System/Library/`. It does not read the text or the picture of a prompt for this message.

> Amended 2026-12-25: for `#200`, a public function of macOS lets each app show a window of `UserNotificationCenter` with its own text. The phone says that the Mac shows a message, and that an app can also send one. The Host examines the signature of the program, and it reports 3 new questions in 60 seconds at most.

> Amended 2026-12-29: `ProtocolFeatureSet` gets bit 44 (`permissionPrompts`), and tag 108 (`macPrompt`) adds byte 4 (`permission`) for `AuthorizationPromptService`. An older Client without bit 44 gets byte 3 (`question`). While Secure Input or a local prompt (`password`, `touchID` or `permission`) is open, both peers pause clipboard transfer, and the phone pauses an open job panel until the prompt closes.

> Amended 2026-12-30: The owner authorized full password entry and remote dialog approval across macOS prompts. `ProtocolFeatureSet` allocates bits 45 (`passwordPromptFill`), 46 (`passwordTextFocus`), and 47 (`macPromptApprovals`) inside `v1Baseline`. Tag 111 (`passwordFill`) carries state, single-use challenges, biometric approvals, and typed results with 0 password bytes. Tag 112 (`passwordTextFocus`) carries password `TextFocus` values with bits 15 and 46, keeping tag 56 unchanged for older peers. Subject byte 4 (`macPrompt`) on tag 100 carries title, message, and allow or deny labels for verified `.permission` and `.question` dialogs. Client-to-Host text paste now works during unlocked Secure Input and macOS prompts. Background Host-to-Client clipboard polling stays paused so Vetro never copies Mac secrets automatically.

### D2. The phone gives a next step and no button

The message says what macOS asks and that the answer is on the Mac. Ask and a followed window never press a button of these prompts, because the programs are in `ProtectedApps.ownAnswers`. Vetro does not look for a way around Touch ID or a permission.

> Amended 2026-12-30: On `.password` and `.touchID` prompts, the Client banner offers biometric password fill once the Host prompt field is ready. Direct typing, pointer taps, and Client-to-Host text paste stay open. On `.permission` and `.question` dialogs, the Host watches for open dialogs even with no open Session. The Host sends a sealed `CloudAlert` push to opted-in paired devices and sends a `MacPromptApproval` card inside the Session. `Allow` needs fresh `PairingBiometrics` on iPhone or iPad. `SystemMacPromptInspector` checks the live Apple-signed window ID and PID right before clicking through Accessibility or Virtual HID (`HostMousePort` and `HostKeyboardPort`). Ask and followed jobs stay excluded through `ProtectedApps.ownAnswers`.

> Amended 2026-12-31: the Host sends no approval card for a question of macOS that names Vetro for Mac. Ask and a followed job never press its buttons. The words of the Mac thus never ask a person on the phone to give Vetro a permission. A phone with control can still tap on the picture of the Mac.

### D3. A typed password at a prompt waits for the probe

This version types nothing there. The function starts only when the probe shows that one path works, with `CGEvent` or with the virtual keyboard.

These rules hold when it starts:

1. It has its own opt-in, separate from the Lock Screen. It uses the password store of ADR 0013, and the same events erase it.
2. The request is an approval of ADR 0020 with its own subject. It needs a fresh Face ID for each prompt, with no time of grace.
3. The phone shows the full text of the prompt before Approve works. The person must see which app asks and for what.
4. The Host types only into a window of `SecurityAgent` that macOS itself runs. It examines the path and the signature of the process.
5. The Host looks again directly before it types. A new prompt, a changed text or a lost focus stops it.
6. The Host types one time, removes each virtual device at once, and writes a log line with no secret and no text of the prompt.

> Amended 2026-12-30: The owner authorized biometric Mac password fill for verified Apple-signed `SecurityAgent` and `coreautha` prompts (`.systemPrompt`) and unlocked Secure Input fields (`.secureField`). `.systemPrompt` types the stored password plus Return, while `.secureField` types the password without pressing Return. Host settings add a separate **Fill Mac Password Prompts** switch (off on upgrade) backed by `HostUnlockPasswordStore`. Turning off either switch or revoking any paired peer erases the Keychain item immediately and turns both off. `HostPasswordPromptFillCoordinator` uses Tag 111 with 32-byte single-use Session-bound nonces, 30-second monotonic TTL, and a 3-attempt per 60-second limit. Each fill needs fresh iPhone or iPad `PairingBiometrics`, fsync audit logging before typing (0 password bytes), and live target re-verification. Typing uses `VirtualKeyboardPort` (`HostKeyboardPort` via `IOHIDUserDevice` with `ASCIICapableLayoutMap`) on signed builds and single-scalar `CGEvent` fallback otherwise. Teardown always sends an all-zero HID release report.

> Amended 2026-12-31: On iPhone and iPad, `PasswordInputBarView` groups AutoFill, Return, and the Mac Password fill button in one dock above the keyboard. When active, it hides the duplicate top `.macPrompt` banner. `FaceIDLockController` and `WorkspaceStore` keep the live Mac screen unblanked and App Lock unlocked during transient `.inactive` overlays from Face ID or iOS password managers. Backgrounding Vetro still blanks video and locks App Lock at once. `MacActionBiometricPolicy` (`oncePerSession` by default) removes repeated Face ID prompts inside the same foreground Session.
>
> Amended 2026-12-31 (delta audit): Queued Client password chunks recheck App Lock, foreground state, focused password responder, and active input block right before sending. Transient privacy-cover suppression applies only to active biometric prompts or a focused phone password responder with no modal sheet or hardware keyboard, and biometric cancel clears authenticating state before ending the prompt. On the Host, password fill and synthesized secure text focus require live Screen Recording availability and matching single-window owner PID, `SystemFocusedPasswordRecipientReader` verifies `AXUIElementGetPid` on both field and window, `watchInputBlock` baselines the clipboard echo guard and cancels clipboard image transfers on Secure Input transitions, and `HostKeyboardPort` guards prepare/close races with `closeEpoch`, closes the virtual keyboard after each fill or unlock, and records secure keystrokes in `VirtualKeyboardTracker`.
>
> Amended 2026-12-31 by ADR 0034: the background hides the video and locks App Lock at once, as before. An inactive moment installs the cover and does not lock. A check of one Mac action keeps the picture sharp, as in this record.

### D4. A password field of a normal app stays closed

`AGENTS.md` forbids a bypass of Secure Input outside the Lock Screen. A prompt of `SecurityAgent` needs this record as its exception, and only when `D3` starts. The owner decides on the exception then, because it changes `AGENTS.md`.

> Amended 2026-12-30: The owner authorized manual password entry and iOS password manager AutoFill on unlocked Macs. `InputEngine` splits `validateManualInputGate` from `validateAutomatedInputGate`. Manual keyboard, text, pointer, and scroll events pass during unlocked Secure Input using single-scalar `CGEvent` typing and held-key virtual keyboard affinity. Ask, Menus, Jobs, Companion, `performWhenInputAllowed`, `performLocalAction`, and `DesktopSkillRecorder` stay blocked during Secure Input. `AccessibilityReader` carries `FocusedTextField` in `TextFocusReading.password` with 0 `AXValue` reads. The Host also synthesizes password `TextFocus` during unlocked Secure Input when Accessibility reports no field. On iPhone and iPad, `PhonePasswordInputView` mounts a visible on-screen `UITextField` inside `PasswordInputBarView`. It uses `isSecureTextEntry = true` and `textContentType = .password`, or `.username` and `.oneTimeCode` when opened manually. Apple Passwords and third-party Credential Providers fill directly into the Mac without storing, logging, or exposing the secret in accessibility values.

## Domain and effects

Terms. Host, Client, Session

```domain
context Protocol
agg  MacPrompt @ Sources/CoreProtocol/MacPrompt.swift: MacPrompt
inv  MP1 MacPrompt: only a window of macOS itself is a prompt
inv  MP2 MacPrompt: a locked Mac reports no prompt
inv  MP3 MacPrompt: the Host types nothing for a prompt
step prompt : WindowOwners -> MacPrompt
law  L1 MP1 a window of another app gives no prompt  check: prop mac-prompt-owner
law  L2 MP2 a lock ends the news of a prompt  check: tla MacPromptNews.NoNewsWhileLocked
law  L3 MP3 the phone learns the last prompt  check: tla MacPromptNews.ThePhoneLearnsThePrompt
rung R4
```

## Consequences

- A person knows at once why nothing happens and where the answer is.
- The two parts of `#200` with a password stay open until the probe. The issue stays open for them.

> Amended 2027-01-01: `#200` is closed. Pull request #319 built both parts. Row R1 of `docs/reference/first-day-device-walk.md` replaces the probe, and it stops the release.
- `com.apple.UserNotificationCenter` shows also other questions of macOS, and `CoreServicesUIAgent` shows the progress of a check. The phone says "macOS shows a message" for this reason, and not "a permission" or "a question".
- A new version of macOS can move a prompt to another system app. Then the phone gives no message, and nothing else changes.

## Alternatives considered

- A typed password with no probe first. Rejected because a password can then arrive in a wrong window.
- One opt-in for the Lock Screen and the prompts. Rejected because a prompt gives an app new rights, and the Lock Screen does not.
- Read the prompt with Accessibility for the message of `D1`. Rejected because the kind is enough, and less reading is better.
