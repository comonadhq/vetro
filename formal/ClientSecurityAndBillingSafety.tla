---- MODULE ClientSecurityAndBillingSafety ----
EXTENDS Naturals

Modes == {"storeKitManaged", "selfBuilt"}
ScenePhases == {"active", "inactive", "background"}

VARIABLES
    entitlementMode,
    hasPlan,
    pairedHostCount,
    storeKitCalls,
    faceIDEnabled,
    scenePhase,
    privacyBlanked,
    sessionLocked,
    displayedFrameVisible,
    flushPending,
    windowCoverActive,
    snapshotLeakedFrame,
    videoRenderedWhileBlocked,
    sessionOpen,
    inputForwardedWhileBlocked,
    commandSentWithoutPlan

vars == <<
    entitlementMode,
    hasPlan,
    pairedHostCount,
    storeKitCalls,
    faceIDEnabled,
    scenePhase,
    privacyBlanked,
    sessionLocked,
    displayedFrameVisible,
    flushPending,
    windowCoverActive,
    snapshotLeakedFrame,
    videoRenderedWhileBlocked,
    sessionOpen,
    inputForwardedWhileBlocked,
    commandSentWithoutPlan
>>

PlanIsOpen ==
    entitlementMode = "selfBuilt" \/ hasPlan

Init ==
    /\ entitlementMode \in Modes
    /\ hasPlan = FALSE
    /\ pairedHostCount = 0
    /\ storeKitCalls = 0
    /\ faceIDEnabled = FALSE
    /\ scenePhase = "active"
    /\ privacyBlanked = FALSE
    /\ sessionLocked = FALSE
    /\ displayedFrameVisible = FALSE
    /\ flushPending = FALSE
    /\ windowCoverActive = FALSE
    /\ snapshotLeakedFrame = FALSE
    /\ videoRenderedWhileBlocked = FALSE
    /\ sessionOpen = FALSE
    /\ inputForwardedWhileBlocked = FALSE
    /\ commandSentWithoutPlan = FALSE

AskAppStore(answer) ==
    /\ entitlementMode = "storeKitManaged"
    /\ storeKitCalls < 2
    /\ storeKitCalls' = storeKitCalls + 1
    /\ hasPlan' = answer
    /\ sessionOpen' = (sessionOpen /\ answer)
    /\ UNCHANGED <<
        entitlementMode,
        pairedHostCount,
        faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        inputForwardedWhileBlocked,
        commandSentWithoutPlan
       >>

EndPlan ==
    /\ hasPlan
    /\ hasPlan' = FALSE
    /\ sessionOpen' = FALSE
    /\ UNCHANGED <<
        entitlementMode,
        pairedHostCount,
        storeKitCalls,
        faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        inputForwardedWhileBlocked,
        commandSentWithoutPlan
       >>

PairHost ==
    /\ pairedHostCount < 2
    /\ pairedHostCount' = pairedHostCount + 1
    /\ UNCHANGED <<
        entitlementMode,
        hasPlan,
        storeKitCalls,
        faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        sessionOpen,
        inputForwardedWhileBlocked,
        commandSentWithoutPlan
       >>

RemoveHost ==
    /\ pairedHostCount > 0
    /\ pairedHostCount' = pairedHostCount - 1
    /\ sessionOpen' = FALSE
    /\ UNCHANGED <<
        entitlementMode,
        hasPlan,
        storeKitCalls,
        faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        inputForwardedWhileBlocked,
        commandSentWithoutPlan
       >>

OpenSession ==
    /\ pairedHostCount > 0
    /\ PlanIsOpen
    /\ sessionOpen' = TRUE
    /\ UNCHANGED <<
        entitlementMode,
        hasPlan,
        pairedHostCount,
        storeKitCalls,
        faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        inputForwardedWhileBlocked,
        commandSentWithoutPlan
       >>

SendPowerCommand ==
    /\ pairedHostCount > 0
    /\ PlanIsOpen
    /\ commandSentWithoutPlan' = (commandSentWithoutPlan \/ ~PlanIsOpen)
    /\ UNCHANGED <<
        entitlementMode,
        hasPlan,
        pairedHostCount,
        storeKitCalls,
        faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        sessionOpen,
        inputForwardedWhileBlocked
       >>

