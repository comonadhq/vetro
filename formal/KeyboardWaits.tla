---- MODULE KeyboardWaits ----
EXTENDS Naturals

CONSTANTS EventLimit, Fields

VARIABLES field, closedField, shown, byItself, picture, dictation, reported, due, waits,
          fresh, back, movedInDictation, openedAtStart, events

vars == <<field, closedField, shown, byItself, picture, dictation, reported, due, waits,
          fresh, back, movedInDictation, openedAtStart, events>>

NoField == 0

Init ==
    /\ field = NoField
    /\ closedField = NoField
    /\ shown = FALSE
    /\ byItself = FALSE
    /\ picture = FALSE
    /\ dictation = FALSE
    /\ reported = FALSE
    /\ due = FALSE
    /\ waits = FALSE
    /\ fresh = TRUE
    /\ back = FALSE
    /\ movedInDictation = FALSE
    /\ openedAtStart = FALSE
    /\ events = 0

Count == events < EventLimit /\ events' = events + 1

Settle(isWanted) ==
    /\ due' = (due \/ isWanted)
    /\ waits' = (waits /\ ~isWanted)

FirstReport(next) ==
    /\ ~reported
    /\ Count
    /\ reported' = TRUE
    /\ field' = next
    /\ closedField' = IF back THEN NoField ELSE next
    /\ Settle(TRUE)
    /\ UNCHANGED <<shown, byItself, picture, dictation, fresh, back, movedInDictation, openedAtStart>>

NextReport(next) ==
    /\ reported
    /\ next # field
    /\ Count
    /\ field' = next
    /\ closedField' = IF next = closedField THEN closedField ELSE NoField
    /\ fresh' = FALSE
    /\ Settle(TRUE)
    /\ UNCHANGED <<shown, byItself, picture, dictation, reported, back, movedInDictation, openedAtStart>>

Opens == field # NoField /\ ~shown /\ closedField = NoField

Closes == field = NoField /\ byItself

MustWait == dictation \/ (field # NoField /\ ~picture)

Wait ==
    /\ due
    /\ MustWait
    /\ due' = FALSE
    /\ waits' = TRUE
    /\ UNCHANGED <<field, closedField, shown, byItself, picture, dictation, reported, fresh, back, movedInDictation, openedAtStart, events>>

Follow ==
    /\ due
    /\ ~MustWait
    /\ due' = FALSE
    /\ waits' = FALSE
    /\ shown' = ((shown \/ Opens) /\ ~Closes)
    /\ byItself' = ((byItself \/ Opens) /\ ~Closes)
    /\ movedInDictation' = (movedInDictation \/ (dictation /\ shown' # shown))
    /\ openedAtStart' = (openedAtStart \/ (fresh /\ shown' /\ ~shown))
    /\ UNCHANGED <<field, closedField, picture, dictation, reported, fresh, back, events>>

StartDictation ==
    /\ ~dictation
    /\ picture
    /\ Count
    /\ dictation' = TRUE
    /\ UNCHANGED <<field, closedField, shown, byItself, picture, reported, due, waits, fresh, back, movedInDictation, openedAtStart>>

EndDictation ==
    /\ dictation
    /\ dictation' = FALSE
    /\ Settle(waits)
    /\ UNCHANGED <<field, closedField, shown, byItself, picture, reported, fresh, back, movedInDictation, openedAtStart, events>>

ChangeDisplay ==
    /\ picture
    /\ Count
    /\ picture' = FALSE
    /\ UNCHANGED <<field, closedField, shown, byItself, dictation, reported, due, waits, fresh, back, movedInDictation, openedAtStart>>

PictureComes ==
    /\ ~picture
    /\ picture' = TRUE
    /\ Settle(waits)
    /\ UNCHANGED <<field, closedField, shown, byItself, dictation, reported, fresh, back, movedInDictation, openedAtStart, events>>

PersonChanges ==
    /\ Count
    /\ ~dictation
    /\ shown' = ~shown
    /\ byItself' = FALSE
    /\ closedField' = IF shown THEN field ELSE NoField
    /\ fresh' = FALSE
    /\ back' = FALSE
    /\ UNCHANGED <<field, picture, dictation, reported, due, waits, movedInDictation, openedAtStart>>

EndConnection ==
    /\ field' = NoField
    /\ picture' = FALSE
    /\ dictation' = FALSE
    /\ reported' = FALSE
    /\ due' = FALSE
    /\ waits' = FALSE
    /\ UNCHANGED <<movedInDictation, openedAtStart>>

Reconnect ==
    /\ Count
    /\ EndConnection
    /\ shown' = (shown /\ ~byItself)
    /\ byItself' = byItself
    /\ closedField' = NoField
    /\ fresh' = FALSE
    /\ back' = (byItself \/ (field # NoField /\ closedField = NoField) \/ (back /\ ~reported))

PersonConnects ==
    /\ Count
    /\ EndConnection
    /\ shown' = FALSE
    /\ byItself' = FALSE
    /\ closedField' = NoField
    /\ fresh' = TRUE
    /\ back' = FALSE

Rest ==
    /\ events = EventLimit
    /\ UNCHANGED vars

Next ==
    \/ \E next \in 0..Fields : FirstReport(next) \/ NextReport(next)
    \/ Wait
    \/ Follow
    \/ StartDictation
    \/ EndDictation
    \/ ChangeDisplay
    \/ PictureComes
    \/ PersonChanges
    \/ Reconnect
    \/ PersonConnects
    \/ Rest

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(Wait)
    /\ WF_vars(Follow)
    /\ WF_vars(EndDictation)
    /\ WF_vars(PictureComes)

TypeOK ==
    /\ field \in 0..Fields
    /\ closedField \in 0..Fields
    /\ {shown, byItself, picture, dictation, reported, due, waits, fresh, back} \subseteq BOOLEAN
    /\ events \in 0..EventLimit

DictationMovesNoKeyboard == ~movedInDictation

AFirstReportOpensNothing == ~openedAtStart

AClosedKeyboardStaysClosed == (closedField # NoField /\ closedField = field) => ~byItself

TheKeyboardComes ==
    /\ (events = EventLimit /\ reported /\ field # NoField /\ closedField = NoField) ~> shown
    /\ (events = EventLimit /\ back /\ reported /\ field # NoField) ~> shown
====
