# 0022. Ask finds one step on the screen, and a person approves it on the phone

Status: Accepted
Date: 2026-12-25
Ticket: #266
Supersedes: none
Amends: 0011, 0020
Amended by: 0033, 0034

## Context

A small task on the Mac needs many exact taps on a small picture. With Ask, a person writes what they want. The Mac finds the next step on the screen, and the phone shows it.

`docs/plans/vetro-v1/B23.md` holds the plan with its decisions `D2` to `D14`. `docs/reference/b23-ask-research.md` holds the research.

An approval lets the Mac act, and the finder of the step can be wrong. This record sets the limits.

## Decisions

### D1. Ask is off at first, and the Mac says what it reads

The owner turns Ask on in the settings of the Mac. A page tells them before that what the Mac reads, what stays on the Mac and what goes to the phone.

The Mac reads the front window only after a request of the phone. It reads the names, the kinds and the places of controls, and the text of an open question. It does not read a document, the text of a field or a password field. It keeps nothing after the task.

> Amended 2026-12-28: In 1.0, the person at the Mac can also start a request. Reading a document or a window image requires a separate choice on the Mac. Ask skips password fields.

> Amended 2026-12-27: in development builds the owner can also allow local text recognition on small unnamed buttons. Ask uses only the part of the shared picture inside each button. A single matching label shows a place to tap. It never authorizes a press or goes to a model.

### D2. A fresh Face ID or Touch ID starts a task, and each step needs one more tap

The phone runs the check before it sends the request. The check must match the biometrics of the Pairing (ADR 0017).

The step comes as a request of ADR 0020 with subject kind 3. This record changes one rule of ADR 0020 for this kind. A check that is not older than 120 seconds also counts for the step, so Do It needs no second Face ID. An older check needs a new one.

> Amended 2026-12-29: on the Mac, the person can choose approvals for destructive steps only (ADR 0033 D9). Each step of a request from a phone keeps the rule above.

> Amended 2027-01-01: ADR 0034 D1 takes the place of the 120 seconds. With one check for each visit, the check that starts the task also counts for its steps until the visit ends. With a check each time, as in Strict, Do It needs its own check.

### D3. Exact names come first, and the model only selects from a list

A request that holds the exact name of one control needs no model. In each other case, the built-in Apple model selects one name from the list of real names, or none. It writes no text, no key and no address.

The model answers two times, with the list in a different order. When the answers differ, the phone asks the person. The phone also asks when two controls fit, or when the Mac read only a part of the window.

A request with a refusal in its first words, such as "do not press", finds nothing.

> Amended 2026-12-25: for `#266`, three answers must agree. The third one gets the list from its middle. In the test with 200 own requests, two answers gave 5 wrong steps and three answers gave 3. With 100 unseen requests, three answers gave 6, and the plan permits 2. So this version gives Ask no model, and only an exact name finds a step.

> Amended 2026-12-27: development builds after 1.0. The owner may select Apple Intelligence or download a second local model. The 1.0 release stays on exact names. A model can suggest only observed controls. The person selects a suggestion before the Mac asks for approval. Show Only gives a highlight instead of an action.

> Amended 2026-12-27: the phone can hold up to five steps that the person supplied. Each step stays a separate task under D2. The phone waits for the result and a tap on Continue. It checks the person again before it sends the next request. A model cannot add a step or supply words to type. A new release still needs an independent evaluation.

> Amended 2026-12-25: for `#266`, the rule of `D4` is the other way around, because a list of dangerous words is never complete. The Mac does only a step that it knows as harmless. This is a text field, a tab, a menu, a switch, or a button with a full name from `KnownSteps`, such as Back or Next Page. Each other button is for the finger. In an open question, in a browser and in a window with web content, each button is for the finger. The same holds for each part of a web page, but not for its text field. A small list of dangerous words stays as a second guard for switches, menus and tabs.

> Amended 2026-12-25: for `#266`, the password apps and the terminals of `D4` are lists of known apps. `ProtectedApps.isNeverAsked` compares the start of the app ID, so a second version of an app also counts. The texts on the Mac and on the phone say "that Vetro knows".

> Amended 2026-12-28: ADR 0033 adds follow-ups, skills, a request to type with no quotes and the choice of a near name on the Mac. A near name is a choice for the person, not a step. A request to type never goes to a model.

### D4. Some steps stay with the finger of the person

`AskFinder.needsFinger` knows the words for send, delete, pay, publish, install and sign out in nine languages. The Mac never presses a control with such a word. In an open question with such a word, it presses no button. The phone shows the control in the picture, and the picture stays free for the touch or the click of the person.

A list of words can miss a word. The consent on the Mac says so, and the person looks at each step.

`ProtectedApps.neverAsked` lists the apps where Ask never works. They are terminals, System Settings, password apps, the prompts of macOS, the window of the own phone on the Mac, and Vetro.

