---
plan: mac-conversation
tier: standard
status: draft
home: repo
tracker: none
delegate: off
checkpoints: report
owner-gates: [production merge, hosted migration, money, legal, accounts, secrets, client messages, destructive resets]
execute: none
reviewed: 2026-12-29
terms: [Host, Client, Pairing, Session, Approval, Ask Step, Conversation, Capability, Skill, Command Model]
---

# A person talks to their Mac and approves each step by hand

Ask on the Mac takes one request and forgets it. This plan gives it a memory, follow-ups, skills for apps and a microphone that stays on between steps.
Each exact step keeps its own Approval. The work stays out of the 1.0 release and off the remote.

## Context

- The leading thread gave the goal of the owner and the rules for approvals, literal text and halts. The owner gave no direct answer here yet.
- The code for `S1` is in local commits on the branch `alex/voice/mac-computer-use`. Nobody pushed it.
- The full Host suite passes with 1252 tests. The package tests, the self-hosted build and the lint checks pass too.
- 10 made voice requests reached the review card in 0.46 s (median) with Whisper Base and a sample window. The fixed pause before was 1.1 s.
- 11 whole tasks ran on a sample window with real Accessibility. 9 reached the goal and 2 stopped as they must.
- 100 requests that speech changed gave 83 right controls, 13 questions, 1 with no answer and 3 wrong suggestions. The older matcher gave 82, 14 and 4.
- Nobody tested a person who speaks, the skills in real apps or Apple Speech. The language files of Apple Speech are not on this Mac.
- `docs/adr/0033-a-conversation-on-the-mac.md` is Proposed. `docs/reference/desktop-conversation-contract.md` has the rules and the limits.

## Goal

Goal. A person speaks to the Mac in their own words and corrects it in the middle. They finish a request with several steps with one key.
Decision. Is a conversation with an Approval for each step fast and correct enough to ship after version 1.0?
Done when. 45 of 50 spoken requests in 5 real apps give the correct card in 1 second (median), with 0 unapproved steps (0 today).

## Scope

- In. The memory, the follow-ups, literal spoken text, the halt, the skills, the plan of the Command Model and the microphone loop on the Mac.
- In. Tests with a person, a real microphone, both speech engines and real apps with made data.
- In. A microphone of an iPhone through Continuity, and follow-ups for a request from the Client.
- Out. One Approval for more than one step, and an Approval by voice, by a model or by another program.
- Out. Skills with code, keys, scripts or a fixed text to type.
- Out. The 1.0 release, its pull request and each publication of this branch before the owner decides.
- Out. The voice of the Client in the audio lane of the Session (`docs/adr/0029-phone-microphone.md`).

## Decisions

| # | Kind | Decision | Rejected | Door | Settled | Record |
|---|---|---|---|---|---|---|
| D1 | goal | Make voice the first way to use Ask on the Mac, with typed requests beside it | A typed bar with dictation as an extra | two-way | delegated | plan |
| D2 | rule | Keep one Approval for each exact step, also in a plan with only app and window steps | One Approval for a short plan | two-way | delegated | ADR 0022 D2 |
| D3 | rule | Accept an Approval only from a click or a key of this Mac, 0.7 seconds after the card changed | A press that another program sends | two-way | delegated | plan |
| D4 | rule | Keep spoken text as one literal step with an exact preview that the person can edit | Divide it at "then" or let a model choose the field | two-way | delegated | plan |
| D5 | rule | A halt ends all later steps and never proposes a control that starts something | Match a halt as a normal request | two-way | delegated | plan |
| D6 | tech | Put the memory, the follow-ups, the skills and the plan rules in the pure module `Sources/Commander` | Add them to the Host app | two-way | delegated | plan |
| D7 | tech | Write a Skill as a JSON file with named Capabilities, a list of apps and a digest | Scripts or shortcuts of macOS | two-way | delegated | plan |
| D8 | tech | Use rules first. The Command Model then selects from a list that the words of the person permit | Let the model write the plan | two-way | delegated | plan |
| D9 | rule | Do not repeat single keys of a calculation, because the Calculator needs All Clear first | Repeat the last steps | two-way | evidence | branch `alex/release/rc10-integration` |

