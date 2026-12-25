------------------------- MODULE HostKeychainChoice -------------------------
EXTENDS Integers

VARIABLES
    login,
    other,
    hasEntitlement,
    screen,
    keysMade,
    isErased

vars == <<login, other, hasEntitlement, screen, keysMade, isErased>>

TypeOK ==
    /\ login \in {"none", "record", "moved"}
    /\ other \in {"none", "unfinished", "whole"}
    /\ hasEntitlement \in BOOLEAN
    /\ screen \in {"closed", "working", "update"}
    /\ keysMade \in 0..2
    /\ isErased \in BOOLEAN

Init ==
    /\ login = "none"
    /\ other = "none"
    /\ hasEntitlement = FALSE
    /\ screen = "closed"
    /\ keysMade = 0
    /\ isErased = FALSE

StartHost ==
    /\ screen = "closed"
    /\ keysMade < 2
    /\ LET isFound == login = "record"
           isMoved == login = "moved" \/ (login = "none" /\ hasEntitlement /\ other # "none")
           isNew == ~isFound /\ ~isMoved
       IN /\ screen' = IF isMoved THEN "update" ELSE "working"
          /\ login' = IF isNew THEN "record" ELSE login
          /\ keysMade' = IF isNew THEN keysMade + 1 ELSE keysMade
          /\ isErased' = (isErased /\ ~isNew)
    /\ UNCHANGED <<other, hasEntitlement>>

StopHost ==
    /\ screen # "closed"
    /\ screen' = "closed"
    /\ UNCHANGED <<login, other, hasEntitlement, keysMade, isErased>>

InstallAnotherRelease ==
    /\ screen = "closed"
    /\ hasEntitlement' = ~hasEntitlement
    /\ UNCHANGED <<login, other, screen, keysMade, isErased>>

RunNewerVersion ==
    /\ screen = "closed"
    /\ hasEntitlement
    /\ login = "record"
    /\ other' \in {"unfinished", "whole"}
    /\ login' = IF other' = "whole" THEN "moved" ELSE "record"
    /\ UNCHANGED <<hasEntitlement, screen, keysMade, isErased>>

Erase ==
    /\ screen # "closed"
    /\ hasEntitlement \/ login # "moved"
    /\ login' = "none"
    /\ other' = IF hasEntitlement THEN "none" ELSE other
    /\ keysMade' = 0
    /\ isErased' = TRUE
    /\ screen' = "closed"
    /\ UNCHANGED hasEntitlement

WriteRecord ==
    /\ screen # "closed"
    /\ LET isRefused == login = "moved"
       IN login' = IF isRefused THEN login ELSE "record"
    /\ isErased' = FALSE
    /\ UNCHANGED <<other, hasEntitlement, screen, keysMade>>

RefuseErase ==
    /\ screen # "closed"
    /\ login = "moved"
    /\ isErased' = isErased
    /\ UNCHANGED <<login, other, hasEntitlement, screen, keysMade>>

Next ==
    \/ StartHost
    \/ StopHost
    \/ InstallAnotherRelease
    \/ RunNewerVersion
    \/ Erase
    \/ RefuseErase
    \/ WriteRecord

Spec == Init /\ [][Next]_vars

NoSecondKey == keysMade <= 1

AnEraseLeavesNoMovedCopy == isErased => login = "none" /\ other # "whole"

TheWordsAreTrue == screen = "update" => other # "none"

=============================================================================
