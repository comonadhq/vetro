---- MODULE OSSurfaceLaunchSafety ----
EXTENDS Naturals

CONSTANTS Hosts, MaxGen, MaxSeq, MaxCancelEpoch

VARIABLES
    hydrated,
    sceneState,
    lockEnabled,
    isLocked,
    isPrivacyBlanked,
    isAuthenticating,
    consumedPromptDeact,
    lockGeneration,
    pendingAuthAction,
    pendingAuthGen,
    pendingTarget,
    pendingSeq,
    inFlightTarget,
    inFlightSeq,
    inFlightCancelEpoch,
    dialPhase,
    activeConnectToken,
    staleToken,
    cancelEpoch,
    bgEpoch,
    pendingBgEpoch,
    connectedHost,
    renderedFrames,
    isPairing,
    activatedWhileBlockedOrInactive,
    cancelledNewerToken

vars == <<
    hydrated, sceneState, lockEnabled, isLocked, isPrivacyBlanked,
    isAuthenticating, consumedPromptDeact, lockGeneration,
    pendingAuthAction, pendingAuthGen, pendingTarget, pendingSeq,
    inFlightTarget, inFlightSeq, inFlightCancelEpoch, dialPhase,
    activeConnectToken, staleToken, cancelEpoch, bgEpoch, pendingBgEpoch,
    connectedHost, renderedFrames, isPairing,
    activatedWhileBlockedOrInactive, cancelledNewerToken
>>

Targets == {"none"} \union Hosts
SceneStates == {"active", "inactive", "background"}
AuthActions == {"none", "unlock"}
DialPhases == {"idle", "claimed", "dialing", "awaitingWelcome"}

ShouldBlockVideoFrames == isLocked \/ isPrivacyBlanked
CanExecuteNow == hydrated /\ ~ShouldBlockVideoFrames /\ sceneState = "active"

TypeOK ==
    /\ hydrated \in BOOLEAN
    /\ sceneState \in SceneStates
    /\ lockEnabled \in BOOLEAN
    /\ isLocked \in BOOLEAN
    /\ isPrivacyBlanked \in BOOLEAN
    /\ isAuthenticating \in BOOLEAN
    /\ consumedPromptDeact \in BOOLEAN
    /\ lockGeneration \in 0..MaxGen
    /\ pendingAuthAction \in AuthActions
    /\ pendingAuthGen \in 0..MaxGen
    /\ pendingTarget \in Targets
    /\ pendingSeq \in 0..MaxSeq
    /\ inFlightTarget \in Targets
    /\ inFlightSeq \in 0..MaxSeq
    /\ inFlightCancelEpoch \in 0..MaxCancelEpoch
    /\ dialPhase \in DialPhases
    /\ activeConnectToken \in 0..MaxSeq
    /\ staleToken \in 0..MaxSeq
    /\ cancelEpoch \in 0..MaxCancelEpoch
    /\ bgEpoch \in 0..MaxCancelEpoch
    /\ pendingBgEpoch \in 0..MaxCancelEpoch
    /\ connectedHost \in Targets
    /\ renderedFrames \in 0..1
    /\ isPairing \in BOOLEAN
    /\ activatedWhileBlockedOrInactive \in BOOLEAN
    /\ cancelledNewerToken \in BOOLEAN

Init ==
    /\ hydrated = FALSE
    /\ sceneState = "inactive"
    /\ lockEnabled \in BOOLEAN
    /\ isLocked = lockEnabled
    /\ isPrivacyBlanked = lockEnabled
    /\ isAuthenticating = FALSE
    /\ consumedPromptDeact = FALSE
    /\ lockGeneration = 0
    /\ pendingAuthAction = "none"
    /\ pendingAuthGen = 0
    /\ pendingTarget = "none"
    /\ pendingSeq = 0
    /\ inFlightTarget = "none"
    /\ inFlightSeq = 0
    /\ inFlightCancelEpoch = 0
    /\ dialPhase = "idle"
    /\ activeConnectToken = 0
    /\ staleToken = 0
    /\ cancelEpoch = 0
    /\ bgEpoch = 0
    /\ pendingBgEpoch = 0
    /\ connectedHost = "none"
    /\ renderedFrames = 0
    /\ isPairing = FALSE
    /\ activatedWhileBlockedOrInactive = FALSE
    /\ cancelledNewerToken = FALSE

