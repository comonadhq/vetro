---- MODULE NewAddresses ----
EXTENDS Integers

VARIABLES
    place,
    owner,
    name,
    gone,
    saved,
    session,
    wire,
    hasLostOwned,
    hasChangedOutside

vars == <<place, owner, name, gone, saved, session, wire, hasLostOwned, hasChangedOutside>>

Names == {1, 2}
Networks == {0, 10}
FoundByName == 8
NoList == [kind |-> "none", addresses |-> {}, isPaused |-> FALSE, gone |-> {}]

TypeOK ==
    /\ place \in Networks
    /\ owner \in {"off", "paused", "on"}
    /\ name \in Names
    /\ gone \subseteq Names
    /\ saved \subseteq Names \cup Networks \cup {9}
    /\ session \in Names \cup Networks \cup {-1, FoundByName}
    /\ wire.kind \in {"none", "mac", "forged"}
    /\ hasLostOwned \in BOOLEAN
    /\ hasChangedOutside \in BOOLEAN

IsLocalSession == session \in Networks \cup {FoundByName}

Init ==
    /\ place = 0
    /\ \/ owner = "off" /\ saved = {0}
       \/ owner = "on" /\ saved = {1}
    /\ name = 1
    /\ gone = {}
    /\ session = -1
    /\ wire = NoList
    /\ hasLostOwned = FALSE
    /\ hasChangedOutside = FALSE

TurnOn ==
    /\ owner # "on"
    /\ owner' = "on"
    /\ gone' = gone \ {name}
    /\ UNCHANGED <<place, name, saved, session, wire, hasLostOwned, hasChangedOutside>>

LoseConnection ==
    /\ owner = "on"
    /\ session # name
    /\ owner' = "paused"
    /\ UNCHANGED <<place, name, gone, saved, session, wire, hasLostOwned, hasChangedOutside>>

SignOut ==
    /\ owner # "off"
    /\ session # name
    /\ owner' = "off"
    /\ gone' = gone \cup {name}
    /\ UNCHANGED <<place, name, saved, session, wire, hasLostOwned, hasChangedOutside>>

Rename ==
    /\ name = 1
    /\ owner = "on"
    /\ name' = 2
    /\ gone' = gone \cup {1}
    /\ UNCHANGED <<place, owner, saved, session, wire, hasLostOwned, hasChangedOutside>>

MoveTheMac ==
    /\ ~IsLocalSession
    /\ place' \in Networks \ {place}
    /\ UNCHANGED <<owner, name, gone, saved, session, wire, hasLostOwned, hasChangedOutside>>

OpenSession ==
    /\ session = -1
    /\ session' \in {FoundByName} \cup (saved \cap ({place} \cup IF owner = "on" THEN {name} ELSE {}))
    /\ UNCHANGED <<place, owner, name, gone, saved, wire, hasLostOwned, hasChangedOutside>>

EndSession ==
    /\ session # -1
    /\ session' = -1
    /\ wire' = NoList
    /\ UNCHANGED <<place, owner, name, gone, saved, hasLostOwned, hasChangedOutside>>

SendList ==
    /\ session # -1
    /\ wire.kind = "none"
    /\ wire' = [
        kind |-> "mac",
        addresses |-> {place} \cup IF owner = "on" THEN {name} ELSE {},
        isPaused |-> owner = "paused",
        gone |-> gone]
    /\ UNCHANGED <<place, owner, name, gone, saved, session, hasLostOwned, hasChangedOutside>>

LoseTheNetwork ==
    /\ session # -1
    /\ wire.kind = "none"
    /\ wire' = [kind |-> "mac", addresses |-> {}, isPaused |-> owner # "off", gone |-> gone]
    /\ UNCHANGED <<place, owner, name, gone, saved, session, hasLostOwned, hasChangedOutside>>

ForgeList ==
    /\ wire.kind = "none"
    /\ wire' = [kind |-> "forged", addresses |-> {9}, isPaused |-> FALSE, gone |-> {}]
    /\ UNCHANGED <<place, owner, name, gone, saved, session, hasLostOwned, hasChangedOutside>>

ReceiveList ==
    /\ wire.kind # "none"
    /\ LET isAccepted == wire.kind = "mac" /\ session # -1
           paused == IF wire.isPaused THEN Names ELSE {}
           taught == wire.addresses \ (IF IsLocalSession THEN {} ELSE Networks)
           kept == saved \cap (wire.addresses \cup paused \cup {session} \cup Networks)
           next == kept \cup taught
           result == IF isAccepted /\ next # {} THEN next ELSE saved
       IN /\ saved' = result
          /\ hasLostOwned' = (hasLostOwned \/ ~((saved \ result) \subseteq wire.gone))
          /\ hasChangedOutside' = (hasChangedOutside \/ (~IsLocalSession /\ result \cap Networks # saved \cap Networks))
    /\ wire' = NoList
    /\ UNCHANGED <<place, owner, name, gone, session>>

Next ==
    \/ TurnOn
    \/ LoseConnection
    \/ SignOut
    \/ Rename
    \/ MoveTheMac
    \/ OpenSession
    \/ EndSession
    \/ SendList
    \/ LoseTheNetwork
    \/ ForgeList
    \/ ReceiveList

Spec == Init /\ [][Next]_vars

NeverWithoutAnAddress == saved # {}

TheSessionKeepsItsAddress == session \notin {-1, FoundByName} => session \in saved

OnlyTheOwnerRemoves == ~hasLostOwned

OnlyTheMacTeaches == 9 \notin saved

OutsideNoLocalAddressChanges == ~hasChangedOutside
====
