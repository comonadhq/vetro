# 0033. A conversation on the Mac keeps its subject, and a skill names its steps

Status: Proposed
Date: 2026-12-28
Ticket: none
Supersedes: none
Amends: 0022

## Context

Ask on the Mac takes one request and then forgets it. A person cannot say "put it on the right" after "open Notes". They start the microphone again for each request. A step for one app needs the exact name of each control.

Speech also changes the words. It drops quotes, adds a full stop and mishears names. A test with 100 spoken requests gave four wrong suggestions. One was a request to type, and three had misheard names.

ADR 0022 stays the base. A person approves each exact step.

## Decisions

### D1. The Mac keeps the subject of a conversation in memory

The Host keeps the last 12 requests and what they referred to: the app, the control, the field and the last step. It keeps them in memory only. Five quiet minutes, a lock, a password field, a Session, a closed bar or Ask turned off removes them.

### D2. A follow-up becomes explicit words before the Mac looks

"Put it on the left" becomes "Notes" and "Window on the left half". The card shows the request and what Vetro understood. The lookup, the review and the checks of ADR 0022 then run as for a typed request. When the subject is unclear, Vetro asks for a name and does nothing.

### D3. The person starts the microphone one time for a conversation

After the start, Vetro listens again after each step. "Stop", the shortcut, Escape, 45 quiet seconds, a lock, a password field or a Session ends it. The bar shows the live microphone the whole time. Speech and the command model are two settings.

### D4. Each step keeps its own approval by hand

A voice, a model, a screen and a skill never approve. This also holds for a plan with app and window steps only. An approval needs a click or a key of this Mac, 0.7 seconds after the card changed. The Host refuses an event that another program sent. With VoiceOver or Switch Control on, the press of that service counts.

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

## Domain and effects

Terms. Host, Approval, Ask Step, Conversation, Skill, Command Model

```domain
context Host
agg  Conversation @ Sources/Commander/Conversation.swift: Conversation
inv  CV1 Conversation: a follow-up starts no step without its own review
inv  CV2 Conversation: a skill step runs only in an app and with a permission of its file
inv  CV3 Conversation: spoken text never becomes a step
step read : (Words, Subject) -> Eff<never, never, Reading>
law  L1 CV1 a voice gives 0 approvals          check: prop desktop-talk-consent
law  L2 CV2 a step outside the scope gives 0 changes  check: prop desktop-skill-scope
law  L3 CV3 dictated words give one step       check: prop desktop-talk-typing
law  L4 CV2 a planned skill step outside the scope gives 0 changes  check: prop desktop-skill-plan-scope
rung R2
```

## Consequences

- A conversation holds names of apps and controls, and typed words, for some minutes. Before, Ask kept nothing after a task.
- The microphone stays on between steps. A person nearby can change the proposal. They cannot approve it.
- A plan with four steps still needs four approvals. The next card opens alone, so the hand stays on one key.
- The rules for follow-ups know English. Other languages keep exact names, menus and the present commands.
- A skill with the names of one app version can miss after an update. It then finds nothing.

## Alternatives considered

- One approval for a short plan of window steps. Rejected because ADR 0022 needs one approval for each exact step.
- "Yes" as an approval. Rejected because a voice can come from a video or another person.
- Skills with scripts or shortcuts of macOS. Rejected because the Host cannot show or check what they do.
- Let the model write the plan as text. Rejected because text on the screen can then give orders.
