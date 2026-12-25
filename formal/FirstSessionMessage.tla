------------------------ MODULE FirstSessionMessage ------------------------
EXTENDS Integers

CONSTANTS Limit

Places == {"free", "silent", "talking"}

VARIABLES
    place,
    age,
    isUnread,
    isTimed,
    isReplaced,
    stayedTooLong,
    cutOffATalk

vars == <<place, age, isUnread, isTimed, isReplaced, stayedTooLong, cutOffATalk>>

TypeOK ==
    /\ place \in Places
    /\ age \in 0..(Limit + 2)
    /\ isUnread \in BOOLEAN
    /\ isTimed \in BOOLEAN
    /\ isReplaced \in BOOLEAN
    /\ stayedTooLong \in BOOLEAN
    /\ cutOffATalk \in BOOLEAN

Init ==
    /\ place = "free"
    /\ age = 0
    /\ isUnread = FALSE
    /\ isTimed = FALSE
    /\ isReplaced = FALSE
    /\ stayedTooLong = FALSE
    /\ cutOffATalk = FALSE

IsDue == isTimed /\ ~isReplaced /\ age >= Limit

OpenSession ==
    /\ place = "free"
    /\ place' = "silent"
    /\ age' = 0
    /\ isUnread' = TRUE
    /\ isTimed' = FALSE
    /\ UNCHANGED <<isReplaced, stayedTooLong, cutOffATalk>>

StartReading ==
    /\ isUnread
    /\ ~isReplaced
    /\ age' = 0
    /\ isUnread' = FALSE
    /\ isTimed' = TRUE
    /\ UNCHANGED <<place, isReplaced, stayedTooLong, cutOffATalk>>

StartReadingWhileReplaced ==
    /\ isUnread
    /\ isReplaced
    /\ isUnread' = isUnread
    /\ UNCHANGED <<place, age, isTimed, isReplaced, stayedTooLong, cutOffATalk>>

SendFirstMessage ==
    /\ place = "silent"
    /\ ~isUnread
    /\ ~isReplaced
    /\ place' = "talking"
    /\ UNCHANGED <<age, isUnread, isTimed, isReplaced, stayedTooLong, cutOffATalk>>

PassTime ==
    /\ place # "free"
    /\ ~IsDue
    /\ (isUnread => isReplaced)
    /\ age < Limit + 2
    /\ age' = age + 1
    /\ stayedTooLong' = (stayedTooLong \/ (place = "silent" /\ ~isReplaced /\ age >= Limit))
    /\ UNCHANGED <<place, isUnread, isTimed, isReplaced, cutOffATalk>>

ReachTheLimit ==
    /\ IsDue
    /\ place' = IF place = "silent" THEN "free" ELSE place
    /\ cutOffATalk' = (cutOffATalk \/ (place = "talking" /\ place' = "free"))
    /\ isTimed' = FALSE
    /\ UNCHANGED <<age, isUnread, isReplaced, stayedTooLong>>

StartNewConnection ==
    /\ place # "free"
    /\ ~isReplaced
    /\ isReplaced' = TRUE
    /\ UNCHANGED <<place, age, isUnread, isTimed, stayedTooLong, cutOffATalk>>

ReachTheLimitWhileReplaced ==
    /\ isTimed
    /\ isReplaced
    /\ age >= Limit
    /\ isTimed' = isTimed
    /\ UNCHANGED <<place, age, isUnread, isReplaced, stayedTooLong, cutOffATalk>>

FailNewConnection ==
    /\ isReplaced
    /\ isReplaced' = FALSE
    /\ UNCHANGED <<place, age, isUnread, isTimed, stayedTooLong, cutOffATalk>>

FinishNewConnection ==
    /\ isReplaced
    /\ place' = "silent"
    /\ age' = 0
    /\ isUnread' = TRUE
    /\ isTimed' = FALSE
    /\ isReplaced' = FALSE
    /\ UNCHANGED <<stayedTooLong, cutOffATalk>>

Next ==
    \/ OpenSession
    \/ StartReading
    \/ StartReadingWhileReplaced
    \/ SendFirstMessage
    \/ PassTime
    \/ ReachTheLimit
    \/ StartNewConnection
    \/ ReachTheLimitWhileReplaced
    \/ FailNewConnection
    \/ FinishNewConnection

Spec == Init /\ [][Next]_vars

ASilentSessionEnds == ~stayedTooLong

ATalkingSessionStays == ~cutOffATalk

=============================================================================