FinishHydration ==
    /\ ~hydrated
    /\ hydrated' = TRUE
    /\ UNCHANGED <<
        sceneState, lockEnabled, isLocked, isPrivacyBlanked,
        isAuthenticating, consumedPromptDeact, lockGeneration,
        pendingAuthAction, pendingAuthGen, pendingTarget, pendingSeq,
        inFlightTarget, inFlightSeq, inFlightCancelEpoch, dialPhase,
        activeConnectToken, staleToken, cancelEpoch, bgEpoch, pendingBgEpoch,
        connectedHost, renderedFrames, isPairing,
        activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

QueueLaunch(h) ==
    /\ ~isPairing
    /\ pendingTarget /= h
    /\ ~(inFlightTarget = h /\ pendingTarget = "none")
    /\ pendingSeq < MaxSeq
    /\ pendingTarget' = h
    /\ pendingSeq' = pendingSeq + 1
    /\ pendingBgEpoch' = bgEpoch
    /\ UNCHANGED <<
        hydrated, sceneState, lockEnabled, isLocked, isPrivacyBlanked,
        isAuthenticating, consumedPromptDeact, lockGeneration,
        pendingAuthAction, pendingAuthGen, inFlightTarget, inFlightSeq,
        inFlightCancelEpoch, dialPhase, activeConnectToken, staleToken,
        cancelEpoch, bgEpoch, connectedHost, renderedFrames, isPairing,
        activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

ClaimLaunch ==
    /\ hydrated
    /\ ~ShouldBlockVideoFrames
    /\ sceneState = "active"
    /\ ~isPairing
    /\ dialPhase = "idle"
    /\ pendingTarget /= "none"
    /\ inFlightTarget = "none"
    /\ IF connectedHost = pendingTarget THEN
        /\ pendingTarget' = "none"
        /\ UNCHANGED <<inFlightTarget, inFlightSeq, inFlightCancelEpoch, dialPhase>>
       ELSE
        /\ inFlightTarget' = pendingTarget
        /\ inFlightSeq' = pendingSeq
        /\ inFlightCancelEpoch' = cancelEpoch
        /\ pendingTarget' = "none"
        /\ dialPhase' = "claimed"
    /\ UNCHANGED <<
        hydrated, sceneState, lockEnabled, isLocked, isPrivacyBlanked,
        isAuthenticating, consumedPromptDeact, lockGeneration,
        pendingAuthAction, pendingAuthGen, pendingSeq, activeConnectToken,
        staleToken, cancelEpoch, bgEpoch, pendingBgEpoch, connectedHost,
        renderedFrames, isPairing, activatedWhileBlockedOrInactive,
        cancelledNewerToken
        >>

BeginDial ==
    /\ hydrated
    /\ ~ShouldBlockVideoFrames
    /\ sceneState = "active"
    /\ ~isPairing
    /\ dialPhase = "claimed"
    /\ inFlightTarget /= "none"
    /\ inFlightCancelEpoch = cancelEpoch
    /\ pendingTarget = "none"
    /\ activeConnectToken = 0
    /\ dialPhase' = "dialing"
    /\ activeConnectToken' = inFlightSeq
    /\ UNCHANGED <<
        hydrated, sceneState, lockEnabled, isLocked, isPrivacyBlanked,
        isAuthenticating, consumedPromptDeact, lockGeneration,
        pendingAuthAction, pendingAuthGen, pendingTarget, pendingSeq,
        inFlightTarget, inFlightSeq, inFlightCancelEpoch, staleToken,
        cancelEpoch, bgEpoch, pendingBgEpoch, connectedHost, renderedFrames,
        isPairing, activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

