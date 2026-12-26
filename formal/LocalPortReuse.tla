---- MODULE LocalPortReuse ----
EXTENDS Integers

VARIABLES
    listening,
    held,
    remembered,
    failedDials,
    openDials

vars == <<listening, held, remembered, failedDials, openDials>>

Ports == 1..3
Pairs == Ports \X Ports

TypeOK ==
    /\ listening \subseteq Ports
    /\ held \subseteq Pairs
    /\ remembered \subseteq Pairs
    /\ failedDials \in BOOLEAN
    /\ openDials \subseteq Pairs

Init ==
    /\ listening = {}
    /\ held = {}
    /\ remembered = {}
    /\ failedDials = FALSE
    /\ openDials = {}

UsedByClients == {pair[1] : pair \in openDials}

Listen(port) ==
    /\ port \notin listening
    /\ port \notin UsedByClients
    /\ listening' = listening \cup {port}
    /\ UNCHANGED <<held, remembered, failedDials, openDials>>

StopListening(port) ==
    /\ port \in listening
    /\ ~\E pair \in openDials : pair[2] = port
    /\ listening' = listening \ {port}
    /\ UNCHANGED <<held, remembered, failedDials, openDials>>

FreshPorts(server) ==
    {port \in Ports \ (listening \cup UsedByClients) : <<port, server>> \notin held}

Connect(local, server) ==
    IF <<local, server>> \in held
    THEN failedDials' = TRUE /\ UNCHANGED openDials
    ELSE openDials' = openDials \cup {<<local, server>>} /\ UNCHANGED failedDials

DialWithOwnPort(server) ==
    /\ server \in listening
    /\ \E local \in FreshPorts(server) : Connect(local, server)
    /\ UNCHANGED <<listening, held, remembered>>

EndDial(pair) ==
    /\ pair \in openDials
    /\ openDials' = openDials \ {pair}
    /\ held' = held \cup {<<pair[2], pair[1]>>}
    /\ remembered' = remembered \cup {<<pair[2], pair[1]>>}
    /\ UNCHANGED <<listening, failedDials>>

Forget(pair) ==
    /\ pair \in remembered
    /\ remembered' = remembered \ {pair}
    /\ held' = held \ {pair}
    /\ UNCHANGED <<listening, failedDials, openDials>>

Next ==
    \/ \E port \in Ports : Listen(port) \/ StopListening(port) \/ DialWithOwnPort(port)
    \/ \E pair \in Pairs : EndDial(pair) \/ Forget(pair)

Spec == Init /\ [][Next]_vars

NoDialFailsBecauseOfAnEarlierOne == ~failedDials
====