### D5. The Mac does exactly the approved step, one time

The phone shows the app, the control, a frame in the picture and the full text to type. It says if an AI found the step, and if the control is a part of a web page.

The Mac refuses a control that is not in the picture or that another window covers. After the approval it reads the control and the open question again. The name, the kind, the state, the place and the text of the question must be equal. When the phone shows only one window, the control must be in that window. Then it acts inside the gate of a key press (`InputEngine.performWhenInputAllowed`).

Text comes only from the person. The Mac puts it into the field with no key press, so it never presses Return.

### D6. A task ends fast

These events end the task, and a later approval does nothing:

- Stop on the phone
- View-Only, a locked Mac, an open password field or a stop of the sharing
- an input of the person on the Mac picture
- a new picture, because the frame then marks another place
- 2 seconds with no sign of the phone. The phone sends a sign each half second in a task, on each route.

### D7. The log has the kind of the step, the app and the result

It has no request, no name of a control and no text of the person.

### D8. The numbers

Protocol version stays 11. `ProtocolFeatureSet` gets bit 29 (`ask`). `ControlMessage` gets tag 106 (`askRequest`) and tag 107 (`askState`).

> Amended 2026-12-27: In the development build, the person can start Ask from the Mac menu bar. A local request uses Accessibility in the front app. It needs no Pairing, Session or shared picture. The panel shows the app and the control. The person approves one step at a time. D3 and D4 still apply.

> Amended 2026-12-28: Vetro 1.0 includes Ask on the Mac without a phone. The person starts the microphone. Apple Speech and the optional Whisper Base download turn speech into text on the Mac. Neither engine needs a planning model. The optional "Hey Vetro" mode waits for the phrase only after the person starts the microphone.

> Amended 2026-12-28: Speech can select a numbered match, pause, resume or stop the review. A voice can come from another person or a speaker. A spoken choice therefore never counts as Approval. The person reviews the target and approves the step on the Mac.

> Amended 2026-12-27: the Mac checks the front app, the control, the lock and the permission again before it acts. Stop, a different app or a Session ends the local request. A phone cannot approve it. The biometric check and the signs of life in D2 and D6 still apply to every request from a phone.

> Amended 2026-12-27: the command to open Skydive in ChatGPT is a separate shortcut in a Session. The person selects a field in the signed app and checks the text on the phone. Only the text goes to the Mac. The person sends it in the app.

> Amended 2026-12-28: ADR 0033 keeps the subject of a conversation in the memory of the Mac for some minutes. It removes it at a lock, a password field, a Session or a closed bar.

## Domain and effects

Terms. Host, Client, Pairing, Session, Approval, Ask Step

```domain
context Host
agg  AskTask @ Sources/AskEngine/AskTask.swift: AskTask
inv  AK1 AskTask: the Host reads no screen before the check of the person
inv  AK2 AskTask: the Host does only the step that the person saw and approved, one time
inv  AK3 AskTask: a silent phone ends the task in 2 seconds
cap  AskModel [random] @ Sources/AskEngine/AskModel.swift: pick(read)
step find : (AskText, ScreenReading) -> Eff<AskModel, AskModelFailure, AskFinding>
step finish : (AskText, ScreenControl, ScreenReading) -> AskFinding
law  L1 AK1 no read before the check  check: tla AskTask.NoReadBeforeTheCheck
law  L2 AK2 only the approved step  check: tla AskTask.OnlyTheApprovedStep
law  L3 AK2 one step for one task  check: tla AskTask.OneStepForOneTask
law  L4 AK3 a silent phone ends the task  check: tla AskTask.ASilentPhoneEndsTheTask
rung R4
```

## Consequences

- A person can approve a wrong step. The approval stays necessary, also with a better model.
- The words of `D4` are a list. An app in a language outside the nine can have a dangerous button with no known word. The approval and the frame are the protection there.
- An app with no Accessibility names gives no step. Many web pages in browsers give their names only after a special request, and Vetro does not make it.
- The Mac cannot prove that Face ID ran (ADR 0020 D7).
- The next version of macOS can change the model. `AskModelReport` measures it again.

> Amended 2026-12-28: after a miss, the owner can ask the Mac development build for one page lookup. It checks the same window and title, filters out controls outside the page and restores the prior setting if it changed. Failure to restore the setting stops the request. D4 still applies. The phone and local tools cannot request this lookup.

## Alternatives considered

- A second Face ID for each step. Rejected because the check that starts the task is seconds old, and iPhone Mirroring needs a locked phone.
- Let the model write the text or the key. Rejected because text on the screen can then give orders.
- Press Return after typed text. Rejected because Return sends a message in many apps.
- Trust one answer of the model. Rejected because the test gave more wrong steps.
