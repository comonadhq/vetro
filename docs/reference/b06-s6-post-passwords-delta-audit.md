# B06/S6 Post-Passwords Delta Security Audit

This document records the delta security audit after commit `8f669da2c` (`docs/reference/b06-s6-release-security-audit.md`).
It covers every change on `main` through commit `25382676c` (pull requests `#308`, `#310`, `#311`, `#317`, `#319`, `#321`, and `#322`).
For commits after `25382676c`, see `docs/reference/b06-s6-first-day-delta-audit.md`.

## Verdict

- Critical findings: 1.
- High findings: 9.
- Medium findings: 9.
- Low findings: 2.
- Total findings: 21.
- This pull request repairs all 21 findings with regression tests that fail before each repair. Open findings: 0.

## Method

- Four targeted reviews examined four areas:
  - Area `A`: password input and Secure Input.
  - Area `B`: biometrics, reconfirmation, session trust, and App Lock.
  - Area `C`: macOS prompt approval, `CloudAlert`, and the approval UI.
  - Area `D`: Watch-and-Learn, voiceprint verification, echo filters, and the virtual HID lifecycle.
- Reviewers examined each finding against the code, the ADRs, and a deterministic test that failed before the repair.
- Each repair landed in its own commit with its regression test and strict Swift 6, lint, and format checks.

## Findings and repairs

| ID | Severity | Area | What was wrong | Repair |
|---|---|---|---|---|
| F-B1 | Critical | Client biometrics | `SessionBiometricTrust` in `.off` mode and stale `.currentSetToken` items could skip a Secure Enclave check after a biometric change | Store the biometric state hash inside `.currentSetToken`, require `.needsTokenVerification` across every `MacActionBiometricPolicy`, delete the token on `.biometricsChanged`, and refresh the hash after a verified OS update |
| F-A1 | High | Client password input | Queued password chunks could send after App Lock, backgrounding, focus loss, or a new input block | Tag password frames with `PhoneTypingKind` and `OutboundFrameEntry.passwordInput`, and check App Lock, foreground state, focused password field, and input block right before each send |
| F-A2 | High | Host password fill | Password fill and synthesized secure text focus did not check live Screen Recording availability or single-window owner isolation | Add `sharedWindowOwnerPID` to `PasswordFillRuntimeGates`, block capture suppression when Screen Recording is unavailable or no surface is ready, and require a matching window owner PID for synthesized secure text focus |
| F-B2 | High | Host reconfirmation | Pausing input during local biometric reconfirmation left clipboard, files, care, updates, power, microphone, virtual display, and automation paths open | Gate every remote control channel through `isRemoteControlBlocked`, pause active remote services before showing the confirmation panel, and restore after close |
| F-B3 | High | Client biometrics | Non-exhaustive refusal branches risked allowing unlock, password fill, approval, or Ask steps on unexpected biometric states | Switch exhaustively on `biometricDecisionForMacAction` and require `pairingBiometrics == .same` in every Mac action path |
| F-C1 | High | Host dialog approval | Dialog clicks could double-activate via Accessibility and HID, click a shifted or occluded button, or target a background window | Pick the frontmost matching window by Z-order, stop after a single `AXPress` success, verify unchanged frame and contained bounds, check unoccluded hit-test ownership via `PointOwner`, and release held inputs before clicking |
| F-C2 | High | Client CloudAlert | Tapping Allow on a password-prompt notification started automatic biometric password fill without showing the live prompt first | Open the live prompt notice and dismiss sheets on Allow so the person sees the Mac prompt before triggering fill |
| F-C4 | High | Host reconfirmation | Care, file transfer, update, and power requests stayed reachable while the local biometric confirmation panel was open | Folded into `isRemoteControlBlocked` under F-B2 so all remote control handlers reject requests until local confirmation closes |
| F-D2 | High | Host Accessibility | Immediate click capture did not check the frontmost PID or require an `AXWindow` ancestor | Add `processID(of:)` on `AccessibilityPort` and fail closed in `immediateClickTarget` when the PID differs or no `AXWindow` ancestor exists |
| F-D3 | High | Host Watch-and-Learn | Keyboard recording accepted typing inside `AXWebArea` content and modal sheets | Add `ImmediateFieldCheck` in `AccessibilityReader` and reject web-area controls, modal questions, foreign PIDs, and missing `AXWindow` ancestors in both enqueue validation and fallback screen reads |
| F-A3 | Medium | Host Secure Input | Entering or leaving Secure Input did not refresh the clipboard echo baseline or stop in-flight clipboard image transfers | Baseline `clipboardEchoGuard` on every Secure Input transition in `watchInputBlock` and cancel clipboard image transfers on Secure Input entry |
| F-B4 | Medium | Host reconfirmation | Concurrent reconfirmation preparations raced, ignored cancellations arriving during preparation, and skipped a post-Keychain lock check | Track `preparingBiometricReconfirmRequestID` and `cancelledBiometricReconfirmRequestIDs`, refuse overlapping preparations with `.refusedPending`, abort on cancel, and recheck Mac unlock after `peerStore.containsPeer` |
| F-B5 | Medium | Client privacy cover | Transient privacy-cover suppression stayed active while awaiting a challenge without a live focused password field, and cancel paths restored cover late | Restrict `keepsLiveScreenDuringTransientInactive` to active prompts or a focused phone password responder with no modal sheet or hardware keyboard, and clear authenticating state before `endBiometricPrompt` |
| F-C3 | Medium | Client approval UI | Inline `.macPrompt` strip buttons lacked a settling delay, truncated long prompts to two lines, and ignored active touch rest | Add `stripAnswersFrom` settling time, show inline Allow only when full text fits without truncation, and block taps during active `TouchRestView` touches |
| F-C5 | Medium | Host macOS prompts | `UserNotificationCenter` windows could enter the remote dialog approval flow | Set `supportsRemoteDialogAction = false` on `UserNotificationCenter` prompts and keep them banner-only in `MacPromptInspector` and `HostSessionController+MacPrompt` |
| F-D1 | Medium | Host voiceprint | Prior owner speech stayed in the rolling audio buffer across long pauses and ignored utterances | Purge `recentSamples` on voice onset after a quiet gap of 0.8 s or more, and clear buffered samples on pre-wake, filler, empty, and ignored echo transcripts |
| F-D4 | Medium | Host Watch-and-Learn | Unverified or untrusted voice utterances could start, finish, or cancel Watch-and-Learn recordings | Pass `DesktopTalk.WatchLearnOrigin` into `handleWatchLearnCommand` and require trusted voice plus owner voiceprint verification when voiceprint is enabled |
| F-D5 | Medium | Host virtual mouse | Cancelling a virtual mouse could leave buttons held or race teardown, and prompt inspection shared the session mouse port | Release held buttons before cancel in `HostMousePort`, serialize teardown with `IOHIDUserDeviceSetCancelHandler` and a cancel lock, and give `SystemMacPromptInspector` its own `HostMousePort` |
| F-D6 | Medium | Host virtual keyboard | Virtual keyboard preparation raced with close, left the device open after fill or unlock, and did not track secure keystrokes | Guard `HostKeyboardPort` preparation with `closeEpoch`, cancel tracked prepare tasks on disconnect, close the virtual keyboard after fill and unlock, and record secure keystrokes in `VirtualKeyboardTracker` |
| F-D7 | Medium | Host voice echo | Utterances arriving during or right after text-to-speech could run unasked when lexical echo filtering passed them through | Track active speech and a 3.1 s post-speech tail (`speechUntrustedTail`), and require hand approval or owner voiceprint verification during that window |
| F-A4 | Low | Host password focus | Focused password recipient reads did not verify that the field and window PID matched the front app | Check `AXUIElementGetPid` on both field and window against `appProcessID` in `SystemFocusedPasswordRecipientReader.resolveRecipient` |
| F-B6 | Low | Client re-pairing | Failed biometric token enrollment during re-pairing left a stale Keychain token behind | Delete the old pairing biometric token in `QRScannerAdapter` whenever re-pair enrollment fails |

