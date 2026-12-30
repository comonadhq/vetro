---
plan: voice-control-extension
tier: standard
status: active
home: repo
tracker: none
delegate: off
checkpoints: report
owner-gates: [production merge, hosted migration, money, legal, accounts, secrets, client messages, destructive resets]
execute: S3
reviewed: 2026-12-29
terms: [Host, Client, Session, Approval, Ask Step, Conversation, Capability, Skill, Command Model]
---

# Extend voice control with fast hands-free response, live grounding, learned skills and voice remote

Ask on the Mac runs a hands-free Conversation with follow-ups, Skills and optional approvals for destructive steps only.
The Host still mutes the microphone while speaking, lacks an instant undo ledger and cannot record new Skills from demonstration.
This plan delivers four sequential pull requests that improve responsiveness, live context grounding, code-free Skill recording and optional speaker verification with encrypted Client voice control.

## Context

- `docs/adr/0033-a-conversation-on-the-mac.md` defines the Conversation, hand-only Approvals, Skills with no code and the D9 split for known steps.
- `apps/HostMac/Ask/DesktopHandsFree.swift` clears `talk.ear` while `readingAnswer` is true, so a person cannot speak to interrupt a reply.
- `apps/HostMac/Ask/DesktopPreferences.swift` tracks `MacAudioInput` silence and voice floor, while `DesktopSpeech.swift` handles Apple Speech and Whisper Base.
- `Sources/Commander` holds pure command parsing, follow-ups, Capabilities and Skills, while `Sources/AskEngine/UnaskedStep.swift` enforces D9 safety rules.
- `apps/HostMac/Ask/DesktopRecovery.swift` watches hardware takeover during review phases, and `apps/HostMac/UI/DesktopAskWindow.swift` draws highlights and the floating bar.
- `Sources/AccessibilityReader` reads window controls and menus on demand without a short-lived cache or multi-signal locator scoring.

## Goal

Goal. Make Mac voice control feel immediate and reliable across navigation, grounding, repeatable workflows and remote voice sessions without weakening Approval or privacy boundaries.
Decision. Can Vetro add barge-in, safety guards, live grounding, recorded code-free Skills and encrypted voice remote while keeping every ADR 0022 and ADR 0033 invariant intact?
Done when. All four pull requests pass package tests, Host and Client tests, fuzzing, lint, format, ADR checks and independent review with 0 unapproved destructive steps.

## Scope

- In. Echo-filtered barge-in, audio-route recovery, mic health notices and speculative pause probing (`S1`).
- In. Safe instant navigation grammar, hardware takeover, double Escape halt, focus drift guard and session undo ledger (`S1`).
- In. Early pointer and selection grounding for "this" requests, live grounding subtitle and cached Accessibility reads (`S2`).
- In. Ambiguity-safe named targets, Client touch grounding and auto-advancing click-through guides (`S2`).
- In. Watch-and-Learn Skill recorder emitting code-free JSON Skills with `{slot}` extraction, protected-app exclusion, review UI and scored `AXLocator` matching (`S3`).
- In. Optional on-device speaker verification for D9 unasked steps, 3-line phrase calibration and encrypted Client voice conversation (`S4`).
- In. Optional opt-in speech and planner backends bounded by the `Order` allowlist (`S4`).
- Out. Bypassing FileVault, Secure Input, password fields or macOS authorization dialogs.
- Out. Executable scripts, AppleScript or fixed secrets inside a Skill file.
- Out. Voice Approvals for destructive steps or private window SPIs.

## Decisions

| # | Kind | Decision | Rejected | Door | Settled | Record |
|---|---|---|---|---|---|---|
| D1 | rule | Keep the microphone live during spoken replies and drop echoed transcripts while letting stop words interrupt immediately | Mute the microphone until speech ends | two-way | user R1 | ADR 0033 D5 |
| D2 | rule | Allow reversible navigation, scroll magnitude and standard directory opens under D9, while close tab, paste, cut, delete and raw chords always ask | Auto-run every keyboard shortcut | two-way | user R1 | ADR 0033 D9 |
| D3 | rule | Keep a session-only undo ledger in memory and clear it on lock, Secure Input, Session start or bar close | Persist undo history on disk | two-way | user R1 | plan |
| D4 | rule | Pause multi-step voice work on hardware input, frontmost app or window focus drift, or double Escape within 1 second | Continue executing steps after focus moves | two-way | user R1 | plan |
| D5 | tech | Cache Accessibility trees off the main thread for up to 1.5 seconds and invalidate on input or window change | Re-scan Accessibility on every partial word | two-way | user R1 | plan |
| D6 | rule | Compile Watch-and-Learn demonstrations into digest-verified code-free Skill JSON while excluding protected apps and password fields | Record raw coordinates or scripts | two-way | user R1 | ADR 0033 D7 |
| D7 | rule | Store optional voiceprints in the Data Protection Keychain, discard raw enrollment audio and gate only D9 unasked steps | Use voiceprints to approve destructive steps | two-way | user R1 | ADR 0033 D4 |

## Domain and effects

```domain
context Host
agg  Skill @ Sources/Commander/Skill.swift: Skill
inv  VS1 Skill: recorded demonstrations exclude synthetic events, protected apps and Secure Input fields
inv  VS2 Skill: compiled Skill JSON contains code-free Capabilities and {slot} placeholders with zero fixed typed text
inv  VS3 Skill: AXLocator matches controls by public attributes only and refuses ambiguous ties
step matchLocator : (AXLocator, ScreenLook) -> Eff<never, never, AXLocatorMatch>
step compileSkill : (Name, Events) -> Eff<never, never, CompiledSkill>
law  L1 VS1 synthetic, protected-app and Secure Input events never enter drafts  check: prop voice-skill-recorder-safe
law  L2 VS2 repeated literal text extracts shared {slot} and round-trips Skill  check: prop voice-skill-slots
law  L3 VS3 shifted controls resolve uniquely and ties refuse without private SPI  check: prop voice-ax-locator
rung R3
```

