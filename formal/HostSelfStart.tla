---- MODULE HostSelfStart ----
EXTENDS Naturals

CONSTANT EpochLimit

Wishes == {"notSet", "on", "off"}
Works == {"pairing", "remoteSignIn"}
Apps == {"runs", "quit", "fault"}

VARIABLES wish, devices, work, app, epoch, startEpoch, listening, passPending, signedInAgain, openedAfterQuit

vars == <<wish, devices, work, app, epoch, startEpoch, listening, passPending, signedInAgain, openedAfterQuit>>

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

TurnOn ==
    /\ app = "runs"
    /\ wish' = "on"
    /\ passPending' = TRUE
    /\ UNCHANGED <<devices, work, app, epoch, startEpoch, listening, signedInAgain, openedAfterQuit>>

TurnOff ==
    /\ app = "runs"
    /\ epoch < EpochLimit
    /\ wish' = "off"
    /\ work' = {}
    /\ epoch' = epoch + 1
    /\ listening' = FALSE
    /\ UNCHANGED <<devices, app, startEpoch, passPending, signedInAgain, openedAfterQuit>>

ChangeDevices(count) ==
    /\ app = "runs"
    /\ devices' = count
    /\ passPending' = TRUE
    /\ UNCHANGED <<wish, work, app, epoch, startEpoch, listening, signedInAgain, openedAfterQuit>>

ChangeWork(next) ==
    /\ app = "runs"
    /\ wish = "on"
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
    /\ openedAfterQuit' = (openedAfterQuit \/ (app = "quit" /\ ~signedInAgain))
    /\ app' = "runs"
    /\ passPending' = TRUE
    /\ signedInAgain' = FALSE
    /\ UNCHANGED <<wish, devices, work, epoch, startEpoch, listening>>

Next ==
    \/ TurnOn
    \/ TurnOff
    \/ \E count \in 0..1 : ChangeDevices(count)
    \/ \E next \in SUBSET Works : ChangeWork(next)
    \/ BeginStart
    \/ FinishStart
    \/ StopWithoutGoal
    \/ KeepListening
    \/ \E how \in {"quit", "fault"} : End(how)
    \/ SignInAgain
    \/ KeeperOpens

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

NoListenerWithoutTheOwner ==
    wish # "on" => ~listening

NoListenerForNobody ==
    (listening /\ ~passPending) => (devices > 0 \/ work # {})

AQuitStaysClosed ==
    ~openedAfterQuit
====
