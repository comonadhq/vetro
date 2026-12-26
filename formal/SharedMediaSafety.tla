------------------------- MODULE SharedMediaSafety -------------------------
EXTENDS Integers

CONSTANTS MaxSessions, MaxCopies

VARIABLES
    session,
    control,
    locked,
    photo,
    photoSession,
    copy,
    isPrivate,
    onItsWay,
    phoneCopy,
    faults

vars == <<session, control, locked, photo, photoSession, copy, isPrivate, onItsWay, phoneCopy, faults>>

TypeOK ==
    /\ session \in 1..MaxSessions
    /\ control \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ photo \in {"none", "loading", "saved", "ended"}
    /\ photoSession \in 0..MaxSessions
    /\ copy \in 0..MaxCopies
    /\ isPrivate \in BOOLEAN
    /\ onItsWay \in 0..MaxCopies
    /\ phoneCopy \in 0..MaxCopies
    /\ faults \subseteq {"otherMac", "private", "oldCopy", "locked", "viewOnly"}

Init ==
    /\ session = 1
    /\ control = TRUE
    /\ locked = FALSE
    /\ photo = "none"
    /\ photoSession = 0
    /\ copy = 0
    /\ isPrivate = FALSE
    /\ onItsWay = 0
    /\ phoneCopy = 0
    /\ faults = {}

NextSession ==
    /\ session < MaxSessions
    /\ session' = session + 1
    /\ onItsWay' = 0
    /\ UNCHANGED <<control, locked, photo, photoSession, copy, isPrivate, phoneCopy, faults>>

PickPhoto ==
    /\ photo # "loading"
    /\ ~locked
    /\ photo' = "loading"
    /\ photoSession' = session
    /\ UNCHANGED <<session, control, locked, copy, isPrivate, onItsWay, phoneCopy, faults>>

SendPhoto ==
    /\ photo = "loading"
    /\ session = photoSession
    /\ control
    /\ photo' = "saved"
    /\ faults' = faults
        \cup (IF session = photoSession THEN {} ELSE {"otherMac"})
        \cup (IF control THEN {} ELSE {"viewOnly"})
    /\ UNCHANGED <<session, control, locked, photoSession, copy, isPrivate, onItsWay, phoneCopy>>

EndPhoto ==
    /\ photo = "loading"
    /\ photo' = "ended"
    /\ UNCHANGED <<session, control, locked, photoSession, copy, isPrivate, onItsWay, phoneCopy, faults>>

CopyOnMac(mark) ==
    /\ copy < MaxCopies
    /\ copy' = copy + 1
    /\ isPrivate' = mark
    /\ UNCHANGED <<session, control, locked, photo, photoSession, onItsWay, phoneCopy, faults>>

SendCopy ==
    /\ copy > phoneCopy
    /\ onItsWay = 0
    /\ ~isPrivate
    /\ onItsWay' = copy
    /\ faults' = IF isPrivate THEN faults \cup {"private"} ELSE faults
    /\ UNCHANGED <<session, control, locked, photo, photoSession, copy, isPrivate, phoneCopy>>

DropCopy ==
    /\ onItsWay > 0
    /\ onItsWay' = 0
    /\ UNCHANGED <<session, control, locked, photo, photoSession, copy, isPrivate, phoneCopy, faults>>

SendText ==
    /\ copy > phoneCopy
    /\ ~isPrivate
    /\ ~locked
    /\ phoneCopy' = copy
    /\ faults' = faults
        \cup (IF isPrivate THEN {"private"} ELSE {})
        \cup (IF locked THEN {"locked"} ELSE {})
    /\ UNCHANGED <<session, control, locked, photo, photoSession, copy, isPrivate, onItsWay>>

PushImage ==
    /\ control
    /\ ~locked
    /\ onItsWay' = 0
    /\ faults' = IF control THEN faults ELSE faults \cup {"viewOnly"}
    /\ UNCHANGED <<session, control, locked, photo, photoSession, copy, isPrivate, phoneCopy>>

ReceiveCopy ==
    /\ onItsWay > 0
    /\ onItsWay > phoneCopy
    /\ ~locked
    /\ phoneCopy' = onItsWay
    /\ onItsWay' = 0
    /\ faults' = faults
        \cup (IF onItsWay > phoneCopy THEN {} ELSE {"oldCopy"})
        \cup (IF locked THEN {"locked"} ELSE {})
    /\ UNCHANGED <<session, control, locked, photo, photoSession, copy, isPrivate>>

ChangeControl ==
    /\ control' = ~control
    /\ UNCHANGED <<session, locked, photo, photoSession, copy, isPrivate, onItsWay, phoneCopy, faults>>

ChangeLock ==
    /\ locked' = ~locked
    /\ onItsWay' = 0
    /\ UNCHANGED <<session, control, photo, photoSession, copy, isPrivate, phoneCopy, faults>>

Next ==
    \/ NextSession
    \/ PickPhoto
    \/ SendPhoto
    \/ EndPhoto
    \/ \E mark \in BOOLEAN : CopyOnMac(mark)
    \/ SendCopy
    \/ DropCopy
    \/ SendText
    \/ PushImage
    \/ ReceiveCopy
    \/ ChangeControl
    \/ ChangeLock

Spec == Init /\ [][Next]_vars

PhotoStaysWithItsSession == "otherMac" \notin faults

NoPrivateCopyLeaves == "private" \notin faults

NoOldCopyWins == "oldCopy" \notin faults

NothingArrivesUnderLock == "locked" \notin faults

NothingChangesInViewOnly == "viewOnly" \notin faults

=============================================================================
