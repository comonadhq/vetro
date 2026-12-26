---- MODULE MacStatusSafety ----
EXTENDS Naturals

CONSTANTS Fresh, MaxTime

None == MaxTime + 1

VARIABLES time, reading, failure, refused, shown, asking, session, awake, proved, started, lost

vars == <<time, reading, failure, refused, shown, asking, session, awake, proved, started, lost>>

Notes == {"new", "old", "noAnswer", "none", "refused"}

NoteAt(now, readAt, failedAt, isRefused) ==
    IF isRefused THEN "refused"
    ELSE IF failedAt # None /\ now - failedAt < Fresh THEN "noAnswer"
    ELSE IF readAt = None THEN "none"
    ELSE IF now - readAt < Fresh THEN "new"
    ELSE "old"

TypeOK ==
    /\ time \in 0..MaxTime
    /\ reading \in 0..None
    /\ failure \in 0..None
    /\ refused \in BOOLEAN
    /\ shown \in Notes
    /\ asking \in BOOLEAN
    /\ session \in BOOLEAN
    /\ awake \in BOOLEAN
    /\ proved \in BOOLEAN
    /\ started \in BOOLEAN
    /\ lost \in BOOLEAN

Init ==
    /\ time = 0
    /\ reading = None
    /\ failure = None
    /\ refused = FALSE
    /\ shown = "none"
    /\ asking = FALSE
    /\ session \in BOOLEAN
    /\ awake = TRUE
    /\ proved = FALSE
    /\ started = session
    /\ lost = FALSE

Lost == lost \/ (reading # None /\ reading' = None /\ ~proved')

Ask ==
    /\ ~asking
    /\ asking' = TRUE
    /\ proved' = FALSE
    /\ UNCHANGED <<time, reading, failure, refused, shown, session, awake, started, lost>>

GiveReading ==
    /\ asking
    /\ reading' = time
    /\ failure' = None
    /\ refused' = FALSE
    /\ shown' = NoteAt(time, time, None, FALSE)
    /\ asking' = FALSE
    /\ proved' = TRUE
    /\ lost' = Lost
    /\ UNCHANGED <<time, session, awake, started>>

GiveNoAnswer ==
    /\ asking
    /\ reading' = reading
    /\ failure' = time
    /\ shown' = NoteAt(time, reading, time, refused)
    /\ asking' = FALSE
    /\ proved' = FALSE
    /\ lost' = Lost
    /\ UNCHANGED <<time, refused, session, awake, started>>

GiveRefusal ==
    /\ asking
    /\ reading' = None
    /\ failure' = None
    /\ refused' = TRUE
    /\ shown' = "refused"
    /\ asking' = FALSE
    /\ proved' = TRUE
    /\ lost' = Lost
    /\ UNCHANGED <<time, session, awake, started>>

Tick ==
    /\ time < MaxTime
    /\ time' = time + 1
    /\ shown' = NoteAt(time + 1, reading, failure, refused)
    /\ UNCHANGED <<reading, failure, refused, asking, session, awake, proved, started, lost>>

Next == Ask \/ GiveReading \/ GiveNoAnswer \/ GiveRefusal \/ Tick

Spec == Init /\ [][Next]_vars

NoOldNumberLooksNew == shown = "new" => reading # None /\ time - reading < Fresh

ARefusalLeavesNoNumbers == refused => reading = None

AStatusChangesNothing == awake

OnlyProofDeletes == ~lost

SessionStays == session = started

====