SupersedeInFlightDial ==
    /\ CanExecuteNow
    /\ dialPhase \in {"claimed", "dialing", "awaitingWelcome"}
    /\ pendingTarget /= "none"
    /\ staleToken = 0
    /\ staleToken' = activeConnectToken
    /\ activeConnectToken' = 0
    /\ inFlightTarget' = "none"
    /\ inFlightSeq' = 0
    /\ dialPhase' = "idle"
    /\ UNCHANGED <<
        hydrated, sceneState, lockEnabled, isLocked, isPrivacyBlanked,
        isAuthenticating, consumedPromptDeact, lockGeneration,
        pendingAuthAction, pendingAuthGen, pendingTarget, pendingSeq,
        inFlightCancelEpoch, cancelEpoch, bgEpoch, pendingBgEpoch,
        connectedHost, renderedFrames, isPairing,
        activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

StaleDialFinish ==
    /\ staleToken /= 0
    /\ staleToken' = 0
    /\ activeConnectToken' = activeConnectToken
    /\ cancelledNewerToken' = (cancelledNewerToken \/ (activeConnectToken /= 0 /\ activeConnectToken' = 0))
    /\ UNCHANGED <<
        hydrated, sceneState, lockEnabled, isLocked, isPrivacyBlanked,
        isAuthenticating, consumedPromptDeact, lockGeneration,
        pendingAuthAction, pendingAuthGen, pendingTarget, pendingSeq,
        inFlightTarget, inFlightSeq, inFlightCancelEpoch, dialPhase,
        cancelEpoch, bgEpoch, pendingBgEpoch,
        connectedHost, renderedFrames, isPairing,
        activatedWhileBlockedOrInactive
        >>

SendHello ==
    /\ dialPhase = "dialing"
    /\ activeConnectToken = inFlightSeq
    /\ inFlightTarget /= "none"
    /\ inFlightCancelEpoch = cancelEpoch
    /\ pendingTarget = "none"
    /\ sceneState = "active"
    /\ ~ShouldBlockVideoFrames
    /\ ~isPairing
    /\ dialPhase' = "awaitingWelcome"
    /\ UNCHANGED <<
        hydrated, sceneState, lockEnabled, isLocked, isPrivacyBlanked,
        isAuthenticating, consumedPromptDeact, lockGeneration,
        pendingAuthAction, pendingAuthGen, pendingTarget, pendingSeq,
        inFlightTarget, inFlightSeq, inFlightCancelEpoch,
        activeConnectToken, staleToken, cancelEpoch, bgEpoch,
        pendingBgEpoch, connectedHost, renderedFrames, isPairing,
        activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

ReceiveWelcome ==
    /\ dialPhase = "awaitingWelcome"
    /\ activeConnectToken = inFlightSeq
    /\ inFlightTarget /= "none"
    /\ inFlightCancelEpoch = cancelEpoch
    /\ pendingTarget = "none"
    /\ sceneState = "active"
    /\ ~ShouldBlockVideoFrames
    /\ ~isPairing
    /\ activatedWhileBlockedOrInactive' = (
        activatedWhileBlockedOrInactive \/ ShouldBlockVideoFrames \/ sceneState /= "active"
        )
    /\ activeConnectToken' = 0
    /\ connectedHost' = inFlightTarget
    /\ inFlightTarget' = "none"
    /\ inFlightSeq' = 0
    /\ dialPhase' = "idle"
    /\ UNCHANGED <<
        hydrated, sceneState, lockEnabled, isLocked, isPrivacyBlanked,
        isAuthenticating, consumedPromptDeact, lockGeneration,
        pendingAuthAction, pendingAuthGen, pendingTarget, pendingSeq,
        inFlightCancelEpoch, staleToken, cancelEpoch, bgEpoch,
        pendingBgEpoch, renderedFrames, isPairing, cancelledNewerToken
        >>

