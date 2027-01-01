---------------------------- MODULE BlackScreens ----------------------------

VARIABLES host, session, control, person, wish, start, watching, pipe, helper, stuck, hidden, picture

vars == <<host, session, control, person, wish, start, watching, pipe, helper, stuck, hidden, picture>>

WithTheHelper == {"starting with it", "with it"}

WithoutTheHelper == {"starting without it", "without it"}

LiveHelper == {"clear", "told", "black"}

TypeOK ==
    /\ host \in {"running", "dead"}
    /\ session \in BOOLEAN
    /\ control \in BOOLEAN
    /\ person \in BOOLEAN
    /\ wish \in {"none", "new", "allowed"}
    /\ start \in {"none", "waiting", "starting", "on"}
    /\ watching \in BOOLEAN
    /\ pipe \in {"none", "open", "closed"}
    /\ helper \in {"none", "gone"} \cup LiveHelper
    /\ stuck \in {"no", "main thread", "whole process"}
    /\ hidden \in BOOLEAN
    /\ picture \in {"none"} \cup WithTheHelper \cup WithoutTheHelper

Init ==
    /\ host = "running"
    /\ session = FALSE
    /\ control \in BOOLEAN
    /\ person = FALSE
    /\ wish = "none"
    /\ start = "none"
    /\ watching = FALSE
    /\ pipe = "none"
    /\ helper = "none"
    /\ stuck = "no"
    /\ hidden = FALSE
    /\ picture = "none"

TurnOff ==
    /\ start' = "none"
    /\ watching' = FALSE
    /\ pipe' = IF start = "on" THEN "closed" ELSE pipe

EndBlackScreens ==
    /\ wish' = "none"
    /\ TurnOff

StartSession ==
    /\ host = "running"
    /\ ~session
    /\ session' = TRUE
    /\ UNCHANGED <<host, control, person, wish, start, watching, pipe, helper, stuck, hidden, picture>>

EndSession ==
    /\ host = "running"
    /\ session
    /\ session' = FALSE
    /\ EndBlackScreens
    /\ UNCHANGED <<host, control, person, helper, stuck, hidden, picture>>

LoseControl ==
    /\ host = "running"
    /\ control
    /\ control' = FALSE
    /\ EndBlackScreens
    /\ UNCHANGED <<host, session, person, helper, stuck, hidden, picture>>

GetControl ==
    /\ host = "running"
    /\ ~control
    /\ control' = TRUE
    /\ UNCHANGED <<host, session, person, wish, start, watching, pipe, helper, stuck, hidden, picture>>

Ask ==
    /\ host = "running"
    /\ session
    /\ wish = "none"
    /\ wish' = "new"
    /\ UNCHANGED <<host, session, control, person, start, watching, pipe, helper, stuck, hidden, picture>>

CheckAccess ==
    /\ host = "running"
    /\ wish = "new"
    /\ wish' = IF control THEN "allowed" ELSE "none"
    /\ UNCHANGED <<host, session, control, person, start, watching, pipe, helper, stuck, hidden, picture>>

TurnOn ==
    /\ host = "running"
    /\ wish = "allowed"
    /\ wish' = "none"
    /\ start' = IF start = "none" THEN "waiting" ELSE start
    /\ person' = (person /\ start # "none")
    /\ UNCHANGED <<host, session, control, watching, pipe, helper, stuck, hidden, picture>>

StartHelper ==
    /\ host = "running"
    /\ start = "waiting"
    /\ helper \in {"none", "gone"}
    /\ ~hidden
    /\ start' = "starting"
    /\ pipe' = "open"
    /\ helper' = "clear"
    /\ stuck' = "no"
    /\ picture' = CASE picture = "starting without it" -> "starting with it"
                    [] picture = "without it" -> "with it"
                    [] OTHER -> picture
    /\ UNCHANGED <<host, session, control, person, wish, watching, hidden>>

NameTheHelper ==
    /\ host = "running"
    /\ pipe = "open"
    /\ helper = "clear"
    /\ ~hidden
    /\ hidden' = TRUE
    /\ UNCHANGED <<host, session, control, person, wish, start, watching, pipe, helper, stuck, picture>>

Show ==
    /\ host = "running"
    /\ start = "starting"
    /\ pipe = "open"
    /\ helper = "clear"
    /\ hidden
    /\ picture \notin WithTheHelper
    /\ start' = "on"
    /\ watching' = TRUE
    /\ helper' = "told"
    /\ UNCHANGED <<host, session, control, person, wish, pipe, stuck, hidden, picture>>

FailTheStart ==
    /\ host = "running"
    /\ start = "starting"
    /\ start' = "none"
    /\ pipe' = "closed"
    /\ UNCHANGED <<host, session, control, person, wish, watching, helper, stuck, hidden, picture>>

GiveBackAnOldStart ==
    /\ host = "running"
    /\ pipe = "open"
    /\ start \in {"none", "waiting"}
    /\ pipe' = "closed"
    /\ UNCHANGED <<host, session, control, person, wish, start, watching, helper, stuck, hidden, picture>>

PhoneTurnsOff ==
    /\ host = "running"
    /\ session
    /\ EndBlackScreens
    /\ UNCHANGED <<host, session, control, person, helper, stuck, hidden, picture>>

PersonTouches ==
    /\ host = "running"
    /\ pipe = "open"
    /\ helper \in {"told", "black"}
    /\ person' = TRUE
    /\ IF watching
       THEN TurnOff
       ELSE UNCHANGED <<start, watching, pipe>>
    /\ UNCHANGED <<host, session, control, wish, helper, stuck, hidden, picture>>