## Domain and effects

```domain
context Host
agg  Conversation @ Sources/Commander/Conversation.swift: Conversation
inv  CV1 Conversation: a follow-up starts no step without its own review
inv  CV2 Conversation: a skill step runs only in an app and with a permission of its file
inv  CV3 Conversation: spoken text never becomes a step
inv  CV4 Conversation: a lock, a password field, a Session or a closed bar removes the memory
step read : (Words, Subject) -> Eff<never, never, Reading>
step plan : Order -> Eff<never, never, CommandPlan>
law  L1 CV1 a voice gives 0 approvals  check: prop desktop-talk-consent
law  L2 CV2 a step outside the scope gives 0 changes  check: prop desktop-skill-scope
law  L3 CV3 dictated words give one step  check: prop desktop-talk-typing
law  L4 CV4 each end leaves 0 turns  check: prop desktop-talk-forget
rung R3
```

## Sessions

### S1 The conversation is in local commits, and each repo check passes

State. now
Depends on. None.
Baseline. The base commit of the branch has 0 files in `Sources/Commander`. 222 assistant tests of the Host passed there.
Exit.
- Given the full Host suite, then 0 tests fail, also for the code that changed after the last run [criterion:TALK-1].
- Given a voice, a model, a Skill or another program, then there are 0 approvals [criterion:TALK-2].
- Given a halt in a request with several steps, then 0 later steps run [criterion:TALK-3].
- Given spoken text with "then" and the name of a command, then one step holds the exact text [criterion:TALK-4].
- Given the diff, then it has 0 names of reference products and 0 changes to the release files.
- Given the branch, then it has three local commits and 0 pushes.
Proof. `swift test -Xswiftc -warnings-as-errors && swiftlint lint --strict && swiftformat --lint . && astack check spec-drift .astack/matrix.json`

| # | Step | Wave | Lane | Files | Covers | Exit | Proof | Checkpoint |
|---|---|---|---|---|---|---|---|---|
| 1 | Match spoken words with exact names in `AskEngine` | W1 | a | Sources/AskEngine/, Tests/AskEngineTests/ | D4, D5 | 517 sample requests give 0 wrong controls with no model | `swift test -Xswiftc -warnings-as-errors --filter AskEngineTests` | report |
| 2 | Add the `Commander` module | W1 | b | Sources/Commander/Interpreter.swift#read, Sources/Commander/Commander.swift#plan, Tests/CommanderTests/, Package.swift | D6, D7, D8, D9 | A changed or guarded Skill file gives 0 steps | `swift test -Xswiftc -warnings-as-errors --filter CommanderTests` | report |
| 3 | Repair each failure of the full Host suite | W2 | a | apps/HostMac/, apps/HostMacTests/, project.yml, Packages/VetroLocalModel/ | D1, D2, D3 | 0 failures, and pictures of each new card in light and dark | `xcodebuild test -project apps/Vetro.xcodeproj -scheme VetroHost -destination 'platform=macOS'` | approve ui |
| 4 | Measure the downloaded model as Command Model | W3 | a | docs/reference/desktop-conversation-contract.md, docs/adr/0033-a-conversation-on-the-mac.md, CONTEXT.md | D8 | The contract has a row for each model with the count of right plans | `astack check spec-drift .astack/matrix.json` | report |
| 5 | Make three local commits after the last checks | W4 | integrator | docs/plans/mac-conversation.md | D1 | Each check ends with 0, and `git status` shows 0 changes | `swift run -c release -Xswiftc -warnings-as-errors VetroFuzz --iterations 25000 --seed 20261130` | report |

### S2 A person speaks to the Mac in a room, and the numbers come from real speech

