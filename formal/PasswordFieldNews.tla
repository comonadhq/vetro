------------------------- MODULE PasswordFieldNews -------------------------
EXTENDS Naturals

CONSTANT Changes

VARIABLES
    fieldOpen,
    locked,
    changes,
    sent,
    known,
    held,
    wrongInput

vars == <<fieldOpen, locked, changes, sent, known, held, wrongInput>>

Reasons == {"none", "locked", "field"}

Reason == IF locked THEN "locked" ELSE IF fieldOpen THEN "field" ELSE "none"

TypeOK ==
    /\ fieldOpen \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ changes \in 0..Changes
    /\ sent \in Reasons
    /\ known \in Reasons
    /\ held \in BOOLEAN
    /\ wrongInput \in BOOLEAN

Init ==
    /\ fieldOpen \in BOOLEAN
    /\ locked = FALSE
    /\ changes = 0
    /\ sent = "none"
    /\ known = "none"
    /\ held = FALSE
    /\ wrongInput = FALSE

ChangeTheField ==
    /\ changes < Changes
    /\ changes' = changes + 1
    /\ fieldOpen' = ~fieldOpen
    /\ UNCHANGED <<locked, sent, known, held, wrongInput>>

ChangeTheLock ==
    /\ changes < Changes
    /\ changes' = changes + 1
    /\ locked' = ~locked
    /\ UNCHANGED <<fieldOpen, sent, known, held, wrongInput>>

PressAKey ==
    /\ held' = (held \/ Reason = "none")
    /\ wrongInput' = (wrongInput \/ (held' /\ ~held /\ Reason # "none"))
    /\ sent' = IF Reason = "none" THEN "none" ELSE sent
    /\ UNCHANGED <<fieldOpen, locked, changes, known>>

LookAgain ==
    /\ Reason # sent
    /\ sent' = Reason
    /\ held' = (held /\ Reason = "none")
    /\ UNCHANGED <<fieldOpen, locked, changes, known, wrongInput>>

TellThePhone ==
    /\ known # sent
    /\ known' = sent
    /\ UNCHANGED <<fieldOpen, locked, changes, sent, held, wrongInput>>

Next ==
    \/ ChangeTheField
    \/ ChangeTheLock
    \/ PressAKey
    \/ LookAgain
    \/ TellThePhone

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(LookAgain)
    /\ WF_vars(TellThePhone)

NoInputIntoAField == ~wrongInput

NoKeyStaysDown == sent # "none" /\ sent = Reason => ~held

ThePhoneLearnsTheReason == <>[](known = Reason)

=============================================================================
