----------------------------- MODULE MacCursor -----------------------------
EXTENDS Integers

CONSTANTS MaxChanges

VARIABLES agreed, session, model, unsent, message, wanted, picture, hasChosen, changes

vars == <<agreed, session, model, unsent, message, wanted, picture, hasChosen, changes>>

Cursor == {"shown", "hidden"}

CursorFor(value) == IF value = "pointer" THEN "shown" ELSE "hidden"

TypeOK ==
    /\ agreed \in BOOLEAN
    /\ session \in {"none", "open"}
    /\ model \in {"pointer", "touch"}
    /\ unsent \in BOOLEAN
    /\ message \in Cursor \cup {"none"}
    /\ wanted \in Cursor
    /\ picture \in Cursor \cup {"none"}
    /\ hasChosen \in BOOLEAN
    /\ changes \in 0..MaxChanges

Init ==
    /\ agreed = FALSE
    /\ session = "none"
    /\ model \in {"pointer", "touch"}
    /\ unsent = FALSE
    /\ message = "none"
    /\ wanted = "shown"
    /\ picture = "none"
    /\ hasChosen = FALSE
    /\ changes = 0

OpenSession ==
    /\ session = "none"
    /\ session' = "open"
    /\ agreed' \in BOOLEAN
    /\ unsent' = agreed'
    /\ message' = "none"
    /\ wanted' = IF agreed' THEN "hidden" ELSE "shown"
    /\ hasChosen' = FALSE
    /\ UNCHANGED <<model, picture, changes>>

StartPicture ==
    /\ session = "open"
    /\ picture = "none"
    /\ picture' = wanted
    /\ UNCHANGED <<agreed, session, model, unsent, message, wanted, hasChosen, changes>>

StopPicture ==
    /\ picture # "none"
    /\ changes < MaxChanges
    /\ picture' = "none"
    /\ changes' = changes + 1
    /\ UNCHANGED <<agreed, session, model, unsent, message, wanted, hasChosen>>

ChangeModel ==
    /\ changes < MaxChanges
    /\ model' = IF model = "pointer" THEN "touch" ELSE "pointer"
    /\ unsent' = (session = "open" /\ agreed)
    /\ changes' = changes + 1
    /\ UNCHANGED <<agreed, session, message, wanted, picture, hasChosen>>

SendChoice ==
    /\ session = "open"
    /\ unsent
    /\ message = "none"
    /\ message' = CursorFor(model)
    /\ unsent' = FALSE
    /\ UNCHANGED <<agreed, session, model, wanted, picture, hasChosen, changes>>

TakeChoice ==
    /\ session = "open"
    /\ message # "none"
    /\ wanted' = message
    /\ message' = "none"
    /\ hasChosen' = TRUE
    /\ UNCHANGED <<agreed, session, model, unsent, picture, changes>>

UpdatePicture ==
    /\ session = "open"
    /\ picture # "none"
    /\ picture # wanted
    /\ picture' = wanted
    /\ UNCHANGED <<agreed, session, model, unsent, message, wanted, hasChosen, changes>>

EndSession ==
    /\ session = "open"
    /\ changes < MaxChanges
    /\ session' = "none"
    /\ agreed' = FALSE
    /\ unsent' = FALSE
    /\ message' = "none"
    /\ picture' = "none"
    /\ changes' = changes + 1
    /\ UNCHANGED <<model, wanted, hasChosen>>

Rest ==
    /\ changes = MaxChanges
    /\ UNCHANGED vars

Next ==
    \/ OpenSession
    \/ StartPicture
    \/ StopPicture
    \/ ChangeModel
    \/ SendChoice
    \/ TakeChoice
    \/ UpdatePicture
    \/ EndSession
    \/ Rest

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(OpenSession)
    /\ WF_vars(StartPicture)
    /\ WF_vars(SendChoice)
    /\ WF_vars(TakeChoice)
    /\ WF_vars(UpdatePicture)

NoCursorBeforeAChoice == agreed /\ ~hasChosen => picture # "shown"

OnlyAnAgreedPhoneChooses == ~agreed => ~unsent /\ message = "none"

AnOlderPhoneSeesTheCursor == session = "open" /\ ~agreed => picture # "hidden"

EachWrongPictureHasAChangeOnItsWay ==
    session = "open" /\ agreed /\ picture # "none" /\ picture # CursorFor(model)
        => unsent \/ message = CursorFor(model) \/ wanted = CursorFor(model)

ThePictureFollowsTheModel ==
    <>[](session = "open" /\ picture = IF agreed THEN CursorFor(model) ELSE "shown")

=============================================================================
