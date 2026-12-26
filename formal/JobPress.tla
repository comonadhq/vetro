------------------------------ MODULE JobPress ------------------------------
EXTENDS Naturals

CONSTANTS Dialogs, Taps, Life

VARIABLES
    dialog,
    lastDialog,
    shown,
    signAge,
    taps,
    answer,
    answerAge,
    tapAge,
    stage,
    blocked,
    stopped,
    lines,
    presses,
    wrongPress,
    latePress

world == <<dialog, lastDialog>>
phone == <<shown, signAge>>
sent == <<answer, answerAge, tapAge>>
right == <<blocked, stopped>>
done == <<lines, presses, wrongPress, latePress>>
vars == <<world, phone, taps, sent, stage, right, done>>

Ages == 0..(Life + 1)

Older(age) == IF age > Life THEN age ELSE age + 1

TypeOK ==
    /\ dialog \in 0..Dialogs
    /\ lastDialog \in 0..Dialogs
    /\ shown \in 0..Dialogs
    /\ signAge \in Ages
    /\ taps \in 0..Taps
    /\ answer \in 0..Dialogs
    /\ answerAge \in Ages
    /\ tapAge \in Ages
    /\ stage \in {"free", "sent", "found", "logged"}
    /\ blocked \in BOOLEAN
    /\ stopped \in BOOLEAN
    /\ lines \in 0..Taps
    /\ presses \in 0..(Taps + 1)
    /\ wrongPress \in BOOLEAN
    /\ latePress \in BOOLEAN

Init ==
    /\ dialog = 0
    /\ lastDialog = 0
    /\ shown = 0
    /\ signAge = 0
    /\ taps = 0
    /\ answer = 0
    /\ answerAge = 0
    /\ tapAge = 0
    /\ stage = "free"
    /\ blocked \in BOOLEAN
    /\ stopped = FALSE
    /\ lines = 0
    /\ presses = 0
    /\ wrongPress = FALSE
    /\ latePress = FALSE

DialogOpens ==
    /\ lastDialog < Dialogs
    /\ lastDialog' = lastDialog + 1
    /\ dialog' = lastDialog + 1
    /\ UNCHANGED <<phone, taps, sent, stage, right, done>>

DialogCloses ==
    /\ dialog # 0
    /\ dialog' = 0
    /\ UNCHANGED <<lastDialog, phone, taps, sent, stage, right, done>>

SignTheQuestion ==
    /\ shown # dialog \/ signAge # 0
    /\ shown' = dialog
    /\ signAge' = 0
    /\ UNCHANGED <<world, taps, sent, stage, right, done>>

PassTime ==
    /\ signAge' = Older(signAge)
    /\ answerAge' = IF stage = "free" THEN answerAge ELSE Older(answerAge)
    /\ tapAge' = IF stage = "free" THEN tapAge ELSE Older(tapAge)
    /\ UNCHANGED <<world, shown, taps, answer, stage, right, done>>

TapAButton ==
    /\ stage = "free"
    /\ shown # 0
    /\ taps < Taps
    /\ taps' = taps + 1
    /\ answer' = shown
    /\ answerAge' = signAge
    /\ tapAge' = 0
    /\ stage' = "sent"
    /\ stopped' = FALSE
    /\ UNCHANGED <<world, phone, blocked, done>>

ChangeTheBlock ==
    /\ blocked' = ~blocked
    /\ stopped' = (stopped \/ (stage \in {"found", "logged"} /\ ~blocked))
    /\ UNCHANGED <<world, phone, taps, sent, stage, done>>

End ==
    /\ stage' = "free"
    /\ answer' = 0
    /\ answerAge' = 0
    /\ tapAge' = 0

FindTheDialog ==
    /\ stage = "sent"
    /\ IF dialog = answer /\ answerAge <= Life
       THEN stage' = "found" /\ UNCHANGED sent
       ELSE End
    /\ UNCHANGED <<world, phone, taps, right, done>>

WriteTheLine ==
    /\ stage = "found"
    /\ stage' = "logged"
    /\ lines' = lines + 1
    /\ UNCHANGED <<world, phone, taps, sent, right, presses, wrongPress, latePress>>

LookAgainAndPress ==
    /\ stage = "logged"
    /\ IF dialog = answer /\ ~blocked /\ ~stopped /\ answerAge <= Life
       THEN /\ presses' = presses + 1
            /\ wrongPress' = (wrongPress \/ dialog # answer \/ blocked \/ stopped)
            /\ latePress' = (latePress \/ tapAge > Life)
       ELSE UNCHANGED <<presses, wrongPress, latePress>>
    /\ End
    /\ UNCHANGED <<world, phone, taps, right, lines>>

Next ==
    \/ DialogOpens
    \/ DialogCloses
    \/ SignTheQuestion
    \/ PassTime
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

NoPressOfAnOldTap == ~latePress

OneTapGivesOnePress == presses <= taps

EachPressHasALineBefore == presses <= lines

EachAnswerEnds == (stage = "sent") ~> (stage = "free")

=============================================================================