## Verification

| Area | Primary regression suites |
|---|---|
| Client security (`F-A1`, `F-B1`, `F-B3`, `F-B5`, `F-B6`, `F-C2`, `F-C3`) | `apps/ClientAppleTests/ClientDeltaSecurityAuditTests.swift`, `SessionBiometricTrustTests.swift`, `ClientBiometricReconfirmTests.swift`, `ClientPasswordFillTests.swift`, `ClientPasswordInputTests.swift`, `ClientAlertTests.swift`, `PhoneKeyboardInputTests.swift`, `ClientBiometricUnlockTests.swift`, `ClientApprovalTests.swift`, `ClientAskTests.swift` |
| Host password, reconfirm, and prompts (`F-A2`, `F-A3`, `F-A4`, `F-B2`, `F-B4`, `F-C1`, `F-C4`, `F-C5`) | `apps/HostMacTests/HostPasswordPromptFillTests.swift`, `HostBiometricReconfirmTests.swift`, `HostMacPromptApprovalTests.swift`, `HostInputBlockTests.swift`, `HostFocusedPasswordRecipientTests.swift` |
| Host HID, Accessibility, and voice (`F-D1` to `F-D7`) | `apps/HostMacTests/HostDeltaSecurityAuditTests.swift`, `DesktopVoiceprintAndCalibrationTests.swift`, `DesktopSkillRecorderTests.swift`, `DesktopBargeInAndMicTests.swift`, `DesktopVoiceGuardAndUndoTests.swift`, `VirtualMouseTests.swift`, `VirtualKeyboardTests.swift` |
