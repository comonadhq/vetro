# 0023. The phone names the known prompts of macOS, and Vetro types a password there only after a probe

Status: Accepted
Date: 2026-12-25
Ticket: #200
Supersedes: none
Amends: 0011, 0013, 0020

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

### D2. The phone gives a next step and no button

The message says what macOS asks and that the answer is on the Mac. Ask and a followed window never press a button of these prompts, because the programs are in `ProtectedApps.ownAnswers`. Vetro does not look for a way around Touch ID or a permission.

### D3. A typed password at a prompt waits for the probe

This version types nothing there. The function starts only when the probe shows that one path works, with `CGEvent` or with the virtual keyboard.

These rules hold when it starts:

1. It has its own opt-in, separate from the Lock Screen. It uses the password store of ADR 0013, and the same events erase it.
2. The request is an approval of ADR 0020 with its own subject. It needs a fresh Face ID for each prompt, with no time of grace.
3. The phone shows the full text of the prompt before Approve works. The person must see which app asks and for what.
4. The Host types only into a window of `SecurityAgent` that macOS itself runs. It examines the path and the signature of the process.
5. The Host looks again directly before it types. A new prompt, a changed text or a lost focus stops it.
6. The Host types one time, removes each virtual device at once, and writes a log line with no secret and no text of the prompt.

### D4. A password field of a normal app stays closed

`AGENTS.md` forbids a bypass of Secure Input outside the Lock Screen. A prompt of `SecurityAgent` needs this record as its exception, and only when `D3` starts. The owner decides on the exception then, because it changes `AGENTS.md`.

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
- `com.apple.UserNotificationCenter` shows also other questions of macOS, and `CoreServicesUIAgent` shows the progress of a check. The phone says "macOS shows a message" for this reason, and not "a permission" or "a question".
- A new version of macOS can move a prompt to another system app. Then the phone gives no message, and nothing else changes.

## Alternatives considered

- A typed password with no probe first. Rejected because a password can then arrive in a wrong window.
- One opt-in for the Lock Screen and the prompts. Rejected because a prompt gives an app new rights, and the Lock Screen does not.
- Read the prompt with Accessibility for the message of `D1`. Rejected because the kind is enough, and less reading is better.
