------------------------- MODULE HostKeychainChoice -------------------------
EXTENDS Integers

VARIABLES
    login,
    other,
    hasEntitlement,
    screen,
    keysMade,
    isErased,
    mark,
    hasStarted

vars == <<login, other, hasEntitlement, screen, keysMade, isErased, mark, hasStarted>>

TypeOK ==
    /\ login \in {"none", "record", "moved"}
    /\ other \in {"none", "unfinished", "whole"}
    /\ hasEntitlement \in BOOLEAN
    /\ screen \in {"closed", "working", "update", "missing"}
    /\ keysMade \in 0..2
    /\ isErased \in BOOLEAN
    /\ mark \in BOOLEAN
    /\ hasStarted \in BOOLEAN

Init ==
    /\ login \in {"none", "record"}
    /\ other = "none"
    /\ hasEntitlement = FALSE
    /\ screen = "closed"
    /\ keysMade = IF login = "record" THEN 1 ELSE 0
    /\ isErased = FALSE
    /\ mark = FALSE
    /\ hasStarted = FALSE

StartHost ==
    /\ screen = "closed"
    /\ keysMade < 2
    /\ LET isFound == login = "record"
           isMoved == login = "moved" \/ (login = "none" /\ hasEntitlement /\ other # "none")
           isMissing == ~isFound /\ ~isMoved /\ mark
           isNew == ~isFound /\ ~isMoved /\ ~isMissing
       IN /\ screen' = IF isMoved THEN "update" ELSE IF isMissing THEN "missing" ELSE "working"
          /\ login' = IF isNew THEN "record" ELSE login
          /\ keysMade' = IF isNew THEN keysMade + 1 ELSE keysMade
          /\ isErased' = (isErased /\ ~isNew)
          /\ mark' = (mark \/ isFound \/ isNew)
    /\ hasStarted' = TRUE
    /\ UNCHANGED <<other, hasEntitlement>>

StopHost ==
    /\ screen # "closed"
    /\ screen' = "closed"
    /\ UNCHANGED <<login, other, hasEntitlement, keysMade, isErased, mark, hasStarted>>

InstallAnotherRelease ==
    /\ screen = "closed"
    /\ hasEntitlement' = ~hasEntitlement
    /\ UNCHANGED <<login, other, screen, keysMade, isErased, mark, hasStarted>>

ResetLogin ==
    /\ screen = "closed"
    /\ hasStarted
    /\ other # "whole"
    /\ login' = "none"
    /\ UNCHANGED <<other, hasEntitlement, screen, keysMade, isErased, mark, hasStarted>>

StartAgain ==
    /\ screen = "missing"
    /\ screen' = "working"
    /\ login' = "record"
    /\ keysMade' = 1
    /\ isErased' = FALSE
    /\ UNCHANGED <<other, hasEntitlement, mark, hasStarted>>

RunNewerVersion ==
    /\ screen = "closed"
    /\ hasEntitlement
    /\ login = "record"
    /\ other' \in {"unfinished", "whole"}
    /\ login' = IF other' = "whole" THEN "moved" ELSE "record"
    /\ UNCHANGED <<hasEntitlement, screen, keysMade, isErased, mark, hasStarted>>

Erase ==
    /\ screen # "closed"
    /\ hasEntitlement \/ login # "moved"
    /\ login' = "none"
    /\ other' = IF hasEntitlement THEN "none" ELSE other
    /\ keysMade' = 0
    /\ isErased' = TRUE
    /\ mark' = FALSE
    /\ screen' = "closed"
    /\ UNCHANGED <<hasEntitlement, hasStarted>>

WriteRecord ==
    /\ screen \in {"working", "update"}
    /\ LET isRefused == login = "moved"
       IN login' = IF isRefused THEN login ELSE "record"
    /\ isErased' = FALSE
    /\ UNCHANGED <<other, hasEntitlement, screen, keysMade, mark, hasStarted>>

RefuseErase ==
    /\ screen # "closed"
    /\ login = "moved"
    /\ isErased' = isErased
    /\ UNCHANGED <<login, other, hasEntitlement, screen, keysMade, mark, hasStarted>>

Next ==
    \/ StartHost
    \/ StopHost
    \/ InstallAnotherRelease
    \/ ResetLogin
    \/ StartAgain
    \/ RunNewerVersion
    \/ Erase
    \/ RefuseErase
    \/ WriteRecord

Spec == Init /\ [][Next]_vars

NoSecondKey == keysMade <= 1

AnEraseLeavesNoMovedCopy == isErased => login = "none" /\ other # "whole"

TheWordsAreTrue == screen = "update" => other # "none"

=============================================================================
