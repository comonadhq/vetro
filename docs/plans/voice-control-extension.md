---
plan: voice-control-extension
tier: standard
status: active
home: repo
tracker: none
delegate: off
checkpoints: report
owner-gates: [production merge, hosted migration, money, legal, accounts, secrets, client messages, destructive resets]
execute: S2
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
agg  Conversation @ Sources/Commander/Conversation.swift: Conversation
inv  VG1 Conversation: deictic grounding freezes pointer or touch at first cue and skips protected apps
inv  VG2 Conversation: Accessibility tree cache invalidates on input, window change or 1.5 s TTL
inv  VG3 Conversation: tied named targets always ask instead of guessing
inv  VG4 Conversation: interactive Show me how guides advance only on real hardware completion
step detectCue : Spoken -> Eff<never, never, DeicticCue>
step resolveTarget : (Query, Candidates) -> Eff<never, never, NamedTargetResolution>
step readCached : FrontApp -> Eff<never, never, ScreenLook>
law  L1 VG1 frozen grounding refuses focus drift or protected apps       check: prop voice-live-grounding
law  L2 VG2 cache returns fresh controls after input or window mutation  check: prop voice-ax-cache-fresh
law  L3 VG3 ties in Finder, windows or Spotlight yield ambiguous choices check: prop voice-target-ties
law  L4 VG4 synthetic clicks never advance Show me how guide steps       check: prop voice-guide-hardware
rung R3
```

## Sessions

### S1 Voice pipeline resilience, safety guards, instant navigation and session undo

State. done
Lane. a

### S2 Live grounding, cached Accessibility reads, Client touch unification and interactive guides

State. now
Depends on. S1.
Exit.
- Given a partial "this", "these" or "here" token, then pointer, selection and window context freeze at utterance start and show a live grounding subtitle.
- Given repeated Accessibility lookups within 1.5 seconds with no input or window change, then the cached tree satisfies reads without returning stale controls after input.
- Given ambiguous Finder, window or Spotlight targets, then Vetro asks for clarification instead of guessing ties.
- Given a Client touch question under ADR 0032, then Host keeps a transient touch anchor with no extra wire data.
- Given a "Show me how" sequence, then click-through highlights follow each step and advance automatically on real user completion.
Proof. `swift test -Xswiftc -warnings-as-errors && swiftlint lint --strict && swiftformat --lint .`

| # | Step | Wave | Lane | Files | Covers | Exit | Proof | Checkpoint |
|---|---|---|---|---|---|---|---|---|
| 1 | Add pure deictic cue detector, grounding model, ambiguity-safe target resolver and AX tree cache | W1 | a | Sources/Commander/DeicticGrounding.swift#detectCue, Sources/Commander/NamedTargetResolver.swift#resolveTarget, Sources/AccessibilityReader/ScreenCache.swift#readCached, Sources/AccessibilityReader/AccessibilityReader.swift, Sources/AccessibilityReader/AccessibilityReader+Screen.swift, Tests/CommanderTests/GroundingAndTargetsTests.swift, Tests/AccessibilityReaderTests/ScreenCacheTests.swift | D5 | Deictic detection, tie-safe ranking and 1.5 s cache invalidation pass package unit and law tests | `swift test -Xswiftc -warnings-as-errors --filter "CommanderTests\|AccessibilityReaderTests"` | report |
| 2 | Wire HostMac live grounding subtitle, Client touch anchor unification, named target disambiguation and interactive click-through guides | W2 | a | apps/HostMac/Ask/DesktopGrounding.swift, apps/HostMac/Ask/DesktopNamedTargets.swift, apps/HostMac/Ask/DesktopGuide.swift, apps/HostMac/Ask/DesktopAsk.swift, apps/HostMac/Ask/DesktopHandsFree.swift, apps/HostMac/Ask/DesktopListening.swift, apps/HostMac/Ask/DesktopLookup.swift, apps/HostMac/Ask/DesktopStepResult.swift, apps/HostMac/Ask/DesktopTalk.swift, apps/HostMac/State/HostSessionController+PointKind.swift, apps/HostMac/UI/DesktopTalkView.swift, apps/HostMac/UI/DesktopAskWindow.swift, apps/HostMac/UI/DesktopAskView.swift, apps/HostMacTests/DesktopGroundingAndGuideTests.swift | D5 | Early grounding, Client touch anchor, tie disambiguation and hardware-only guide auto-advance pass Host tests | `swift test -Xswiftc -warnings-as-errors && swiftlint lint --strict` | report |

### S3 Watch-and-Learn code-free Skill recorder and scored AXLocator

State. next
Depends on. S2.
Exit.
- Given a demonstration started by shortcut or voice, then synthetic events, protected apps and Secure Input fields are excluded from recording.
- Given repeated literal text inputs during demonstration, then the compiler extracts `{slot}` placeholders and emits digest-verified code-free Skill JSON.
- Given a shifted or slightly renamed Accessibility control, then deterministic multi-signal `AXLocator` scoring resolves unique matches without private window SPIs and asks on ties.
Proof. `swift test -Xswiftc -warnings-as-errors && swiftlint lint --strict && swiftformat --lint .`

### S4 On-device speaker verification, phrase calibration, encrypted Client voice remote and optional engines

State. later
Depends on. S3.
Fog. Speaker verification must run fully on device with voiceprints in the Data Protection Keychain and zero retained enrollment audio, gating only D9 unasked steps. Client voice remote must ride inside `Noise_IKpsk2` and preserve per-step Approval rules. Optional speech and planner backends must stay opt-in and bounded by the `Order` allowlist.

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
