---- MODULE WebsiteCopyContract ----
EXTENDS Naturals

Protocols == {2, 3}
Features == {"tailscale", "sleep", "wake"}
Shipped == {"tailscale"}
InVersion1 == {"tailscale", "sleep"}
Labels == {"none", "1.0", "later"}
Marks == {"Apple", "Tailscale"}

VARIABLES
    clientProtocol,
    draftOffer,
    draftLabel,
    draftNamed,
    draftCredited,
    liveOffer,
    liveClient,
    liveLabel,
    liveNamed,
    liveCredited

draftVars == <<draftOffer, draftLabel, draftNamed, draftCredited>>
liveVars == <<liveOffer, liveClient, liveLabel, liveNamed, liveCredited>>
vars == <<clientProtocol, draftVars, liveVars>>

RequiredLabel(f) ==
    IF f \in Shipped THEN "none"
    ELSE IF f \in InVersion1 THEN "1.0"
    ELSE "later"

TypeOK ==
    /\ clientProtocol \in Protocols
    /\ draftOffer \in Protocols
    /\ draftLabel \in [Features -> Labels]
    /\ draftNamed \subseteq Marks
    /\ draftCredited \subseteq Marks
    /\ liveOffer \in Protocols
    /\ liveClient \in Protocols
    /\ liveLabel \in [Features -> Labels]
    /\ liveNamed \subseteq Marks
    /\ liveCredited \subseteq Marks

Init ==
    /\ clientProtocol = 2
    /\ draftOffer = 2
    /\ draftLabel = [f \in Features |-> RequiredLabel(f)]
    /\ draftNamed = {}
    /\ draftCredited = {}
    /\ liveOffer = 2
    /\ liveClient = 2
    /\ liveLabel = [f \in Features |-> RequiredLabel(f)]
    /\ liveNamed = {}
    /\ liveCredited = {}

RaiseClientProtocol ==
    /\ clientProtocol = 2
    /\ clientProtocol' = 3
    /\ UNCHANGED <<draftVars, liveVars>>

EditCopy ==
    /\ \E offer \in Protocols, label \in [Features -> Labels], named \in SUBSET Marks, credited \in SUBSET Marks :
        /\ draftOffer' = offer
        /\ draftLabel' = label
        /\ draftNamed' = named
        /\ draftCredited' = credited
    /\ UNCHANGED <<clientProtocol, liveVars>>

Publish ==
    /\ draftOffer = clientProtocol
    /\ \A f \in Features : draftLabel[f] = RequiredLabel(f)
    /\ draftNamed \subseteq draftCredited
    /\ liveOffer' = draftOffer
    /\ liveClient' = clientProtocol
    /\ liveLabel' = draftLabel
    /\ liveNamed' = draftNamed
    /\ liveCredited' = draftCredited
    /\ UNCHANGED <<clientProtocol, draftVars>>

Next ==
    \/ RaiseClientProtocol
    \/ EditCopy
    \/ Publish

Spec == Init /\ [][Next]_vars

LiveOfferMatchesClientAtPublish == liveOffer = liveClient

LiveLabelsMatchAvailability == \A f \in Features : liveLabel[f] = RequiredLabel(f)

LiveCreditsEachNamedMark == liveNamed \subseteq liveCredited

====
