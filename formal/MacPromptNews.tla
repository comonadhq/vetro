--------------------------- MODULE MacPromptNews ---------------------------
EXTENDS Naturals

CONSTANT Changes

VARIABLES
    prompt,
    locked,
    changes,
    sent,
    known,
    sentInALock

vars == <<prompt, locked, changes, sent, known, sentInALock>>

Prompts == 0..2

Now == IF locked THEN 0 ELSE prompt

TypeOK ==
    /\ prompt \in Prompts
    /\ locked \in BOOLEAN
    /\ changes \in 0..Changes
    /\ sent \in Prompts
    /\ known \in Prompts
    /\ sentInALock \in BOOLEAN

Init ==
    /\ prompt \in Prompts
    /\ locked = FALSE
    /\ changes = 0
    /\ sent = 0
    /\ known = 0
    /\ sentInALock = FALSE

ChangeThePrompt ==
    /\ changes < Changes
    /\ changes' = changes + 1
    /\ \E next \in Prompts \ {prompt} : prompt' = next
    /\ UNCHANGED <<locked, sent, known, sentInALock>>

ChangeTheLock ==
    /\ changes < Changes
    /\ changes' = changes + 1
    /\ locked' = ~locked
    /\ UNCHANGED <<prompt, sent, known, sentInALock>>

LookAgain ==
    /\ Now # sent
    /\ sent' = Now
    /\ sentInALock' = (sentInALock \/ (locked /\ sent' # 0))
    /\ UNCHANGED <<prompt, locked, changes, known>>

TellThePhone ==
    /\ known # sent
    /\ known' = sent
    /\ UNCHANGED <<prompt, locked, changes, sent, sentInALock>>

Rest ==
    /\ changes = Changes
    /\ UNCHANGED vars

Next ==
    \/ ChangeThePrompt
    \/ ChangeTheLock
    \/ LookAgain
    \/ TellThePhone
    \/ Rest

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(LookAgain)
    /\ WF_vars(TellThePhone)

NoNewsWhileLocked == ~sentInALock

ThePhoneLearnsThePrompt == <>[](known = Now)

=============================================================================
