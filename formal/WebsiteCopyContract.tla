---- MODULE WebsiteCopyContract ----
EXTENDS Naturals

Protocols == {2, 3}
Features == {"tailscale", "sleep"}
InVersion1 == Features
Labels == {"none", "later"}
Marks == {"Apple", "Tailscale"}

VARIABLES
    clientProtocol,
    draftOffer,
    draftLabel,
    draftNamed,
    draftCredited,
    draftOldPlan,
    draftAppPagesClean,
    liveOffer,
    liveClient,
    liveLabel,
    liveNamed,
    liveCredited,
    liveOldPlan,
    liveAppPagesClean

draftVars == <<draftOffer, draftLabel, draftNamed, draftCredited, draftOldPlan, draftAppPagesClean>>
liveVars == <<liveOffer, liveClient, liveLabel, liveNamed, liveCredited, liveOldPlan, liveAppPagesClean>>
vars == <<clientProtocol, draftVars, liveVars>>

RequiredLabel(f) ==
    IF f \in InVersion1 THEN "none"
    ELSE "later"

TypeOK ==
    /\ clientProtocol \in Protocols
    /\ draftOffer \in Protocols
    /\ draftLabel \in [Features -> Labels]
    /\ draftNamed \subseteq Marks
    /\ draftCredited \subseteq Marks
    /\ draftOldPlan \in BOOLEAN
    /\ draftAppPagesClean \in BOOLEAN
    /\ liveOffer \in Protocols
    /\ liveClient \in Protocols
    /\ liveLabel \in [Features -> Labels]
    /\ liveNamed \subseteq Marks
    /\ liveCredited \subseteq Marks
    /\ liveOldPlan \in BOOLEAN
    /\ liveAppPagesClean \in BOOLEAN

Init ==
    /\ clientProtocol = 2
    /\ draftOffer = 2
    /\ draftLabel = [f \in Features |-> RequiredLabel(f)]
    /\ draftNamed = {}
    /\ draftCredited = {}
    /\ draftOldPlan = FALSE
    /\ draftAppPagesClean = TRUE
    /\ liveOffer = 2
    /\ liveClient = 2
    /\ liveLabel = [f \in Features |-> RequiredLabel(f)]
    /\ liveNamed = {}
    /\ liveCredited = {}
    /\ liveOldPlan = FALSE
    /\ liveAppPagesClean = TRUE

RaiseClientProtocol ==
    /\ clientProtocol = 2
    /\ clientProtocol' = 3
    /\ UNCHANGED <<draftVars, liveVars>>

EditCopy ==
    /\ \E offer \in Protocols, label \in [Features -> Labels], named \in SUBSET Marks, credited \in SUBSET Marks,
          oldPlan \in BOOLEAN, appPagesClean \in BOOLEAN :
        /\ draftOffer' = offer
        /\ draftLabel' = label
        /\ draftNamed' = named
        /\ draftCredited' = credited
        /\ draftOldPlan' = oldPlan
        /\ draftAppPagesClean' = appPagesClean
    /\ UNCHANGED <<clientProtocol, liveVars>>

Publish ==
    /\ draftOffer = clientProtocol
    /\ \A f \in Features : draftLabel[f] = RequiredLabel(f)
    /\ draftNamed \subseteq draftCredited
    /\ ~draftOldPlan
    /\ draftAppPagesClean
    /\ liveOffer' = draftOffer
    /\ liveClient' = clientProtocol
    /\ liveLabel' = draftLabel
    /\ liveNamed' = draftNamed
    /\ liveCredited' = draftCredited
    /\ liveOldPlan' = draftOldPlan
    /\ liveAppPagesClean' = draftAppPagesClean
    /\ UNCHANGED <<clientProtocol, draftVars>>

Next ==
    \/ RaiseClientProtocol
    \/ EditCopy
    \/ Publish

Spec == Init /\ [][Next]_vars

LiveOfferMatchesClientAtPublish == liveOffer = liveClient

LiveLabelsMatchAvailability == \A f \in Features : liveLabel[f] = RequiredLabel(f)

LiveCreditsEachNamedMark == liveNamed \subseteq liveCredited

LiveOffersOnePlan == ~liveOldPlan

LiveAppPagesNameNoSelfBuild == liveAppPagesClean

====
