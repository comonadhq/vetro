------------------------------ MODULE JobPress ------------------------------
EXTENDS Naturals

CONSTANTS Dialogs, Taps

VARIABLES
    dialog,
    lastDialog,
    shown,
    taps,
    answer,
    stage,
    blocked,
    lines,
    presses,
    wrongPress

vars == <<dialog, lastDialog, shown, taps, answer, stage, blocked, lines, presses, wrongPress>>

TypeOK ==
    /\ dialog \in 0..Dialogs
    /\ lastDialog \in 0..Dialogs
    /\ shown \in 0..Dialogs
    /\ taps \in 0..Taps
    /\ answer \in 0..Dialogs
    /\ stage \in {"free", "sent", "found", "logged"}
    /\ blocked \in BOOLEAN
    /\ lines \in 0..Taps
    /\ presses \in 0..(Taps + 1)
    /\ wrongPress \in BOOLEAN

Init ==
    /\ dialog = 0
    /\ lastDialog = 0
    /\ shown = 0
    /\ taps = 0
    /\ answer = 0
    /\ stage = "free"
    /\ blocked \in BOOLEAN
    /\ lines = 0
    /\ presses = 0
    /\ wrongPress = FALSE

DialogOpens ==
    /\ lastDialog < Dialogs
    /\ lastDialog' = lastDialog + 1
    /\ dialog' = lastDialog + 1
    /\ UNCHANGED <<shown, taps, answer, stage, blocked, lines, presses, wrongPress>>

DialogCloses ==
    /\ dialog # 0
    /\ dialog' = 0
    /\ UNCHANGED <<lastDialog, shown, taps, answer, stage, blocked, lines, presses, wrongPress>>

ShowOnThePhone ==
    /\ shown # dialog
    /\ shown' = dialog
    /\ UNCHANGED <<dialog, lastDialog, taps, answer, stage, blocked, lines, presses, wrongPress>>

TapAButton ==
    /\ stage = "free"
    /\ shown # 0
    /\ taps < Taps
    /\ taps' = taps + 1
    /\ answer' = shown
    /\ stage' = "sent"
    /\ UNCHANGED <<dialog, lastDialog, shown, blocked, lines, presses, wrongPress>>

ChangeTheBlock ==
    /\ blocked' = ~blocked
    /\ UNCHANGED <<dialog, lastDialog, shown, taps, answer, stage, lines, presses, wrongPress>>

End ==
    /\ stage' = "free"
    /\ answer' = 0

FindTheDialog ==
    /\ stage = "sent"
    /\ IF dialog = answer THEN stage' = "found" /\ UNCHANGED answer ELSE End
    /\ UNCHANGED <<dialog, lastDialog, shown, taps, blocked, lines, presses, wrongPress>>

WriteTheLine ==
    /\ stage = "found"
    /\ stage' = "logged"
    /\ lines' = lines + 1
    /\ UNCHANGED <<dialog, lastDialog, shown, taps, answer, blocked, presses, wrongPress>>

LookAgainAndPress ==
    /\ stage = "logged"
    /\ IF dialog = answer /\ ~blocked
       THEN /\ presses' = presses + 1
            /\ wrongPress' = (wrongPress \/ dialog # answer \/ blocked)
       ELSE UNCHANGED <<presses, wrongPress>>
    /\ End
    /\ UNCHANGED <<dialog, lastDialog, shown, taps, blocked, lines>>

Next ==
    \/ DialogOpens
    \/ DialogCloses
    \/ ShowOnThePhone
    \/ TapAButton
    \/ ChangeTheBlock
    \/ FindTheDialog
    \/ WriteTheLine
    \/ LookAgainAndPress

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(FindTheDialog)
    /\ WF_vars(WriteTheLine)
    /\ WF_vars(LookAgainAndPress)

NoPressOfAnotherDialog == ~wrongPress

OneTapGivesOnePress == presses <= taps

EachPressHasALineBefore == presses <= lines

EachAnswerEnds == (stage = "sent") ~> (stage = "free")

=============================================================================
