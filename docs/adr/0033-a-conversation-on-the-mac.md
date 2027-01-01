# 0033. A conversation on the Mac keeps its subject, and a skill names its steps

Status: Accepted
Date: 2026-12-28
Ticket: none
Supersedes: none
Amends: 0022
Amended by: 0037

## Context

Ask on the Mac takes one request and then forgets it. A person cannot say "put it on the right" after "open Notes". They start the microphone again for each request. A step for one app needs the exact name of each control.

Speech also changes the words. It drops quotes, adds a full stop and mishears names. A test with 100 spoken requests gave four wrong suggestions. One was a request to type, and three had misheard names.

ADR 0022 stays the base. A person approves each exact step, unless they choose the setting of D9.

## Decisions

### D1. The Mac keeps the subject of a conversation in memory

The Host keeps the last 12 requests and what they referred to: the app, the control, the field and the last step. It keeps them in memory only. Five quiet minutes, a lock, a password field, a Session, a closed bar or Ask turned off removes them.

### D2. A follow-up becomes explicit words before the Mac looks

"Put it on the left" becomes "Notes" and "Window on the left half". The card shows the request and what Vetro understood. The lookup, the review and the checks of ADR 0022 then run as for a typed request. When the subject is unclear, Vetro asks for a name and does nothing.

### D3. The person starts the microphone one time for a conversation

After the start, Vetro listens again after each step. "Stop", the shortcut, Escape, 45 quiet seconds, a lock, a password field or a Session ends it. The bar shows the live microphone the whole time. Speech and the command model are two settings.

### D4. An approval comes from a hand

A voice, a model, a screen and a skill never approve. At first, each step needs its own approval, also in a plan with app and window steps only. An approval needs a click or a key of this Mac, 0.7 seconds after the card changed. The Host refuses an event that another program sent. With VoiceOver or Switch Control on, the press of that service counts.

> Amended 2027-01-01: A click or a key counts for 2 seconds (`DesktopHand.eventLife`). Before, a program could press a button after the last real click of a person, and the Host took that click for its own. In these 2 seconds, a program that macOS permits to control the Mac can still do it. Vetro accepts this, because that program can also click in each other app. With VoiceOver or Switch Control on, Vetro does not look at the sender of an event that is older than 2 seconds, because a permitted program can press a button with no event at all.

### D5. A halt comes first

A request that starts with a word such as "stop" ends the open work, with all later steps. It never proposes a control that starts something, and it never turns a switch on.

### D6. Spoken text is one step with literal words

Words after "type" stay one step, also when they hold "then" or the name of a command. They go only into a field with the exact name that the person said. With no such field, the person chooses one. The card shows the exact text, and the person can edit it. The model gets no part of it.

### D7. A skill is a list of named steps, with no code

A skill file names its apps, its web sites and its permissions. A task has phrases and up to eight steps. Each step uses one named capability. The file cannot hold code, a key, a fixed text to type, a guarded name or a password app.

The person adds a skill after they see its apps, permissions and phrases. The Host keeps the digest, and a changed file does nothing. A step outside the listed apps stops.

The identifier decides which app it is, not the name in the file. The review shows the real name and the identifier, and the Host refuses a file with the name of a different app. A name cannot hold words that start a second step. The Host compares the action that waits for approval with the permissions of the file. A model never replaces a name of a skill.

### D8. A command model selects from steps that the words of the person permit

Rules and exact names come first. With a model, the Host makes a list of steps from the apps that the person named, the skills and the controls in view. The model selects from this list. Two answers in a different order must agree, and the plan must use each named app. The plan is a proposal, and D4 holds for each step. A step of a skill keeps the apps and the permissions of that skill in the plan.

### D9. The person can choose approvals for destructive steps only

The owner of this decision asked for it on 2026-12-29. **Ask for Approval** in the settings of the Mac starts at **Every step**. The person can change it to **Destructive steps only** after a page that names the risk. A voice, a tool, a model and another program cannot change it.

With this choice, a step runs with no approval only when Vetro knows it, nothing gets lost and the person can take it back:

- open or switch an app, bring a window forward, move a window and put it back, scroll
- open a web address that the person said or typed, when it carries no other words
- press a tab, a menu, a key of the Calculator or a button from `KnownSteps`, but not Close or Cancel
- change a switch, or add the words of the person at the end of a field
- use a menu command with a known name, or a command of a built-in skill in its own app

Each other step waits for the hand. The rule is a list of known steps, because a list of dangerous words is never complete. These steps always wait:

- an answer to a question of an app
- a part or a link of a web page
- a change of files
- a web search and each other address that sends words to a site
- a radio button, except for a known name or a view of the Calendar app
- All Clear in the Calculator and each other name that Vetro does not know

A control with a guarded word stays with the finger of the person (ADR 0022 D4).

