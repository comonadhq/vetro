---------------------------- MODULE BlackScreens ----------------------------

VARIABLES host, session, pipe, helper, hidden, picture

vars == <<host, session, pipe, helper, hidden, picture>>

WithTheHelper == {"starting with it", "with it"}

TypeOK ==
    /\ host \in {"running", "dead"}
    /\ session \in BOOLEAN
    /\ pipe \in {"none", "open", "closed"}
    /\ helper \in {"none", "clear", "black", "gone"}
    /\ hidden \in BOOLEAN
    /\ picture \in {"none", "starting without it", "without it"} \cup WithTheHelper

Init ==
    /\ host = "running"
    /\ session = FALSE
    /\ pipe = "none"
    /\ helper = "none"
    /\ hidden = FALSE
    /\ picture = "none"

StartSession ==
    /\ host = "running"
    /\ ~session
    /\ session' = TRUE
    /\ UNCHANGED <<host, pipe, helper, hidden, picture>>

StartPicture ==
    /\ host = "running"
    /\ session
    /\ picture' = IF hidden THEN "starting without it" ELSE "starting with it"
    /\ UNCHANGED <<host, session, pipe, helper, hidden>>

FinishPicture ==
    /\ picture \in {"starting with it", "starting without it"}
    /\ picture' = IF picture = "starting with it" THEN "with it" ELSE "without it"
    /\ UNCHANGED <<host, session, pipe, helper, hidden>>

StartHelper ==
    /\ host = "running"
    /\ session
    /\ helper \in {"none", "gone"}
    /\ ~hidden
    /\ helper' = "clear"
    /\ pipe' = "open"
    /\ UNCHANGED <<host, session, hidden, picture>>

NameTheHelper ==
    /\ host = "running"
    /\ pipe = "open"
    /\ helper = "clear"
    /\ hidden' = TRUE
    /\ UNCHANGED <<host, session, pipe, helper, picture>>

ChangeThePicture ==
    /\ host = "running"
    /\ hidden
    /\ picture = "with it"
    /\ picture' = "without it"
    /\ UNCHANGED <<host, session, pipe, helper, hidden>>

Show ==
    /\ host = "running"
    /\ pipe = "open"
    /\ helper = "clear"
    /\ hidden
    /\ picture \notin WithTheHelper
    /\ helper' = "black"
    /\ UNCHANGED <<host, session, pipe, hidden, picture>>

BringThePictureBack ==
    /\ host = "running"
    /\ pipe = "open"
    /\ pipe' = "closed"
    /\ UNCHANGED <<host, session, helper, hidden, picture>>

EndSession ==
    /\ host = "running"
    /\ session
    /\ session' = FALSE
    /\ picture' = "none"
    /\ pipe' = IF pipe = "open" THEN "closed" ELSE pipe
    /\ UNCHANGED <<host, helper, hidden>>

HostDies ==
    /\ host = "running"
    /\ host' = "dead"
    /\ session' = FALSE
    /\ picture' = "none"
    /\ pipe' = IF pipe = "open" THEN "closed" ELSE pipe
    /\ UNCHANGED <<helper, hidden>>

HelperEnds ==
    /\ pipe = "closed"
    /\ helper \in {"clear", "black"}
    /\ helper' = "gone"
    /\ UNCHANGED <<host, session, pipe, hidden, picture>>

HelperDies ==
    /\ helper \in {"clear", "black"}
    /\ helper' = "gone"
    /\ pipe' = "closed"
    /\ UNCHANGED <<host, session, hidden, picture>>

ForgetTheHelper ==
    /\ host = "running"
    /\ hidden
    /\ helper = "gone"
    /\ hidden' = FALSE
    /\ UNCHANGED <<host, session, pipe, helper, picture>>

Rest ==
    /\ host = "dead"
    /\ UNCHANGED vars

Next ==
    \/ StartSession
    \/ StartPicture
    \/ FinishPicture
    \/ StartHelper
    \/ NameTheHelper
    \/ ChangeThePicture
    \/ Show
    \/ BringThePictureBack
    \/ EndSession
    \/ HostDies
    \/ HelperEnds
    \/ HelperDies
    \/ ForgetTheHelper
    \/ Rest

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(HelperEnds)

NoBlackPictureReachesThePhone == helper = "black" => picture \notin WithTheHelper

ABlackScreenHasASession == helper = "black" /\ pipe = "open" => session

ADeadHostHoldsNoPipe == host = "dead" => pipe # "open"

EachHostEndBringsThePictureBack == host = "dead" ~> helper # "black"

EachSessionEndBringsThePictureBack == ~session ~> helper # "black"

EachEndBringsThePictureBack == pipe = "closed" ~> helper # "black"

=============================================================================
