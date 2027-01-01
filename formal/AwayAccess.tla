----------------------------- MODULE AwayAccess -----------------------------
(* One Mac with only a local address, and the cards that lead to Tailscale.
   setUp means that both devices are signed in. A VPN is not in the model. *)

VARIABLES place, tried, answers, wish, askedNow, offerClosed, hadSession, practice, setUp

vars == <<place, tried, answers, wish, askedNow, offerClosed, hadSession, practice, setUp>>

Places == {"home", "street", "hotspot"}

OnCellular == place \in {"street", "hotspot"}

Reachable == setUp \/ place \in {"home", "hotspot"}

AwayCard == ~setUp /\ OnCellular /\ tried /\ ~answers /\ (wish = "none" \/ askedNow)

BackCard == ~setUp /\ tried /\ answers /\ wish = "remind"

OfferCard ==
    /\ ~setUp
    /\ hadSession
    /\ practice = "ended"
    /\ ~offerClosed
    /\ tried
    /\ answers
    /\ wish # "closed"
    /\ ~BackCard

TypeOK ==
    /\ place \in Places
    /\ tried \in BOOLEAN
    /\ answers \in BOOLEAN
    /\ wish \in {"none", "remind", "closed"}
    /\ askedNow \in BOOLEAN
    /\ offerClosed \in BOOLEAN
    /\ hadSession \in BOOLEAN
    /\ practice \in {"waits", "runs", "ended"}
    /\ setUp \in BOOLEAN

Init ==
    /\ place = "home"
    /\ tried = FALSE
    /\ answers = FALSE
    /\ wish = "none"
    /\ askedNow = FALSE
    /\ offerClosed = FALSE
    /\ hadSession = FALSE
    /\ practice = "waits"
    /\ setUp = FALSE

Move(next) ==
    /\ next # place
    /\ practice # "runs"
    /\ place' = next
    /\ tried' = FALSE
    /\ answers' = FALSE
    /\ askedNow' = FALSE
    /\ UNCHANGED <<wish, offerClosed, hadSession, practice, setUp>>

Check(isAwake) ==
    /\ practice # "runs"
    /\ tried' = TRUE
    /\ answers' = (isAwake /\ Reachable)
    /\ UNCHANGED <<place, wish, askedNow, offerClosed, hadSession, practice, setUp>>

TapMac ==
    /\ practice # "runs"
    /\ tried' = TRUE
    /\ \E isAwake \in BOOLEAN :
        LET opens == isAwake /\ Reachable IN
        /\ answers' = opens
        /\ askedNow' = (askedNow \/ (~opens /\ OnCellular /\ ~setUp))
        /\ hadSession' = (hadSession \/ (opens /\ place # "street"))
        /\ practice' = IF opens /\ practice = "waits" THEN "runs" ELSE practice
    /\ UNCHANGED <<place, wish, offerClosed, setUp>>

EndPractice ==
    /\ practice = "runs"
    /\ practice' = "ended"
    /\ UNCHANGED <<place, tried, answers, wish, askedNow, offerClosed, hadSession, setUp>>

RemindMe ==
    /\ AwayCard
    /\ wish' = "remind"
    /\ askedNow' = FALSE
    /\ UNCHANGED <<place, tried, answers, offerClosed, hadSession, practice, setUp>>

RemindMeOnThePage ==
    /\ ~setUp
    /\ practice # "runs"
    /\ ~answers
    /\ wish' = "remind"
    /\ askedNow' = FALSE
    /\ UNCHANGED <<place, tried, answers, offerClosed, hadSession, practice, setUp>>

AnswerTheReminder ==
    /\ BackCard
    /\ wish' = "closed"
    /\ askedNow' = FALSE
    /\ UNCHANGED <<place, tried, answers, offerClosed, hadSession, practice, setUp>>

CloseOffer ==
    /\ OfferCard
    /\ offerClosed' = TRUE
    /\ UNCHANGED <<place, tried, answers, wish, askedNow, hadSession, practice, setUp>>

SetUpAtTheMac ==
    /\ place = "home"
    /\ ~setUp
    /\ setUp' = TRUE
    /\ UNCHANGED <<place, tried, answers, wish, askedNow, offerClosed, hadSession, practice>>

Next ==
    \/ \E next \in Places : Move(next)
    \/ \E isAwake \in BOOLEAN : Check(isAwake)
    \/ TapMac
    \/ EndPractice
    \/ RemindMe
    \/ RemindMeOnThePage
    \/ AnswerTheReminder
    \/ CloseOffer
    \/ SetUpAtTheMac

Spec == Init /\ [][Next]_vars

TheMacIsAskedFirst == AwayCard => tried

AMacOnTheHotspotIsNotAway == (answers /\ place = "hotspot") => ~AwayCard

NoCardAfterTheSetup == setUp => ~(AwayCard \/ BackCard \/ OfferCard)

NoOfferInThePractice == practice = "runs" => ~OfferCard

OneCardAtATime ==
    /\ ~(AwayCard /\ BackCard)
    /\ ~(AwayCard /\ OfferCard)
    /\ ~(BackCard /\ OfferCard)

ANoChangesOnlyToAReminder == [][(wish = "closed" /\ wish' # "closed") => (wish' = "remind" /\ UNCHANGED <<place, tried, answers>>)]_vars

AClosedOfferStaysClosed == [][offerClosed => offerClosed']_vars

=============================================================================