State. next
Depends on. S1.
Exit.
- Given 40 requests of a person, half with a headset, then the report has the count of right cards and the time for each.
- Given Apple Speech and Whisper Base, then each engine has its own row with the same requests.
- Given a video that plays on the Mac, then it causes 0 review cards in 5 minutes.
- Given "stop" while Vetro speaks, then the voice ends in 1 second or less.
- Given VoiceOver or Switch Control, then a person can approve a step, and another program still cannot.
Proof. `./scripts/run-ask-tasks.sh`

### S3 Each built-in Skill works in its real app with made data

State. later
Depends on. S1.
Fog. The menu names in Notes, Mail and Preview match the files of macOS 27.3. Nobody ran a Skill in a real app. The test needs a separate Mac user with no private data. The Finder and Safari names are only in English.

### S4 The Command Model gives fewer wrong suggestions on new requests

State. later
Depends on. S2.
Fog. The 16 goals and the 517 requests helped to write the rules, so they give no independent rate. Another person must write a new set of 100 requests. The 3 wrong suggestions came from misheard names. The names of the controls in the front window can help the speech engine, and question 3 decides about that.

### S5 A paired Client also understands a follow-up

State. later
Depends on. S2.
Fog. The Client hears and approves on its own screen today. The Host reads each request from it with no memory. A memory for a Session needs a rule for its end and a look at `docs/adr/0022-ask-finds-one-step-and-a-person-approves-it.md`. The Mac lists two iPhone microphones now, and nobody recorded with one.

### S6 The branch goes on top of the released version

State. later
Depends on. S2, S3.
Fog. The branch `alex/release/rc10-integration` changes the Calculator steps, in a file that this work also changes. The review loop of two rounds and the pull request start only after the owner decides about question 4.

## How each step runs

- Use the shared locks for each build and test. The release run goes first. Stop only processes of this checkout.
- Use made voices, made windows and made data. Do not open private documents, and send nothing.
- Work alone, with no delegation.

## Proof

- `swift test -Xswiftc -warnings-as-errors`, the full `VetroHost` scheme and `./scripts/run-ask-tasks.sh` pass on the branch.
- The contract has one row for each measurement, with its Mac, its engine and its limits.
- A person repeats the 50 requests of the goal on a second day and gets the same count, with a difference of 3 or less.

## Premises

- P1. An Approval for each step stays quick with one key. Falsifier. A person needs more than 2 seconds for an Approval in half of the steps of `S2`.
- P2. A pause of 360 ms is sufficient after a complete command. Falsifier. It cuts more than 2 of 40 requests in `S2`.
- P3. Menu names in a Skill stay the same in one version of macOS. Falsifier. A Skill finds nothing in `S3` with the correct language.

## Risks

- A person approves a wrong value that looks right, such as "free" for 3. The card shows the exact text, and the person can edit it.
- The microphone stays on between steps. The bar shows it, and 45 quiet seconds end it.
- A window can cover the review card. The Approval key works from each app, so the card must stay visible.

## Unresolved questions

1. Do you accept ADR 0033 with its limits? Recommended. Yes, because each step keeps its Approval, and the memory ends in five minutes (principle attack the premise). Rejected. Keep Ask with no memory, and "put it on the right" stays impossible. Settles. D1. Blocks. S6.
2. Is the conversation the first choice for the microphone, also for a person who never changed this setting? Recommended. Yes, because voice is the main way to use Ask. Rejected. Keep start and stop by hand, and a person must find the setting. Settles. D1. Blocks. S6.
3. Can Vetro read the names of the controls while the microphone is on, to help the speech engine? Recommended. Yes, as a switch that is off at first, because the 3 wrong suggestions came from misheard names. Rejected. Read them for each person at once, which reads more than a request needs. Settles. D8. Blocks. S4.
4. Does this work land after version 1.0? Recommended. Yes, because the release checks run now and `S2` needs a person. Rejected. Add it to 1.0, which opens the release again. Settles. D1. Blocks. S6.
