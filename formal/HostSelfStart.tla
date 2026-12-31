---- MODULE HostSelfStart ----
EXTENDS Naturals

CONSTANT EpochLimit

Wishes == {"notSet", "on", "off"}
Works == {"pairing", "remoteAccess"}
Apps == {"runs", "quit", "fault"}
Setups == {"unsaved", "open", "finished"}

VARIABLES wish, devices, work, app, epoch, startEpoch, listening, passPending, signedInAgain, openedAfterQuit,
    setup, allowed, skipped, reopen, isDone, known

mac == <<wish, devices, work, app, epoch, startEpoch, listening, passPending, signedInAgain, openedAfterQuit>>
own == <<setup, allowed, skipped, reopen, isDone>>
vars == <<mac, own, known>>

IsSetupOpen == setup = "open" \/ (setup = "unsaved" /\ wish = "notSet")

Page ==
    IF ~IsSetupOpen THEN "none"
    ELSE IF ~allowed /\ ~skipped THEN "permission"
    ELSE IF ~known THEN "readingDevices"
    ELSE IF devices > 0 THEN "homeAndAway"
    ELSE IF wish = "on" THEN "scan" ELSE "explainCode"

Goal(w, d, s) ==
    /\ w = "on"
    /\ (d > 0 \/ s # {})

Init ==
    /\ wish = "notSet"
    /\ devices = 0
    /\ work = {}
    /\ app = "runs"
    /\ epoch = 0
    /\ startEpoch = 0
    /\ listening = FALSE
    /\ passPending = TRUE
    /\ signedInAgain = FALSE
    /\ openedAfterQuit = FALSE
    /\ setup \in {"unsaved", "finished"}
    /\ allowed = FALSE
    /\ skipped = FALSE
    /\ reopen = FALSE
    /\ isDone = (setup = "finished")
    /\ known = FALSE

TurnOn ==
    /\ app = "runs"
    /\ wish' = "on"
    /\ passPending' = TRUE
    /\ UNCHANGED <<devices, work, app, epoch, startEpoch, listening, signedInAgain, openedAfterQuit>>

TurnOff ==
    /\ app = "runs"
    /\ epoch < EpochLimit
    /\ wish' = "off"
    /\ epoch' = epoch + 1
    /\ listening' = FALSE
    /\ UNCHANGED <<devices, work, app, startEpoch, passPending, signedInAgain, openedAfterQuit>>

ChangeDevices(count) ==
    /\ app = "runs"
    /\ devices' = count
    /\ passPending' = TRUE
    /\ UNCHANGED <<wish, work, app, epoch, startEpoch, listening, signedInAgain, openedAfterQuit>>

ChangeWork(next) ==
    /\ app = "runs"
    /\ work' = next
    /\ passPending' = TRUE
    /\ UNCHANGED <<wish, devices, app, epoch, startEpoch, listening, signedInAgain, openedAfterQuit>>

BeginStart ==
    /\ app = "runs"
    /\ passPending
    /\ startEpoch = 0
    /\ epoch < EpochLimit
    /\ ~listening
    /\ Goal(wish, devices, work)
    /\ epoch' = epoch + 1
    /\ startEpoch' = epoch + 1
    /\ passPending' = FALSE
    /\ UNCHANGED <<wish, devices, work, app, listening, signedInAgain, openedAfterQuit>>

FinishStart ==
    /\ app = "runs"
    /\ startEpoch > 0
    /\ listening' = (startEpoch = epoch \/ listening)
    /\ startEpoch' = 0
    /\ UNCHANGED <<wish, devices, work, app, epoch, passPending, signedInAgain, openedAfterQuit>>

StopWithoutGoal ==
    /\ app = "runs"
    /\ passPending
    /\ startEpoch = 0
    /\ ~Goal(wish, devices, work)
    /\ listening' = FALSE
    /\ passPending' = FALSE
    /\ UNCHANGED <<wish, devices, work, app, epoch, startEpoch, signedInAgain, openedAfterQuit>>

KeepListening ==
    /\ app = "runs"
    /\ passPending
    /\ startEpoch = 0
    /\ listening
    /\ Goal(wish, devices, work)
    /\ passPending' = FALSE
    /\ UNCHANGED <<wish, devices, work, app, epoch, startEpoch, listening, signedInAgain, openedAfterQuit>>

End(how) ==
    /\ app = "runs"
    /\ app' = how
    /\ listening' = FALSE
    /\ startEpoch' = 0
    /\ work' = {}
    /\ signedInAgain' = FALSE
    /\ UNCHANGED <<wish, devices, epoch, passPending, openedAfterQuit>>

SignInAgain ==
    /\ app # "runs"
    /\ signedInAgain' = TRUE
    /\ UNCHANGED <<wish, devices, work, app, epoch, startEpoch, listening, passPending, openedAfterQuit>>

KeeperOpens ==
    /\ app = "fault" \/ (app = "quit" /\ signedInAgain)
    /\ reopen' = FALSE
    /\ openedAfterQuit' = (openedAfterQuit \/ (app = "quit" /\ ~signedInAgain))
    /\ app' = "runs"
    /\ passPending' = TRUE
    /\ signedInAgain' = FALSE
    /\ UNCHANGED <<wish, devices, work, epoch, startEpoch, listening, setup, allowed, skipped, isDone>>

SaveOpenSetup ==
    /\ app = "runs"
    /\ setup = "unsaved"
    /\ wish = "notSet"
    /\ setup' = "open"
    /\ UNCHANGED <<mac, allowed, skipped, reopen, isDone>>

ChangePermission ==
    /\ allowed' = ~allowed
    /\ UNCHANGED <<mac, setup, skipped, reopen, isDone>>

Skip ==
    /\ app = "runs"
    /\ Page = "permission"
    /\ skipped' = TRUE
    /\ UNCHANGED <<mac, setup, allowed, reopen, isDone>>

ShowCode ==
    /\ app = "runs"
    /\ Page = "explainCode"
    /\ setup = "open"
    /\ wish' = "on"
    /\ work' = work \union {"pairing"}
    /\ passPending' = TRUE
    /\ UNCHANGED <<devices, app, epoch, startEpoch, listening, signedInAgain, openedAfterQuit, own>>

FinishSetup ==
    /\ app = "runs"
    /\ setup = "open"
    /\ Page = "homeAndAway"
    /\ setup' = "finished"
    /\ isDone' = TRUE
    /\ wish' = IF wish = "notSet" THEN "on" ELSE wish
    /\ passPending' = TRUE
    /\ UNCHANGED <<devices, work, app, epoch, startEpoch, listening, signedInAgain, openedAfterQuit, allowed, skipped,
        reopen>>

RestartVetro ==
    /\ app = "runs"
    /\ reopen' = TRUE
    /\ app' = "quit"
    /\ listening' = FALSE
    /\ startEpoch' = 0
    /\ work' = {}
    /\ signedInAgain' = FALSE
    /\ UNCHANGED <<wish, devices, epoch, passPending, openedAfterQuit, setup, allowed, skipped, isDone>>

ReopenHelperOpens ==
    /\ app = "quit"
    /\ reopen
    /\ reopen' = FALSE
    /\ app' = "runs"
    /\ passPending' = TRUE
    /\ signedInAgain' = FALSE
    /\ UNCHANGED <<wish, devices, work, epoch, startEpoch, listening, openedAfterQuit, setup, allowed, skipped, isDone>>

ReadDevices ==
    /\ app = "runs"
    /\ known' = TRUE
    /\ UNCHANGED <<mac, own>>

Next ==
    \/ ReadDevices
    \/ /\ \/ SaveOpenSetup
          \/ ChangePermission
          \/ Skip
          \/ ShowCode
          \/ FinishSetup
          \/ RestartVetro
          \/ ReopenHelperOpens
          \/ KeeperOpens
          \/ /\ UNCHANGED own
             /\ \/ (~IsSetupOpen \/ setup = "open") /\ TurnOn
                \/ TurnOff
                \/ \E count \in 0..1 : ChangeDevices(count)
                \/ \E next \in SUBSET Works : ChangeWork(next)
                \/ BeginStart
                \/ FinishStart
                \/ StopWithoutGoal
                \/ KeepListening
                \/ \E how \in {"quit", "fault"} : End(how)
                \/ SignInAgain
       /\ known' = (known /\ app' = "runs")

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ wish \in Wishes
    /\ devices \in 0..1
    /\ work \subseteq Works
    /\ app \in Apps
    /\ epoch \in 0..EpochLimit
    /\ startEpoch \in 0..EpochLimit
    /\ listening \in BOOLEAN
    /\ passPending \in BOOLEAN
    /\ signedInAgain \in BOOLEAN
    /\ openedAfterQuit \in BOOLEAN
    /\ setup \in Setups
    /\ allowed \in BOOLEAN
    /\ skipped \in BOOLEAN
    /\ reopen \in BOOLEAN
    /\ isDone \in BOOLEAN
    /\ known \in BOOLEAN

NoListenerWithoutTheOwner ==
    wish # "on" => ~listening

NoListenerForNobody ==
    (listening /\ ~passPending) => (devices > 0 \/ work # {})

AQuitStaysClosed ==
    ~openedAfterQuit

OnlyDoneEndsTheSetup ==
    (setup # "unsaved" /\ ~isDone) => IsSetupOpen

AFinishedSetupStaysClosed ==
    isDone => Page = "none"

PageAfterTheRead ==
    IF ~IsSetupOpen THEN "none"
    ELSE IF ~allowed /\ ~skipped THEN "permission"
    ELSE IF devices > 0 THEN "homeAndAway"
    ELSE IF wish = "on" THEN "scan" ELSE "explainCode"

NoWrongPageBeforeTheRead ==
    (app = "runs" /\ ~known) => Page \in {"none", "permission", "readingDevices"}

ARestartKeepsThePage ==
    [][((app = "runs") # (app' = "runs")) => PageAfterTheRead' = PageAfterTheRead]_vars
====
