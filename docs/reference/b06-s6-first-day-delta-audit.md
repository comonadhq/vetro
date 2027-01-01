# B06/S6 First-Day Delta Security Audit

This document records the delta security audit after commit `25382676c` (`docs/reference/b06-s6-post-passwords-delta-audit.md`).
It covers `main` from there through commit `06335ee9c`, the merge of pull request `#329`. The other pull requests in this range are `#323`, `#324`, `#325`, `#326`, and `#327`.

## Verdict

- Critical findings: 0.
- High findings: 0.
- Medium findings: 1.
- Low findings: 4.
- Total findings: 5. The last reader refuted a sixth finding.
- This pull request repairs all 5 findings. Each repair has a regression test. Open findings: 0.

## Method

- Three reviews read the code, the diffs, the ADRs, and the contracts:
  - The phone: App Lock, the privacy level, the cover, the pairing, and the actions on the Mac.
  - The Mac: the local questions, View-Only, the prompts of macOS, the setup, Ask, and the recording of skills.
  - The line between them: the transport, the messages, the reconnect, the power requests, and the Tailscale node.
- One more reader then tried to refute each finding in the code. This reader lowered one finding from medium to low, refuted one, and found `HOST-3`.
- The reviews read code only. They did not attack a Mac or a phone. They read the files that only change the look with less depth.

## Findings and repairs

| ID | Severity | Area | What was wrong | Repair |
|---|---|---|---|---|
| `PHONE-1` | Medium | Client privacy level | A lower choice for actions on the Mac needed a fresh check of the device, but not a face or finger that a Pairing knows | Ask for `PairingBiometrics.same` of each paired Mac before such a choice, because one choice is for all Macs. Name the first Mac that does not know the face. After an update of iOS, the check of each Pairing runs first |
| `HOST-1` | Low | Host reconfirmation | Allow for a changed face or finger did not look at the source of the click | Take `DesktopHand` in `approveBiometricReconfirm(requestID:by:)`, and keep the question open after a click of a program. A real click counts for 2 seconds, so it cannot stand in for a later press |
| `HOST-2` | Low | Host Watch-and-Learn | The typed words for a skill recording did not follow the rule of the hand that its key and its button have | Give `WatchLearnOrigin.typed` the trust of the hand, and show the same refusal |
| `HOST-3` | Low | Host pairing | The approval of a new Pairing with six digits did not look at the source of the click | Take `DesktopHand` in `approvePairing(_:by:)` for typed details and for Quick Tunnel |
| `LINE-1` | Low | Client reconnect | A first connection that waited for the network counted as the open Mac, and it was able to become a Session with nobody in the app | Count only a Session that dropped (`returnsToAVisit`), and let a first connection wait for the return of the person |

`PHONE-2` said that a device with no camera keeps the camera question open. This cannot happen, because each iPhone and iPad that Vetro supports has a camera. The Client now reads the camera state from one source, `CameraAccess`.

## Limits

- `HOST-1`, `HOST-2`, and `HOST-3` need a program that macOS already permits to send events. The threat model of `docs/reference/b06-s1-security-audit.md` does not count such a program as an adversary.
- A press by VoiceOver or Switch Control counts as a hand.
- `PHONE-1`, `HOST-1`, `HOST-2`, and `HOST-3` are older than this range.

## Verification

| Finding | Control | Regression suite |
|---|---|---|
| `PHONE-1` | `privacy-lower-known-person`, `privacy-lower-each-mac`, `privacy-lower-cover` | `apps/ClientAppleTests/PrivacyKnownPersonTests.swift` |
| `HOST-1` | `biometric-reconfirm-hand`, `hand-old-click` | `apps/HostMacTests/HostAnswerByHandTests.swift` |
| `HOST-2` | `desktop-skill-typed-hand` | `apps/HostMacTests/DesktopSkillRecorderHandTests.swift` |
| `HOST-3` | `host-pair-hand` | `apps/HostMacTests/HostAnswerByHandTests.swift` |
| `LINE-1` | `start-first-dial-waits`, `start-first-dial-ends` | `apps/ClientAppleTests/ClientSessionEndCardTests.swift` |
