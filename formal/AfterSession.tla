----------------------------- MODULE AfterSession -----------------------------
EXTENDS Integers

CONSTANT Wait

None == Wait + 1

VARIABLES link, timer, wish, owed, locked, asleep, slept, inUse, step, faults

vars == <<link, timer, wish, owed, locked, asleep, slept, inUse, step, faults>>

TypeOK ==
    /\ link \in {"none", "connected", "session"}
    /\ timer \in 0..None
    /\ wish \in BOOLEAN
    /\ owed \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ asleep \in BOOLEAN
    /\ slept \in BOOLEAN
    /\ inUse \in BOOLEAN
    /\ step \in {"idle", "locking"}
    /\ faults \subseteq {"duringSession", "openScreen", "inUse", "earlySleep", "noTime"}

Init ==
    /\ link = "session"
    /\ timer = None
    /\ wish = FALSE
    /\ owed = FALSE
    /\ locked = FALSE
    /\ asleep = FALSE
    /\ slept = FALSE
    /\ inUse = FALSE
    /\ step = "idle"
    /\ faults = {}

EndSession ==
    /\ link = "session"
    /\ link' = "none"
    /\ timer' = 0
    /\ wish' = TRUE
    /\ owed' = TRUE
    /\ slept' = FALSE
    /\ UNCHANGED <<locked, asleep, inUse, step, faults>>

SleepFromPhone ==
    /\ link = "session"
    /\ link' = "none"
    /\ timer' = 0
    /\ wish' = TRUE
    /\ owed' = TRUE
    /\ asleep' = TRUE
    /\ slept' = TRUE
    /\ UNCHANGED <<locked, inUse, step, faults>>

ReplaceSession ==
    /\ link = "session"
    /\ link' = "connected"
    /\ wish' = TRUE
    /\ owed' = TRUE
    /\ UNCHANGED <<timer, locked, asleep, slept, inUse, step, faults>>

Connect ==
    /\ link = "none"
    /\ ~asleep
    /\ link' = "connected"
    /\ timer' = None
    /\ step' = "idle"
    /\ UNCHANGED <<wish, owed, locked, asleep, slept, inUse, faults>>

StartSession ==
    /\ link = "connected"
    /\ link' = "session"
    /\ wish' = FALSE
    /\ owed' = FALSE
    /\ UNCHANGED <<timer, locked, asleep, slept, inUse, step, faults>>

DropConnection ==
    /\ link = "connected"
    /\ link' = "none"
    /\ timer' = IF wish THEN 0 ELSE None
    /\ slept' = FALSE
    /\ UNCHANGED <<wish, owed, locked, asleep, inUse, step, faults>>

PassTime ==
    /\ timer < Wait
    /\ ~asleep
    /\ timer' = timer + 1
    /\ faults' = IF asleep THEN faults \cup {"earlySleep"} ELSE faults
    /\ UNCHANGED <<link, wish, owed, locked, asleep, slept, inUse, step>>

WakeMac ==
    /\ asleep
    /\ asleep' = FALSE
    /\ UNCHANGED <<link, timer, wish, owed, locked, slept, inUse, step, faults>>

LockMac ==
    /\ timer = Wait
    /\ link = "none"
    /\ ~asleep
    /\ ~inUse
    /\ timer' = None
    /\ locked' = TRUE
    /\ step' = "locking"
    /\ faults' = faults
        \cup (IF link = "session" THEN {"duringSession"} ELSE {})
        \cup (IF inUse THEN {"inUse"} ELSE {})
    /\ UNCHANGED <<link, wish, owed, asleep, slept, inUse>>

SkipLock ==
    /\ timer = Wait
    /\ link = "none"
    /\ ~asleep
    /\ inUse
    /\ timer' = None
    /\ wish' = FALSE
    /\ owed' = FALSE
    /\ UNCHANGED <<link, locked, asleep, slept, inUse, step, faults>>

SleepMac ==
    /\ step = "locking"
    /\ locked
    /\ ~slept
    /\ step' = "idle"
    /\ wish' = FALSE
    /\ owed' = FALSE
    /\ asleep' = TRUE
    /\ faults' = faults
        \cup (IF link = "session" THEN {"duringSession"} ELSE {})
        \cup (IF locked THEN {} ELSE {"openScreen"})
        \cup (IF slept THEN {"noTime"} ELSE {})
    /\ UNCHANGED <<link, timer, locked, slept, inUse>>

SleepLater ==
    /\ step = "locking"
    /\ locked
    /\ slept
    /\ step' = "idle"
    /\ timer' = 0
    /\ slept' = FALSE
    /\ UNCHANGED <<link, wish, owed, locked, asleep, inUse, faults>>

FinishAction ==
    /\ step = "locking"
    /\ step' = "idle"
    /\ wish' = FALSE
    /\ owed' = FALSE
    /\ UNCHANGED <<link, timer, locked, asleep, slept, inUse, faults>>

SleepInTheWait ==
    /\ link = "none"
    /\ ~asleep
    /\ step = "idle"
    /\ asleep' = TRUE
    /\ slept' = TRUE
    /\ UNCHANGED <<link, timer, wish, owed, locked, inUse, step, faults>>

UnlockMac ==
    /\ locked
    /\ locked' = FALSE
    /\ asleep' = FALSE
    /\ inUse' = TRUE
    /\ UNCHANGED <<link, timer, wish, owed, slept, step, faults>>

ChangeUse ==
    /\ ~asleep
    /\ inUse' = ~inUse
    /\ UNCHANGED <<link, timer, wish, owed, locked, asleep, slept, step, faults>>

Next ==
    \/ EndSession
    \/ SleepFromPhone
    \/ ReplaceSession
    \/ Connect
    \/ StartSession
    \/ DropConnection
    \/ PassTime
    \/ WakeMac
    \/ LockMac
    \/ SkipLock
    \/ SleepMac
    \/ SleepLater
    \/ FinishAction
    \/ SleepInTheWait
    \/ UnlockMac
    \/ ChangeUse

Spec == Init /\ [][Next]_vars

NoActionDuringASession == "duringSession" \notin faults

NoSleepWithAnOpenScreen == "openScreen" \notin faults

NoActionWhileInUse == "inUse" \notin faults

TheWishStays == owed /\ link = "none" => timer # None \/ step = "locking"

PhoneHasTimeToConnect == "noTime" \notin faults

NoTimeWhileAsleep == "earlySleep" \notin faults

=============================================================================
