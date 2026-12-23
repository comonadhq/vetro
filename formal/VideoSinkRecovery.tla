---- MODULE VideoSinkRecovery ----

VARIABLES
    picture,
    unreportedFailure,
    streaming,
    clientWaits,
    answerComes,
    covered

vars == <<picture, unreportedFailure, streaming, clientWaits, answerComes, covered>>

TypeOK ==
    /\ picture \in {"none", "good", "broken"}
    /\ unreportedFailure \in BOOLEAN
    /\ streaming \in BOOLEAN
    /\ clientWaits \in BOOLEAN
    /\ answerComes \in BOOLEAN
    /\ covered \in BOOLEAN

Init ==
    /\ picture = "none"
    /\ unreportedFailure = FALSE
    /\ streaming = FALSE
    /\ clientWaits = TRUE
    /\ answerComes = TRUE
    /\ covered = FALSE

RequestOnce ==
    /\ clientWaits' = TRUE
    /\ answerComes' = (answerComes \/ ~clientWaits)

RendererFails ==
    /\ ~unreportedFailure
    /\ unreportedFailure' = TRUE
    /\ picture' = IF covered THEN "none" ELSE "broken"
    /\ UNCHANGED <<streaming, clientWaits, answerComes, covered>>

LoseFrame ==
    /\ ~covered
    /\ streaming
    /\ streaming' = FALSE
    /\ RequestOnce
    /\ UNCHANGED <<picture, unreportedFailure, covered>>

ReceiveKeyframe ==
    /\ ~covered
    /\ picture' = "good"
    /\ streaming' = TRUE
    /\ unreportedFailure' = FALSE
    /\ clientWaits' = FALSE
    /\ answerComes' = FALSE
    /\ UNCHANGED covered

ReportFailure ==
    /\ unreportedFailure
    /\ unreportedFailure' = FALSE
    /\ streaming' = FALSE
    /\ RequestOnce
    /\ UNCHANGED <<picture, covered>>

CoverForPrivacy ==
    /\ ~covered
    /\ covered' = TRUE
    /\ picture' = "none"
    /\ unreportedFailure' = FALSE
    /\ streaming' = FALSE
    /\ UNCHANGED <<clientWaits, answerComes>>

DropAnswerWhileCovered ==
    /\ covered
    /\ answerComes
    /\ answerComes' = FALSE
    /\ UNCHANGED <<picture, unreportedFailure, streaming, clientWaits, covered>>

Uncover ==
    /\ covered
    /\ covered' = FALSE
    /\ clientWaits' = TRUE
    /\ answerComes' = TRUE
    /\ UNCHANGED <<picture, unreportedFailure, streaming>>

Next ==
    \/ RendererFails
    \/ LoseFrame
    \/ ReceiveKeyframe
    \/ ReportFailure
    \/ CoverForPrivacy
    \/ DropAnswerWhileCovered
    \/ Uncover

Spec == Init /\ [][Next]_vars

BrokenPictureHasASignal ==
    picture = "broken" => (unreportedFailure \/ answerComes)

ACoveredScreenShowsNoPicture ==
    covered => picture = "none"

AVisibleScreenStreamsOrGetsAnAnswer ==
    ~covered => (streaming \/ answerComes)

====
