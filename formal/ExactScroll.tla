---- MODULE ExactScroll ----
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS MaxInputs, MaxScrolls

VARIABLES
    sent,
    scroll,
    way,
    held,
    posted,
    dropped,
    questions,
    waits,
    maps

vars == <<sent, scroll, way, held, posted, dropped, questions, waits, maps>>

Key == 0

TypeOK ==
    /\ sent \in 0..MaxInputs
    /\ scroll \in 0..MaxScrolls
    /\ way \in {"plain", "phases", "undecided"}
    /\ Len(held) <= MaxInputs
    /\ Len(posted) <= MaxInputs
    /\ dropped \subseteq 1..MaxInputs
    /\ questions \subseteq 1..MaxScrolls
    /\ waits \subseteq 1..MaxScrolls
    /\ maps \subseteq 1..MaxScrolls

Init ==
    /\ sent = 0
    /\ scroll = 0
    /\ way = "plain"
    /\ held = <<>>
    /\ posted = <<>>
    /\ dropped = {}
    /\ questions = {}
    /\ waits = {}
    /\ maps = {}

Passed(chosen) == [place \in 1..Len(held) |-> <<held[place][1], held[place][2], chosen>>]

BeginAScroll ==
    /\ sent < MaxInputs
    /\ scroll < MaxScrolls
    /\ sent' = sent + 1
    /\ scroll' = scroll + 1
    /\ posted' = posted \o Passed("plain")
    /\ held' = <<<<sent + 1, scroll + 1>>>>
    /\ way' = "undecided"
    /\ questions' = questions \cup {scroll + 1}
    /\ waits' = waits \cup {scroll + 1}
    /\ UNCHANGED <<dropped, maps>>

SendAStep ==
    /\ sent < MaxInputs
    /\ scroll > 0
    /\ sent' = sent + 1
    /\ IF way = "undecided"
       THEN /\ held' = Append(held, <<sent + 1, scroll>>)
            /\ UNCHANGED posted
       ELSE /\ posted' = Append(posted, <<sent + 1, scroll, way>>)
            /\ UNCHANGED held
    /\ UNCHANGED <<scroll, way, dropped, questions, waits, maps>>

PressAKey ==
    /\ sent < MaxInputs
    /\ sent' = sent + 1
    /\ posted' = Append(posted \o Passed("plain"), <<sent + 1, Key, "key">>)
    /\ held' = <<>>
    /\ way' = IF way = "undecided" THEN "plain" ELSE way
    /\ UNCHANGED <<scroll, dropped, questions, waits, maps>>

Decide(chosen) ==
    /\ way' = chosen
    /\ posted' = posted \o Passed(chosen)
    /\ held' = <<>>

TheMacAnswers ==
    /\ \E question \in questions, isMap \in BOOLEAN :
        /\ questions' = questions \ {question}
        /\ maps' = IF isMap THEN maps \cup {question} ELSE maps
        /\ IF question = scroll /\ way = "undecided"
           THEN Decide(IF isMap THEN "phases" ELSE "plain")
           ELSE UNCHANGED <<way, posted, held>>
    /\ UNCHANGED <<sent, scroll, dropped, waits>>

TheTimeIsOver ==
    /\ \E question \in waits :
        /\ waits' = waits \ {question}
        /\ IF question = scroll /\ way = "undecided"
           THEN Decide("plain")
           ELSE UNCHANGED <<way, posted, held>>
    /\ UNCHANGED <<sent, scroll, dropped, questions, maps>>

StopTheInput ==
    /\ dropped' = dropped \cup {held[place][1] : place \in 1..Len(held)}
    /\ held' = <<>>
    /\ way' = IF way = "undecided" THEN "plain" ELSE way
    /\ UNCHANGED <<sent, scroll, posted, questions, waits, maps>>

Next ==
    \/ BeginAScroll
    \/ SendAStep
    \/ PressAKey
    \/ TheMacAnswers
    \/ TheTimeIsOver
    \/ StopTheInput

Spec == Init /\ [][Next]_vars /\ WF_vars(TheTimeIsOver)

NothingGetsLost ==
    1..sent = {posted[place][1] : place \in 1..Len(posted)}
        \cup {held[place][1] : place \in 1..Len(held)} \cup dropped

NothingOvertakes ==
    \A first, second \in 1..Len(posted) : first < second => posted[first][1] < posted[second][1]

OneScrollKeepsItsWay ==
    \A first, second \in 1..Len(posted) :
        posted[first][2] = posted[second][2] => posted[first][3] = posted[second][3]

OnlyAMapHasPhases ==
    \A place \in 1..Len(posted) : posted[place][3] = "phases" => posted[place][2] \in maps

NoStepWaitsForEver == (held # <<>>) ~> (held = <<>>)
====