TakeTheOrder ==
    /\ helper = "told"
    /\ stuck = "no"
    /\ helper' = "black"
    /\ UNCHANGED <<host, session, control, person, wish, start, watching, pipe, stuck, hidden, picture>>

HelperHangs ==
    /\ helper \in LiveHelper
    /\ stuck = "no"
    /\ stuck' \in {"main thread", "whole process"}
    /\ UNCHANGED <<host, session, control, person, wish, start, watching, pipe, helper, hidden, picture>>

HelperReadsTheEnd ==
    /\ pipe = "closed"
    /\ helper \in LiveHelper
    /\ stuck # "whole process"
    /\ helper' = "gone"
    /\ UNCHANGED <<host, session, control, person, wish, start, watching, pipe, stuck, hidden, picture>>

KillTheHelper ==
    /\ host = "running"
    /\ pipe = "closed"
    /\ helper \in LiveHelper
    /\ helper' = "gone"
    /\ UNCHANGED <<host, session, control, person, wish, start, watching, pipe, stuck, hidden, picture>>

HelperDies ==
    /\ helper \in LiveHelper
    /\ helper' = "gone"
    /\ pipe' = "closed"
    /\ UNCHANGED <<host, session, control, person, wish, start, watching, stuck, hidden, picture>>

NoticeTheEnd ==
    /\ host = "running"
    /\ helper = "gone"
    /\ start \in {"starting", "on"}
    /\ TurnOff
    /\ UNCHANGED <<host, session, control, person, wish, helper, stuck, hidden, picture>>

ForgetTheHelper ==
    /\ host = "running"
    /\ hidden
    /\ start \in {"none", "waiting"}
    /\ pipe = "closed"
    /\ helper = "gone"
    /\ hidden' = FALSE
    /\ UNCHANGED <<host, session, control, person, wish, start, watching, pipe, helper, stuck, picture>>

StartPicture ==
    /\ host = "running"
    /\ session
    /\ picture' = IF hidden THEN "starting without it" ELSE "starting with it"
    /\ UNCHANGED <<host, session, control, person, wish, start, watching, pipe, helper, stuck, hidden>>

FinishPicture ==
    /\ picture \in {"starting with it", "starting without it"}
    /\ picture' = IF picture = "starting with it" THEN "with it" ELSE "without it"
    /\ UNCHANGED <<host, session, control, person, wish, start, watching, pipe, helper, stuck, hidden>>

LoseTheHelper ==
    /\ host = "running"
    /\ picture = "starting without it"
    /\ picture' = "none"
    /\ EndBlackScreens
    /\ UNCHANGED <<host, session, control, person, helper, stuck, hidden>>

ChangeThePicture ==
    /\ host = "running"
    /\ picture = IF hidden THEN "with it" ELSE "without it"
    /\ picture' = IF hidden THEN "without it" ELSE "with it"
    /\ UNCHANGED <<host, session, control, person, wish, start, watching, pipe, helper, stuck, hidden>>

StopPicture ==
    /\ host = "running"
    /\ picture # "none"
    /\ picture' = "none"
    /\ UNCHANGED <<host, session, control, person, wish, start, watching, pipe, helper, stuck, hidden>>

HostDies ==
    /\ host = "running"
    /\ host' = "dead"
    /\ session' = FALSE
    /\ wish' = "none"
    /\ start' = "none"
    /\ watching' = FALSE
    /\ pipe' = IF pipe = "open" THEN "closed" ELSE pipe
    /\ picture' = "none"
    /\ UNCHANGED <<control, person, helper, stuck, hidden>>

Rest ==
    /\ host = "dead"
    /\ UNCHANGED vars

Next ==
    \/ StartSession
    \/ EndSession
    \/ LoseControl
    \/ GetControl
    \/ Ask
    \/ CheckAccess
    \/ TurnOn
    \/ StartHelper
    \/ NameTheHelper
    \/ Show
    \/ FailTheStart
    \/ GiveBackAnOldStart
    \/ PhoneTurnsOff
    \/ PersonTouches
    \/ TakeTheOrder
    \/ HelperHangs
    \/ HelperReadsTheEnd
    \/ KillTheHelper
    \/ HelperDies
    \/ NoticeTheEnd
    \/ ForgetTheHelper
    \/ StartPicture
    \/ FinishPicture
    \/ LoseTheHelper
    \/ ChangeThePicture
    \/ StopPicture
    \/ HostDies
    \/ Rest

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(HelperReadsTheEnd)
    /\ WF_vars(KillTheHelper)
    /\ WF_vars(NoticeTheEnd)

StaysBlack == pipe = "open" /\ helper \in {"told", "black"}

IsBack == helper # "black" \/ (host = "dead" /\ stuck = "whole process")

NoBlackPictureReachesThePhone == helper = "black" => picture \notin WithTheHelper

ABlackScreenHasASession == StaysBlack => session

ViewOnlyNeverKeepsBlackScreens == StaysBlack => control

APersonGetsThePictureAtOnce == StaysBlack => ~person

ADeadHostHoldsNoPipe == host = "dead" => pipe # "open"

EachEndBringsThePictureBack ==
    /\ host = "dead" ~> IsBack
    /\ ~session ~> IsBack
    /\ ~control ~> IsBack
    /\ person ~> IsBack
    /\ helper = "gone" ~> start # "on"

=============================================================================