A plan of a model waits for one choice of the person. A control that a model suggests gets a review when a voice picks it. A plan that comes from the rules starts at once. The limits of a skill, Show Only, the excluded apps, the checks before each step and the halt stay the same.

The setting does not reach a request from a phone or from a connected tool. Those keep one approval for each step. Each request keeps its origin. When a different program or an unknown source started it, each step waits, also after a later click of the person.

> Amended 2026-12-31: Words of a phone always wait for a hand on the Mac, also with this choice (ADR 0037 D5). Vetro reads no answer aloud while a phone is the microphone.

### D10. The names in the front window can help speech recognition

A switch lets Vetro give the names of native controls to the speech engine while the microphone is on. It starts off. Vetro never uses names from a web page, because a page can then change what Vetro hears.

> Amended 2026-12-29: The Host keeps the microphone live during spoken replies and drops echoed text. Stop words or a fresh request stop speech at once and give no approval. Under D9, reversible tab, history, zoom, scroll-magnitude and Finder directory commands run without a click. Close Tab, Close Window, Cut, Paste, Delete and Quit always wait for a hand. Hardware input, focused-window drift or double Escape within one second stops active multi-step voice work. Reversible Host steps stay in a session undo ledger in memory and clear on lock, Secure Input, Session start or a closed bar.

> Amended 2026-12-30: The Host freezes pointer or Finder selection targets when a request starts and caches Accessibility scans off the main thread for up to 1.5 seconds. Input or window drift clears the cache at once. Demonstration recording builds code-free Skills with named slots and digest checks while skipping protected apps and password fields. Optional on-device speaker checks save compact voice features in the Data Protection Keychain, discard raw audio and gate D9 unasked steps only. Three-line phrase calibration saves safe command aliases without saving audio. Encrypted Client voice requests travel over `Noise_IKpsk2`, keep per-step Approvals and never approve a step by voice. Optional speech and command model backends select only from the D8 allowlist and require two passes in reversed order to match.

> Amended 2026-12-31: Return also approves, but only while the Ask bar is the key window and no text field has the focus. One press approves one card, the 0.7 seconds of D4 stay, and a held key approves nothing. ⌃⇧↩ stays the key from each other app. The button shows the 0.7 seconds and the key that works. The last finished row offers Undo, and a click on it counts as a hand and opens a review.

> Amended 2026-12-31: The end of a talk after D3 says why. A microphone with no signal ends after 15 seconds. After a download or an interruption, Vetro never opens the microphone by itself. A protected app in front closes it at once. The calibration line of 30 December ends at a lock and after 10 seconds.

## Domain and effects

Terms. Host, Approval, Ask Step, Conversation, Skill, Command Model

```domain
context Host
agg  Conversation @ Sources/Commander/Conversation.swift: Conversation
inv  CV1 Conversation: a follow-up gets its own review and gives no approval
inv  CV2 Conversation: a skill step runs only in an app and with a permission of its file
inv  CV3 Conversation: spoken text never becomes a step
inv  CV4 Conversation: a step with no approval is known, loses nothing and starts on this Mac
step read : (Words, Subject) -> Eff<never, never, Reading>
law  L1 CV1 a voice gives 0 approvals          check: prop desktop-talk-consent
law  L2 CV2 a step outside the scope gives 0 changes  check: prop desktop-skill-scope
law  L3 CV3 dictated words give one step       check: prop desktop-talk-typing
law  L4 CV2 a planned skill step outside the scope gives 0 changes  check: prop desktop-skill-plan-scope
law  L5 CV4 an unknown step waits for the hand  check: prop desktop-approval-asks
law  L6 CV4 a phone and a tool keep each approval  check: prop desktop-approval-phone
law  L7 CV4 a request of a program starts 0 steps  check: prop desktop-approval-hand
law  L8 CV4 a halt ends a row and the words that wait  check: prop desktop-approval-stop
rung R2
```

## Consequences

- A conversation holds names of apps and controls, and typed words, for some minutes. Before, Ask kept nothing after a task.
- The microphone stays on between steps. A person nearby can change the proposal. They cannot approve it.
- With the choice of D9, a voice nearby or a video can also start a known step, such as a switch or a web address. The settings page says so before the change.
- With the choice of D9, a misheard value goes into the field at once. Vetro never presses Return, so the person can still correct it there.
- At first, a plan with four steps needs four approvals. The next card opens alone, so the hand stays on one key.
- The rules for follow-ups know English. Other languages keep exact names, menus and the present commands.
- A skill with the names of one app version can miss after an update. It then finds nothing.

## Alternatives considered

- One approval for a short plan of window steps. Rejected because D9 gives the same speed with a rule for each step.
- No approval for each step without a dangerous word. Rejected because a list of dangerous words is never complete.
- "Yes" as an approval. Rejected because a voice can come from a video or another person.
- Skills with scripts or shortcuts of macOS. Rejected because the Host cannot show or check what they do.
- Let the model write the plan as text. Rejected because text on the screen can then give orders.