EnableFaceID ==
    /\ scenePhase = "active"
    /\ ~faceIDEnabled
    /\ ~sessionLocked
    /\ faceIDEnabled' = TRUE
    /\ UNCHANGED <<
        entitlementMode,
        hasPlan,
        pairedHostCount,
        storeKitCalls,
            scenePhase,
        privacyBlanked,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        sessionOpen,
        inputForwardedWhileBlocked,
        commandSentWithoutPlan
       >>

DisableFaceID ==
    /\ scenePhase = "active"
    /\ faceIDEnabled
    /\ ~sessionLocked
    /\ faceIDEnabled' = FALSE
    /\ privacyBlanked' = FALSE
    /\ windowCoverActive' = FALSE
    /\ UNCHANGED <<
        entitlementMode,
        hasPlan,
        pairedHostCount,
        storeKitCalls,
            scenePhase,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        sessionOpen,
        inputForwardedWhileBlocked,
        commandSentWithoutPlan
       >>

EnterScenePhase(nextPhase) ==
    /\ nextPhase \in {"inactive", "background"}
    /\ scenePhase' = nextPhase
    /\ privacyBlanked' = IF faceIDEnabled THEN TRUE ELSE privacyBlanked
    /\ sessionLocked' = IF faceIDEnabled THEN TRUE ELSE sessionLocked
    /\ windowCoverActive' = IF faceIDEnabled THEN TRUE ELSE windowCoverActive
    /\ flushPending' = IF faceIDEnabled THEN TRUE ELSE flushPending
    /\ UNCHANGED <<
        entitlementMode,
        hasPlan,
        pairedHostCount,
        storeKitCalls,
            faceIDEnabled,
        displayedFrameVisible,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        sessionOpen,
        inputForwardedWhileBlocked,
        commandSentWithoutPlan
       >>

CompleteVideoFlush ==
    /\ flushPending
    /\ displayedFrameVisible' = FALSE
    /\ flushPending' = FALSE
    /\ UNCHANGED <<
        entitlementMode,
        hasPlan,
        pairedHostCount,
        storeKitCalls,
            faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        sessionOpen,
        inputForwardedWhileBlocked,
        commandSentWithoutPlan
       >>

CaptureAppSwitcherSnapshot ==
    /\ scenePhase # "active"
    /\ snapshotLeakedFrame' =
         (snapshotLeakedFrame \/ (faceIDEnabled /\ displayedFrameVisible /\ ~windowCoverActive))
    /\ UNCHANGED <<
        entitlementMode,
        hasPlan,
        pairedHostCount,
        storeKitCalls,
            faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        videoRenderedWhileBlocked,
        sessionOpen,
        inputForwardedWhileBlocked,
        commandSentWithoutPlan
       >>

ReturnActive ==
    /\ scenePhase # "active"
    /\ scenePhase' = "active"
    /\ privacyBlanked' = IF faceIDEnabled /\ sessionLocked THEN TRUE ELSE FALSE
    /\ windowCoverActive' = IF faceIDEnabled /\ sessionLocked THEN windowCoverActive ELSE FALSE
    /\ UNCHANGED <<
        entitlementMode,
        hasPlan,
        pairedHostCount,
        storeKitCalls,
            faceIDEnabled,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        sessionOpen,
        inputForwardedWhileBlocked,
        commandSentWithoutPlan
       >>

CancelFaceIDUnlock ==
    /\ scenePhase = "active"
    /\ sessionLocked
    /\ sessionLocked' = TRUE
    /\ privacyBlanked' = TRUE
    /\ UNCHANGED <<
        entitlementMode,
        hasPlan,
        pairedHostCount,
        storeKitCalls,
            faceIDEnabled,
        scenePhase,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        sessionOpen,
        inputForwardedWhileBlocked,
        commandSentWithoutPlan
       >>

