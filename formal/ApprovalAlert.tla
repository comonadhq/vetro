--------------------------- MODULE ApprovalAlert ---------------------------
EXTENDS Naturals

CONSTANTS ConnectTime, AllTime

VARIABLES
    phase,
    clock,
    session,
    records,
    asked,
    askedLate

vars == <<phase, clock, session, records, asked, askedLate>>

TypeOK ==
    /\ phase \in {"idle", "waiting", "asking", "over"}
    /\ clock \in 0..AllTime
    /\ session \in BOOLEAN
    /\ records \in 0..1
    /\ asked \in 0..2
    /\ askedLate \in BOOLEAN

Init ==
    /\ phase = "idle"
    /\ clock = 0
    /\ session \in BOOLEAN
    /\ records = 0
    /\ asked = 0
    /\ askedLate = FALSE

AskNow ==
    /\ phase = "idle"
    /\ session
    /\ phase' = "asking"
    /\ asked' = asked + 1
    /\ UNCHANGED <<clock, session, records, askedLate>>

SendTheAlert ==
    /\ phase = "idle"
    /\ ~session
    /\ phase' = "waiting"
    /\ records' = 1
    /\ UNCHANGED <<clock, session, asked, askedLate>>

PhoneConnects ==
    /\ ~session
    /\ session' = TRUE
    /\ UNCHANGED <<phase, clock, records, asked, askedLate>>

PassTime ==
    /\ phase \in {"waiting", "asking"}
    /\ clock < AllTime
    /\ clock' = clock + 1
    /\ UNCHANGED <<phase, session, records, asked, askedLate>>

AskAfterTheAlert ==
    /\ phase = "waiting"
    /\ session
    /\ clock <= ConnectTime
    /\ phase' = "asking"
    /\ records' = 0
    /\ asked' = asked + 1
    /\ askedLate' = (askedLate \/ clock > ConnectTime)
    /\ UNCHANGED <<clock, session>>

GiveUp ==
    /\ phase = "waiting"
    /\ clock >= ConnectTime
    /\ phase' = "over"
    /\ records' = 0
    /\ UNCHANGED <<clock, session, asked, askedLate>>

EndTheRequest ==
    /\ phase = "asking"
    /\ phase' = "over"
    /\ UNCHANGED <<clock, session, records, asked, askedLate>>

Rest ==
    /\ phase = "over" \/ clock = AllTime
    /\ UNCHANGED vars

Next ==
    \/ AskNow
    \/ SendTheAlert
    \/ PhoneConnects
    \/ PassTime
    \/ AskAfterTheAlert
    \/ GiveUp
    \/ EndTheRequest
    \/ Rest

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(PassTime)
    /\ WF_vars(AskNow)
    /\ WF_vars(SendTheAlert)
    /\ WF_vars(GiveUp)
    /\ WF_vars(EndTheRequest)

NoLateQuestion == ~askedLate

OneQuestion == asked <= 1

NoRecordStays == phase \in {"asking", "over"} => records = 0

EachRequestEnds == <>(phase = "over")

=============================================================================