RollbackInactiveOrCancelledDial ==
    /\ dialPhase \in {"claimed", "dialing", "awaitingWelcome"}
    /\ (~CanExecuteNow \/ inFlightCancelEpoch /= cancelEpoch \/ isPairing)
    /\ activeConnectToken' = 0
    /\ inFlightTarget' = "none"
    /\ inFlightSeq' = 0
    /\ dialPhase' = "idle"
    /\ UNCHANGED <<
        hydrated, sceneState, lockEnabled, isLocked, isPrivacyBlanked,
        isAuthenticating, consumedPromptDeact, lockGeneration,
        pendingAuthAction, pendingAuthGen, pendingTarget, pendingSeq,
        inFlightCancelEpoch, staleToken, cancelEpoch, bgEpoch,
        pendingBgEpoch, connectedHost, renderedFrames, isPairing,
        activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

RenderFrame ==
    /\ connectedHost /= "none"
    /\ ~ShouldBlockVideoFrames
    /\ sceneState = "active"
    /\ renderedFrames = 0
    /\ renderedFrames' = 1
    /\ UNCHANGED <<
        hydrated, sceneState, lockEnabled, isLocked, isPrivacyBlanked,
        isAuthenticating, consumedPromptDeact, lockGeneration,
        pendingAuthAction, pendingAuthGen, pendingTarget, pendingSeq,
        inFlightTarget, inFlightSeq, inFlightCancelEpoch, dialPhase,
        activeConnectToken, staleToken, cancelEpoch, bgEpoch,
        pendingBgEpoch, connectedHost, isPairing,
        activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

StartFaceIDAuth ==
    /\ lockEnabled
    /\ isLocked
    /\ sceneState = "active"
    /\ ~isAuthenticating
    /\ isAuthenticating' = TRUE
    /\ consumedPromptDeact' = FALSE
    /\ UNCHANGED <<
        hydrated, sceneState, lockEnabled, isLocked, isPrivacyBlanked,
        lockGeneration, pendingAuthAction, pendingAuthGen, pendingTarget,
        pendingSeq, inFlightTarget, inFlightSeq, inFlightCancelEpoch,
        dialPhase, activeConnectToken, staleToken, cancelEpoch, bgEpoch,
        pendingBgEpoch, connectedHost, renderedFrames, isPairing,
        activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

PromptDeactivate ==
    /\ lockEnabled
    /\ sceneState = "active"
    /\ isAuthenticating
    /\ ~consumedPromptDeact
    /\ sceneState' = "inactive"
    /\ consumedPromptDeact' = TRUE
    /\ renderedFrames' = 0
    /\ UNCHANGED <<
        hydrated, lockEnabled, isLocked, isPrivacyBlanked, isAuthenticating,
        lockGeneration, pendingAuthAction, pendingAuthGen, pendingTarget,
        pendingSeq, inFlightTarget, inFlightSeq, inFlightCancelEpoch,
        dialPhase, activeConnectToken, staleToken, cancelEpoch, bgEpoch,
        pendingBgEpoch, connectedHost, isPairing,
        activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

FinishFaceIDAuthSuccess ==
    /\ isAuthenticating
    /\ sceneState /= "background"
    /\ isAuthenticating' = FALSE
    /\ consumedPromptDeact' = FALSE
    /\ IF sceneState = "active" THEN
        /\ isLocked' = FALSE
        /\ isPrivacyBlanked' = FALSE
        /\ pendingAuthAction' = "none"
        /\ pendingAuthGen' = pendingAuthGen
       ELSE
        /\ isLocked' = TRUE
        /\ isPrivacyBlanked' = TRUE
        /\ pendingAuthAction' = "unlock"
        /\ pendingAuthGen' = lockGeneration
    /\ UNCHANGED <<
        hydrated, sceneState, lockEnabled, lockGeneration, pendingTarget,
        pendingSeq, inFlightTarget, inFlightSeq, inFlightCancelEpoch,
        dialPhase, activeConnectToken, staleToken, cancelEpoch, bgEpoch,
        pendingBgEpoch, connectedHost, renderedFrames, isPairing,
        activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