## Sessions

### S1 Voice pipeline resilience, safety guards, instant navigation and session undo

State. done
Lane. a

### S2 Live grounding, cached Accessibility reads, Client touch unification and interactive guides

State. done
Lane. a

### S3 Watch-and-Learn code-free Skill recorder and scored AXLocator

State. now
Depends on. S2.
Exit.
- Given a demonstration started by shortcut or voice, then synthetic events, protected apps and Secure Input fields are excluded from recording.
- Given repeated literal text inputs during demonstration, then the compiler extracts `{slot}` placeholders and emits digest-verified code-free Skill JSON.
- Given a shifted or slightly renamed Accessibility control, then deterministic multi-signal `AXLocator` scoring resolves unique matches without private window SPIs and asks on ties.
Proof. `swift test -Xswiftc -warnings-as-errors && swiftlint lint --strict && swiftformat --lint .`

| # | Step | Wave | Lane | Files | Covers | Exit | Proof | Checkpoint |
|---|---|---|---|---|---|---|---|---|
| 1 | Add deterministic AXLocator scoring and pure Watch-and-Learn SkillRecorder compiler | W1 | a | Sources/AccessibilityReader/AXLocator.swift#matchLocator, Sources/AccessibilityReader/ScreenPart.swift, Sources/AccessibilityReader/SystemAccessibilityPort+Screen.swift, Sources/AccessibilityReader/AccessibilityReader+Screen.swift, Sources/Commander/SkillRecorder.swift#compileSkill, Tests/AccessibilityReaderTests/AXLocatorTests.swift, Tests/CommanderTests/SkillRecorderTests.swift | D6 | Scored AXLocator matching and code-free Skill JSON compilation with `{slot}` extraction pass unit and law tests | `swift test -Xswiftc -warnings-as-errors --filter "AXLocatorTests\|SkillRecorderTests"` | report |
| 2 | Wire HostMac Watch-and-Learn recorder, shortcut, voice triggers and hand-reviewed Skill saving | W2 | a | apps/HostMac/Ask/DesktopSkillRecorder.swift, apps/HostMac/Ask/DesktopShortcut.swift, apps/HostMac/Ask/DesktopAsk.swift, apps/HostMac/Ask/DesktopHandsFree.swift, apps/HostMac/Ask/DesktopTalk.swift, apps/HostMac/UI/DesktopAskWindow.swift, apps/HostMac/UI/DesktopSkillRecorderView.swift, apps/HostMac/UI/DesktopAskView.swift, apps/HostMac/UI/Settings/DesktopSkillRows.swift, apps/HostMacTests/DesktopSkillRecorderTests.swift | D6 | Watch-and-Learn recording, security-boundary aborts, review editing and digest-verified saving into DesktopSkills pass Host tests | `swift test -Xswiftc -warnings-as-errors && swiftlint lint --strict` | report |

### S4 On-device speaker verification, phrase calibration, encrypted Client voice remote and optional engines

State. next
Depends on. S3.
Exit.
- Given speaker verification with 3-line enrollment, then Keychain voiceprints discard raw audio and gate only D9 unasked steps.
- Given 3-line phrase calibration, then personal command aliases improve recognition without storing raw audio.
- Given an active encrypted Client session over `Noise_IKpsk2`, then remote voice conversation preserves per-step Approval rules and passes Host and Client tests.
- Given optional opt-in speech or planner backends, then every action stays strictly bounded by the `Order` allowlist.
Proof. `swift test -Xswiftc -warnings-as-errors && swiftlint lint --strict && swiftformat --lint .`

## How each step runs

- Run SwiftPM and Xcode builds sequentially using repository conventions and zero concurrent builds.
- Keep `CryptoNoise`, `CoreProtocol`, `RateControl` and `TransportCore` free of UI and OS capture imports.
- Run all `AGENTS.md` checks and an independent review loop before opening each pull request.

## Proof

- `swift build -Xswiftc -warnings-as-errors`, `swift test -Xswiftc -warnings-as-errors`, billing-disabled `SessionStateMachineTests`, `VetroFuzz --iterations 25000 --seed 20261130`, `swiftlint lint --strict`, `swiftformat --lint .`, `astack check plan --all --strict` and `astack check adr --base main` pass on every pull request.
- Targeted `VetroHost` and `VetroClient` `xcodebuild test` suites pass for every modified app target.

## Premises

- P1. Transcript overlap filtering rejects acoustic echo from Mac speakers without blocking short stop words. Falsifier. More than 1 of 20 simulated echo phrases triggers a request or blocks "stop" in `S1`.
- P2. Caching Accessibility trees for 1.5 seconds with input invalidation removes duplicate scans without returning stale controls. Falsifier. A control press targets a changed window in `S2`.
- P3. Watch-and-Learn recordings cover common multi-step workflows using code-free Capabilities alone. Falsifier. Recorded demonstrations require raw scripts or unverified actions in `S3`.

## Risks

- An overly strict echo filter could drop a short user command that shares words with the reply. Keep stop phrases exempt and require high word or bigram overlap.
- An audio route change during listening could leave the tap stopped if recovery fails silently. Surface an explicit microphone notice after bounded retries.
- Session undo could confuse users if an app changed state after Vetro acted. Verify current window or state before undoing and clear the ledger on any security boundary.

## Unresolved questions

None.
