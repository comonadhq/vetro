# 0020. The Mac asks for one exact action, and a person approves it on the phone with fresh biometrics

Status: Accepted
Date: 2026-12-24
Ticket: #246, #245, #266, #199, #200
Supersedes: none
Amends: 0011, 0017
Amended by: 0021, 0022, 0023

## Context

Five planned functions need an answer of a person who is not at the Mac:

- a coding agent asks for a permission (`#246`)
- an app dialog waits for a button (`#245`)
- Ask found the next step (`#266`)
- the Mac calls a phone with a closed app (`#199`)
- macOS asks for a password (`#200`)

With one message for each function, five sets of rules for time, replay and Face ID must stay equal. Vetro has such rules only for the unlock request of ADR 0013. There, the phone asks first. In these five cases, the Mac asks first.

`docs/plans/vetro-v1/B23.md` D6 and D10 already give three rules:

- An approval is a typed message.
- A tap on the picture is no approval.
- A fresh Face ID or Touch ID is necessary.

> Amended 2026-12-24: `#245` needs no approval in an open Session. The phone already controls the Mac there, and a button of a dialog is one press on the picture. The press uses the input gate and the log. A press with no open Session still needs an approval of this ADR, and `#199` brings it.

> Amended 2026-12-25: `#199` adds an alert for a closed app, and no new way to approve. With no Session, the Mac can send a sealed record to each paired phone and wait 60 seconds. A phone that connects gets the same request in its Session. The alert has a fixed text and no answer button. An approval needs Face ID, and each answer needs a Session. The transport is a port. This version has no transport, so it sends no alert. The contract is `docs/reference/approval-alert-contract.md`.

> Amended 2026-12-28: With the signed profile, the Host sends sealed alerts through the private CloudKit database of the same Apple Account. Both devices must opt in. The notification opens Vetro. Only the Session carries the request and the answer. The rules for biometrics stay the same.

> Amended 2026-12-30: The owner authorized remote approval and dismissal of macOS permission and system dialogs in ADR 0023. `ApprovalSubject` adds `.macPrompt(MacPromptApproval)` on subject byte 4 under bit 47 (`macPromptApprovals`). `HostApprovalDesk` accepts an optional denial handler so an explicit client denial can click the dialog's Don't Allow or Cancel button after checking pairing, live dialog validity, and the audit log. Sealed `CloudAlert` records still carry 0 prompt text and 25 bytes, while the iOS notification category `vetro.mac.prompt` attaches foreground `Allow`, `Don't Allow`, and `Show Mac` actions. Tapping `Allow` opens Vetro, connects to the Mac, shows the exact prompt card or starts biometric password fill, and still requires fresh `PairingBiometrics` inside the encrypted Session before any Mac action runs. Tapping `Don't Allow` opens Vetro, connects to the Mac, and sends `.denied` for the arriving approval request.

## Decisions

### D1. One request holds one exact subject, a single-use value and a short time

Protocol version stays 11. `ProtocolFeatureSet` gets bit 26 (`approvals`). `ControlMessage` gets three tags:

- Tag 100 (`approvalRequest`, Host to Client): request ID, 32 random bytes, the seconds that are left, and the subject.
- Tag 101 (`approvalAnswer`, Client to Host): request ID, the same 32 bytes, and `approved` or `denied`.
- Tag 102 (`approvalEnded`, Host to Client): request ID and how the request ended.

The subject is a closed enum. Each function adds its own case and its own feature bit. The first subject is a test that the owner sends from the settings of the Mac, and it does nothing.

The time is a number of seconds and not a moment, because the clocks of the two devices differ. Each side counts with a clock that nobody can set. The Host decides.

### D2. The Host acts one time, and only when everything is still true

`ApprovalLedger` holds one open request. The first answer to it is the only one. The answer must come from the same Session and the same key with the same 32 bytes. A wrong answer ends the request with no action. A late answer to an earlier request does not touch the open one.

After an approval, the Host does these steps in this order:

1. It makes sure that the phone is still paired and that View-Only is off.
2. It writes a log line. With no log line, it stops.
3. It looks again, with no wait before the action.
4. It does the action one time and writes the result.

These events are refusals:

- a denial, or 120 seconds with no answer
- the end of the Session
- View-Only, or a stop of the sharing
- a removed Pairing

The removal of a Pairing ends the request before the Host waits for anything else.

A connection that ends before the action stops the action, also after the approval.

> Amended 2026-12-25: for `#246`, the action starts in the time of the request. The end of the 120 seconds is also a refusal after an approval. It ends the wait for the Keychain in step 1 and for the log in step 2. The Host then writes `expired`, tells the phone and can ask again. A log line that comes late gets the same end. Step 3 also looks at the time.

### D3. Each approval needs a fresh match with the biometrics of the Pairing, on iPhone and iPad

The Client asks for Face ID or Touch ID with no passcode and no reuse of an earlier match. ADR 0017 applies: the faces or fingers must be the ones of the Pairing. The Client now reads and saves this state on an iPad too. Only the Mac unlock of ADR 0013 stays on iPhone.

A denial needs no match. A cancelled or failed match sends nothing, and the person can try again until the time ends.

