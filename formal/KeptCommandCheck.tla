-------------------------- MODULE KeptCommandCheck --------------------------
EXTENDS Integers, FiniteSets

CONSTANTS Commands, MaxChanges

VARIABLES isOpen, word, question, sent, typed, rows, changes

vars == <<isOpen, word, question, sent, typed, rows, changes>>

All == 1..Commands

TypeOK ==
    /\ isOpen \in BOOLEAN
    /\ word \in {"empty", "typed"}
    /\ question \subseteq All
    /\ sent \subseteq All
    /\ typed \in {"none", "running", "answered", "stopped"}
    /\ rows \subseteq All
    /\ changes \in 0..MaxChanges

Init ==
    /\ isOpen = FALSE
    /\ word = "empty"
    /\ question = {}
    /\ sent = {}
    /\ typed = "none"
    /\ rows = {}
    /\ changes = 0

Stopped == IF typed = "running" THEN "stopped" ELSE typed

OpenSheet ==
    /\ ~isOpen
    /\ isOpen' = TRUE
    /\ word' = "empty"
    /\ question' = {1}
    /\ sent' = sent \cup {1}
    /\ UNCHANGED <<typed, rows, changes>>

AnswerQuestion ==
    /\ \E c \in sent :
        /\ sent' = IF c \in question /\ c < Commands THEN (sent \ {c}) \cup {c + 1} ELSE sent \ {c}
        /\ question' = IF c \in question THEN (IF c < Commands THEN {c + 1} ELSE {}) ELSE question
        /\ rows' = IF c \in question THEN rows \cup {c} ELSE rows
        /\ typed' = IF c \in question /\ c < Commands THEN Stopped ELSE typed
    /\ UNCHANGED <<isOpen, word, changes>>

TypeAWord ==
    /\ isOpen
    /\ word = "empty"
    /\ changes < MaxChanges
    /\ word' = "typed"
    /\ question' = {}
    /\ typed' = "running"
    /\ changes' = changes + 1
    /\ UNCHANGED <<isOpen, sent, rows>>

AnswerTheWord ==
    /\ typed = "running"
    /\ typed' = "answered"
    /\ UNCHANGED <<isOpen, word, question, sent, rows, changes>>

ClearTheWord ==
    /\ isOpen
    /\ word = "typed"
    /\ word' = "empty"
    /\ question' = {1}
    /\ sent' = sent \cup {1}
    /\ typed' = "none"
    /\ UNCHANGED <<isOpen, rows, changes>>

CloseSheet ==
    /\ isOpen
    /\ changes < MaxChanges
    /\ isOpen' = FALSE
    /\ word' = "empty"
    /\ question' = {}
    /\ typed' = "none"
    /\ rows' = {}
    /\ changes' = changes + 1
    /\ UNCHANGED sent

Rest ==
    /\ changes = MaxChanges
    /\ UNCHANGED vars

Next ==
    \/ OpenSheet
    \/ AnswerQuestion
    \/ TypeAWord
    \/ AnswerTheWord
    \/ ClearTheWord
    \/ CloseSheet
    \/ Rest

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(OpenSheet)
    /\ WF_vars(AnswerQuestion)
    /\ WF_vars(ClearTheWord)

OneQuestionAtATime == Cardinality(question) <= 1

ATypedSearchContinues == typed # "stopped"

AClosedSheetKeepsNoState == ~isOpen => rows = {} /\ question = {}

EachKeptCommandGetsItsState == <>(isOpen /\ rows = All)

=============================================================================