FinishFaceIDAuthCancel ==
    /\ isAuthenticating
    /\ cancelEpoch < MaxCancelEpoch
    /\ isAuthenticating' = FALSE
    /\ consumedPromptDeact' = FALSE
    /\ pendingTarget' = "none"
    /\ inFlightTarget' = "none"
    /\ inFlightSeq' = 0
    /\ dialPhase' = "idle"
    /\ activeConnectToken' = 0
    /\ cancelEpoch' = cancelEpoch + 1
    /\ UNCHANGED <<
        hydrated, sceneState, lockEnabled, isLocked, isPrivacyBlanked,
        lockGeneration, pendingAuthAction, pendingAuthGen, pendingSeq,
        inFlightCancelEpoch, staleToken, bgEpoch, pendingBgEpoch,
        connectedHost, renderedFrames, isPairing,
        activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

SceneEnterBackground ==
    /\ sceneState /= "background"
    /\ cancelEpoch < MaxCancelEpoch
    /\ (~lockEnabled \/ lockGeneration < MaxGen)
    /\ sceneState' = "background"
    /\ isAuthenticating' = FALSE
    /\ consumedPromptDeact' = FALSE
    /\ pendingAuthAction' = "none"
    /\ pendingTarget' = "none"
    /\ inFlightTarget' = "none"
    /\ inFlightSeq' = 0
    /\ dialPhase' = "idle"
    /\ activeConnectToken' = 0
    /\ cancelEpoch' = cancelEpoch + 1
    /\ bgEpoch' = bgEpoch + 1
    /\ renderedFrames' = 0
    /\ isLocked' = IF lockEnabled THEN TRUE ELSE isLocked
    /\ isPrivacyBlanked' = IF lockEnabled THEN TRUE ELSE isPrivacyBlanked
    /\ lockGeneration' = IF lockEnabled THEN lockGeneration + 1 ELSE lockGeneration
    /\ UNCHANGED <<
        hydrated, lockEnabled, pendingAuthGen, pendingSeq,
        inFlightCancelEpoch, staleToken, pendingBgEpoch, connectedHost,
        isPairing, activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

SceneDeactivateNonPrompt ==
    /\ sceneState = "active"
    /\ ~isAuthenticating
    /\ sceneState' = "inactive"
    /\ renderedFrames' = 0
    /\ UNCHANGED <<
        hydrated, lockEnabled, isLocked, isPrivacyBlanked, isAuthenticating,
        consumedPromptDeact, lockGeneration, pendingAuthAction, pendingAuthGen,
        pendingTarget, pendingSeq, inFlightTarget, inFlightSeq,
        inFlightCancelEpoch, dialPhase, activeConnectToken, staleToken,
        cancelEpoch, bgEpoch, pendingBgEpoch, connectedHost, isPairing,
        activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

SceneBecomeActive ==
    /\ sceneState /= "active"
    /\ sceneState' = "active"
    /\ IF ~lockEnabled THEN
        /\ isLocked' = FALSE
        /\ isPrivacyBlanked' = FALSE
        /\ pendingAuthAction' = "none"
       ELSE IF pendingAuthAction = "unlock" /\ pendingAuthGen = lockGeneration THEN
        /\ isLocked' = FALSE
        /\ isPrivacyBlanked' = FALSE
        /\ pendingAuthAction' = "none"
       ELSE
        /\ UNCHANGED <<isLocked, isPrivacyBlanked, pendingAuthAction>>
    /\ UNCHANGED <<
        hydrated, lockEnabled, isAuthenticating, consumedPromptDeact,
        lockGeneration, pendingAuthGen, pendingTarget, pendingSeq,
        inFlightTarget, inFlightSeq, inFlightCancelEpoch, dialPhase,
        activeConnectToken, staleToken, cancelEpoch, bgEpoch,
        pendingBgEpoch, connectedHost, renderedFrames, isPairing,
        activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

ReturnAfterALongInterruption ==
    /\ sceneState = "inactive"
    /\ lockEnabled
    /\ ~isLocked
    /\ ~isAuthenticating
    /\ lockGeneration < MaxGen
    /\ cancelEpoch < MaxCancelEpoch
    /\ sceneState' = "active"
    /\ isLocked' = TRUE
    /\ isPrivacyBlanked' = TRUE
    /\ lockGeneration' = lockGeneration + 1
    /\ cancelEpoch' = cancelEpoch + 1
    /\ pendingAuthAction' = "none"
    /\ inFlightTarget' = "none"
    /\ inFlightSeq' = 0
    /\ dialPhase' = "idle"
    /\ activeConnectToken' = 0
    /\ UNCHANGED <<
        hydrated, lockEnabled, isAuthenticating, consumedPromptDeact,
        pendingAuthGen, pendingTarget, pendingSeq, inFlightCancelEpoch,
        staleToken, bgEpoch, pendingBgEpoch, connectedHost, renderedFrames,
        isPairing, activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