SucceedFaceIDUnlock ==
    /\ scenePhase = "active"
    /\ sessionLocked
    /\ sessionLocked' = FALSE
    /\ privacyBlanked' = FALSE
    /\ windowCoverActive' = FALSE
    /\ UNCHANGED <<
        entitlementMode,
        hasPlan,
        pairedHostCount,
        storeKitCalls,
            faceIDEnabled,
        scenePhase,
        displayedFrameVisible,
        flushPending,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        sessionOpen,
        inputForwardedWhileBlocked,
        commandSentWithoutPlan
       >>

ReceiveVideoFrame ==
    /\ LET allowRender == (~privacyBlanked /\ ~sessionLocked)
       IN /\ videoRenderedWhileBlocked' =
               (videoRenderedWhileBlocked \/ (allowRender /\ (privacyBlanked \/ sessionLocked)))
          /\ displayedFrameVisible' = IF allowRender THEN TRUE ELSE displayedFrameVisible
          /\ flushPending' = IF allowRender THEN FALSE ELSE flushPending
    /\ UNCHANGED <<
        entitlementMode,
        hasPlan,
        pairedHostCount,
        storeKitCalls,
            faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        windowCoverActive,
        snapshotLeakedFrame,
        sessionOpen,
        inputForwardedWhileBlocked,
        commandSentWithoutPlan
       >>

SendClientInput ==
    /\ LET allowInput == (sessionOpen /\ ~sessionLocked /\ ~privacyBlanked)
       IN inputForwardedWhileBlocked' =
            (inputForwardedWhileBlocked \/ (allowInput /\ (~PlanIsOpen \/ sessionLocked \/ privacyBlanked)))
    /\ UNCHANGED <<
        entitlementMode,
        hasPlan,
        pairedHostCount,
        storeKitCalls,
            faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        sessionOpen,
        commandSentWithoutPlan
       >>

Next ==
    \/ \E answer \in BOOLEAN : AskAppStore(answer)
    \/ EndPlan
    \/ PairHost
    \/ RemoveHost
    \/ OpenSession
    \/ SendPowerCommand
    \/ EnableFaceID
    \/ DisableFaceID
    \/ EnterScenePhase("inactive")
    \/ EnterScenePhase("background")
    \/ CompleteVideoFlush
    \/ CaptureAppSwitcherSnapshot
    \/ ReturnActive
    \/ CancelFaceIDUnlock
    \/ SucceedFaceIDUnlock
    \/ ReceiveVideoFrame
    \/ SendClientInput

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ entitlementMode \in Modes
    /\ hasPlan \in BOOLEAN
    /\ pairedHostCount \in 0..2
    /\ storeKitCalls \in 0..2
    /\ faceIDEnabled \in BOOLEAN
    /\ scenePhase \in ScenePhases
    /\ privacyBlanked \in BOOLEAN
    /\ sessionLocked \in BOOLEAN
    /\ displayedFrameVisible \in BOOLEAN
    /\ flushPending \in BOOLEAN
    /\ windowCoverActive \in BOOLEAN
    /\ snapshotLeakedFrame \in BOOLEAN
    /\ videoRenderedWhileBlocked \in BOOLEAN
    /\ sessionOpen \in BOOLEAN
    /\ inputForwardedWhileBlocked \in BOOLEAN
    /\ commandSentWithoutPlan \in BOOLEAN

SessionNeedsPlan ==
    sessionOpen => PlanIsOpen

CommandNeedsPlan ==
    ~commandSentWithoutPlan

PairingAndRemovalNeedNoPlan ==
    /\ pairedHostCount < 2 => ENABLED PairHost
    /\ pairedHostCount > 0 => ENABLED RemoveHost

SelfBuiltNeverCallsStoreKit ==
    (entitlementMode = "selfBuilt") => (storeKitCalls = 0 /\ PlanIsOpen)

FaceIDBlanksBeforeSnapshot ==
    ~snapshotLeakedFrame

NoVideoRenderedWhileLockedOrBlanked ==
    ~videoRenderedWhileBlocked

NoInputWhileLockedOrWithoutPlan ==
    ~inputForwardedWhileBlocked

====
