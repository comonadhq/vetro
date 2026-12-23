---- MODULE VideoSinkRecovery ----

VARIABLES
    picture,
    unreportedFailure,
    streaming,
    clientWaits,
    answerComes,
    covered,
    hostKeepsPicture,
    firstFrameComes

host == <<hostKeepsPicture, firstFrameComes>>

vars == <<picture, unreportedFailure, streaming, clientWaits, answerComes, covered, host>>

TypeOK ==
    /\ picture \in {"none", "good", "broken"}
    /\ unreportedFailure \in BOOLEAN
    /\ streaming \in BOOLEAN
    /\ clientWaits \in BOOLEAN
    /\ answerComes \in BOOLEAN
    /\ covered \in BOOLEAN
    /\ hostKeepsPicture \in BOOLEAN
    /\ firstFrameComes \in BOOLEAN

Init ==
    /\ picture = "none"
    /\ unreportedFailure = FALSE
    /\ streaming = FALSE
    /\ clientWaits = TRUE
    /\ answerComes = FALSE
    /\ covered = FALSE
    /\ hostKeepsPicture = FALSE
    /\ firstFrameComes = TRUE

RequestOnce ==
    /\ clientWaits' = TRUE
    /\ answerComes' = (answerComes \/ (~clientWaits /\ hostKeepsPicture))

RendererFails ==
    /\ ~unreportedFailure
    /\ unreportedFailure' = TRUE
    /\ picture' = IF covered THEN "none" ELSE "broken"
    /\ UNCHANGED <<streaming, clientWaits, answerComes, covered, host>>

LoseFrame ==
    /\ ~covered
    /\ streaming
    /\ streaming' = FALSE
    /\ RequestOnce
    /\ UNCHANGED <<picture, unreportedFailure, covered, host>>

ReceiveKeyframe ==
    /\ ~covered
    /\ answerComes
    /\ picture' = "good"
    /\ streaming' = TRUE
    /\ unreportedFailure' = FALSE
    /\ clientWaits' = FALSE
    /\ answerComes' = FALSE
    /\ UNCHANGED <<covered, host>>

ReportFailure ==
    /\ unreportedFailure
    /\ unreportedFailure' = FALSE
    /\ streaming' = FALSE
    /\ RequestOnce
    /\ UNCHANGED <<picture, covered, host>>

CoverForPrivacy ==
    /\ ~covered
    /\ covered' = TRUE
    /\ picture' = "none"
    /\ unreportedFailure' = FALSE
    /\ streaming' = FALSE
    /\ UNCHANGED <<clientWaits, answerComes, host>>

DropAnswerWhileCovered ==
    /\ covered
    /\ answerComes
    /\ answerComes' = FALSE
    /\ UNCHANGED <<picture, unreportedFailure, streaming, clientWaits, covered, host>>

Uncover ==
    /\ covered
    /\ covered' = FALSE
    /\ clientWaits' = TRUE
    /\ answerComes' = hostKeepsPicture
    /\ UNCHANGED <<picture, unreportedFailure, streaming, host>>

StartCapture ==
    /\ ~firstFrameComes
    /\ firstFrameComes' = TRUE
    /\ hostKeepsPicture' = FALSE
    /\ streaming' = FALSE
    /\ clientWaits' = TRUE
    /\ answerComes' = FALSE
    /\ UNCHANGED <<picture, unreportedFailure, covered>>

CaptureFirstFrame ==
    /\ firstFrameComes
    /\ firstFrameComes' = FALSE
    /\ hostKeepsPicture' = TRUE
    /\ answerComes' = TRUE
    /\ UNCHANGED <<picture, unreportedFailure, streaming, clientWaits, covered>>

Next ==
    \/ RendererFails
    \/ LoseFrame
    \/ ReceiveKeyframe
    \/ ReportFailure
    \/ CoverForPrivacy
    \/ DropAnswerWhileCovered
    \/ Uncover
    \/ StartCapture
    \/ CaptureFirstFrame

Spec == Init /\ [][Next]_vars

BrokenPictureHasASignal ==
    picture = "broken" => (unreportedFailure \/ answerComes \/ firstFrameComes)

ACoveredScreenShowsNoPicture ==
    covered => picture = "none"

AVisibleScreenStreamsOrGetsAnAnswer ==
    ~covered => (streaming \/ answerComes \/ firstFrameComes)

ANewCaptureHasNoOldPicture ==
    firstFrameComes => ~hostKeepsPicture

====