BeginPairing ==
    /\ ~isPairing
    /\ dialPhase = "idle"
    /\ activeConnectToken = 0
    /\ connectedHost = "none"
    /\ CanExecuteNow
    /\ isPairing' = TRUE
    /\ UNCHANGED <<
        hydrated, sceneState, lockEnabled, isLocked, isPrivacyBlanked,
        isAuthenticating, consumedPromptDeact, lockGeneration,
        pendingAuthAction, pendingAuthGen, pendingTarget, pendingSeq,
        inFlightTarget, inFlightSeq, inFlightCancelEpoch, dialPhase,
        activeConnectToken, staleToken, cancelEpoch, bgEpoch,
        pendingBgEpoch, connectedHost, renderedFrames,
        activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

EndPairing ==
    /\ isPairing
    /\ isPairing' = FALSE
    /\ UNCHANGED <<
        hydrated, sceneState, lockEnabled, isLocked, isPrivacyBlanked,
        isAuthenticating, consumedPromptDeact, lockGeneration,
        pendingAuthAction, pendingAuthGen, pendingTarget, pendingSeq,
        inFlightTarget, inFlightSeq, inFlightCancelEpoch, dialPhase,
        activeConnectToken, staleToken, cancelEpoch, bgEpoch,
        pendingBgEpoch, connectedHost, renderedFrames,
        activatedWhileBlockedOrInactive, cancelledNewerToken
        >>

Next ==
    \/ FinishHydration
    \/ \E h \in Hosts : QueueLaunch(h)
    \/ ClaimLaunch
    \/ BeginDial
    \/ SupersedeInFlightDial
    \/ StaleDialFinish
    \/ SendHello
    \/ ReceiveWelcome
    \/ RollbackInactiveOrCancelledDial
    \/ RenderFrame
    \/ StartFaceIDAuth
    \/ PromptDeactivate
    \/ FinishFaceIDAuthSuccess
    \/ FinishFaceIDAuthCancel
    \/ SceneEnterBackground
    \/ SceneDeactivateNonPrompt
    \/ SceneBecomeActive
    \/ ReturnAfterALongInterruption
    \/ BeginPairing
    \/ EndPairing
    \/ UNCHANGED vars

Spec == Init /\ [][Next]_vars

NoFrameBeforeUnlockOnSurfaceLaunch ==
    /\ ((ShouldBlockVideoFrames \/ sceneState /= "active") => renderedFrames = 0)
    /\ ~activatedWhileBlockedOrInactive
    /\ ((dialPhase /= "idle" \/ activeConnectToken /= 0) =>
        (hydrated /\ ~ShouldBlockVideoFrames /\ sceneState /= "background" /\ ~isPairing))

NoStaleCancellationOfNewerDial ==
    /\ ~cancelledNewerToken
    /\ (staleToken /= 0 => staleToken /= activeConnectToken)

BackgroundSceneBlocksWhenLockEnabled ==
    (lockEnabled /\ sceneState = "background") => ShouldBlockVideoFrames

BackgroundClearsPendingAndCancelsDial ==
    /\ (sceneState = "background" => (inFlightTarget = "none" /\ activeConnectToken = 0))
    /\ (pendingTarget /= "none" => pendingBgEpoch = bgEpoch)

MonotonicLatestWinsOrder ==
    /\ ((inFlightTarget /= "none" /\ pendingTarget /= "none") => pendingSeq > inFlightSeq)
    /\ ((inFlightTarget /= "none" /\ pendingTarget = inFlightTarget) => pendingSeq > inFlightSeq + 1)

====