> Amended 2026-12-31: `SessionBiometricTrust` applies `MacActionBiometricPolicy` (`oncePerSession` by default) to approvals inside an open foreground Session. In `oncePerSession`, one foreground biometric unlock or check covers later approvals until Vetro backgrounds or locks, while `PairingBiometrics == .same` stays enforced. On `.macPrompt` cards, `ApprovalStripView` shows inline Allow and Don't Allow buttons next to the live Mac dialog, while `.test` and `.agentCommand` requests keep their Review-first flow.
>
> Amended 2026-12-31 (delta audit): Tapping `Allow` on a `CloudAlert` password-prompt notification opens the live prompt notice without triggering blind password fill. `ApprovalStripView` enforces a 0.6 s settling delay (`stripAnswersFrom`), shows inline Allow only when the full prompt text fits without truncation (falling back to Review otherwise), and blocks answers during active `TouchRestView` touches. On the Host, `SystemMacPromptInspector` selects the frontmost window by Z-order, stops after one successful `AXPress`, verifies unchanged window frame, contained button bounds, and unoccluded hit-test ownership via `PointOwner`, and releases held inputs before clicking. `UserNotificationCenter` remains banner-only (`supportsRemoteDialogAction = false`).

### D4. The person decides about the request that they read

The Client never changes a shown request into a different one. The answer goes out only for the request that the person tapped, and only while it still shows. A tap on the Mac picture is never an approval.

When the connection ends after an approval, the Client says that it does not know the result. It never says that nothing happened. After a denial it says so, because a denial never acts.

> Amended 2026-12-26: for `#246`, Approve waits until the end of the text was on the screen, for each kind of request. Before, only a command and a text for a field had this rule. When all of the text fits, nothing changes. Deny works at once.

### D5. The log holds the kind, the result and the phone, and no content

Each line holds these values:

- the kind of request and the result
- the name of the Pairing and the SHA-256 fingerprint of its key
- the Session ID and the request ID

It holds no command, no title and no text of a person. Approvals have their own log folder, so other lines cannot push them out.

### D6. The approval and the unlock request share two rules

`SingleUseChallenge` holds the value, the phone, the age and the comparison in constant time. `SlidingWindow` holds the limits for each minute. The unlock request keeps its own tags, its 3 attempts and its rule that each answer ends the challenge.

### D7. What an approval does not protect

1. The Host cannot prove that Face ID ran. A person who copied the key of a phone can send `approved`. The protections are an opt-in for each function, the log, View-Only and the removal of the Pairing.
2. Software on the Mac can send many requests to make a person tired. The Host asks 10 times in 60 seconds at most. A function where a program starts the request adds its own limit after refusals.
3. An approval gives no right to pass FileVault, Secure Input or the Lock Screen. A function that uses the screen or the input also passes the input gate. An answer that needs neither, such as the test, also works while the screen of the Mac is locked.

## Domain and effects

Terms. Host, Client, Pairing, Session, Approval

```domain
context Protocol
agg  ApprovalLedger @ Sources/CoreProtocol/ApprovalLedger.swift: ApprovalLedger
inv  AP1 ApprovalLedger: one request gives one action at most, and only after its own approval
inv  AP2 ApprovalLedger: a refusal, a late answer or a lost right gives 0 actions
inv  AP3 ApprovalLedger: the log holds a line before each action, and no content of a request
cap  ApprovalAudit [fs-write] @ apps/HostMac/Care/HostAuditLog.swift: record(write)
step open : (ApprovalRequest, ChallengeHolder) -> Eff<never, ApprovalRefusal, ApprovalLedger>
step take : (ApprovalAnswer, ChallengeHolder) -> ApprovalVerdict
law  L1 AP1 each request acts one time at most  check: tla ApprovalSafety.EachRequestActsOnce
law  L2 AP2 no action after the right ended  check: tla ApprovalSafety.NoActAfterTheRightEnds
law  L3 AP3 each action has a line before it  check: tla ApprovalSafety.EachActHasALineBefore
law  L4 AP1 an answer to another request gives no approval  check: prop approval-late-answer
rung R4
```

## Consequences

- Each later function adds one subject, one text on the phone and one action on the Mac. It adds no new rules for replay, time or Face ID.
- Until `#199` has its sender, a request reaches a phone only in an open Session with Vetro on the screen. The Mac and the phone say so.

> Amended 2027-01-01: `#199` is closed. The Mac app sends the alert now. `docs/reference/approval-alert-contract.md` has the rules, and rows E2, E3, R3 and R4 of `docs/reference/first-day-device-walk.md` hold the look on real devices.
- An iPad from an earlier Pairing needs one new Pairing before its first approval. It can deny before that.
- A person who adds a face or a finger pairs each Mac again before the next approval.

## Alternatives considered

- One pair of messages for each function. Rejected because each copy of the rules can get its own fault.
- Move the unlock request into the new messages. Rejected because the phone starts it, no person needs to read a subject, and its present messages work.
- A signature by a key in the Secure Enclave that opens only with the biometrics of the Pairing. It closes point 1 of D7. Not in this version, because each Pairing must then exchange a second key, and only real devices can prove it.
- Approve with one tap and no Face ID for small requests. Rejected because software on the Mac can tap an iPhone that the Mac mirrors.
