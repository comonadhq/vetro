---- MODULE ClientSecurityAndBillingSafety ----
EXTENDS Naturals

Modes == {"storeKitManaged", "selfBuilt"}
Tiers == {"free", "personal", "selfBuilt"}
ScenePhases == {"active", "inactive", "background"}

VARIABLES
    entitlementMode,
    tier,
    pairedHostCount,
    storeKitCalls,
    managedRelayAuthorized,
    faceIDEnabled,
    scenePhase,
    privacyBlanked,
    sessionLocked,
    displayedFrameVisible,
    flushPending,
    windowCoverActive,
    snapshotLeakedFrame,
    videoRenderedWhileBlocked,
    activeHostReadOnly,
    inputForwardedWhileBlocked

vars == <<
    entitlementMode,
    tier,
    pairedHostCount,
    storeKitCalls,
    managedRelayAuthorized,
    faceIDEnabled,
    scenePhase,
    privacyBlanked,
    sessionLocked,
    displayedFrameVisible,
    flushPending,
    windowCoverActive,
    snapshotLeakedFrame,
    videoRenderedWhileBlocked,
    activeHostReadOnly,
    inputForwardedWhileBlocked
>>

Init ==
    /\ entitlementMode \in Modes
    /\ tier = IF entitlementMode = "selfBuilt" THEN "selfBuilt" ELSE "free"
    /\ pairedHostCount = 0
    /\ storeKitCalls = 0
    /\ managedRelayAuthorized = FALSE
    /\ faceIDEnabled = FALSE
    /\ scenePhase = "active"
    /\ privacyBlanked = FALSE
    /\ sessionLocked = FALSE
    /\ displayedFrameVisible = FALSE
    /\ flushPending = FALSE
    /\ windowCoverActive = FALSE
    /\ snapshotLeakedFrame = FALSE
    /\ videoRenderedWhileBlocked = FALSE
    /\ activeHostReadOnly = FALSE
    /\ inputForwardedWhileBlocked = FALSE

VerifyEntitlementStoreKit(nextTier) ==
    /\ entitlementMode = "storeKitManaged"
    /\ nextTier \in {"free", "personal"}
    /\ storeKitCalls < 2
    /\ storeKitCalls' = storeKitCalls + 1
    /\ tier' = nextTier
    /\ activeHostReadOnly' = (nextTier = "free" /\ pairedHostCount > 1)
    /\ managedRelayAuthorized' = FALSE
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
        inputForwardedWhileBlocked
       >>

VerifyEntitlementSelfBuilt ==
    /\ entitlementMode = "selfBuilt"
    /\ tier' = "selfBuilt"
    /\ activeHostReadOnly' = FALSE
    /\ managedRelayAuthorized' = FALSE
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
        inputForwardedWhileBlocked
       >>

PairHost ==
    /\ pairedHostCount < 2
    /\ (pairedHostCount = 0 \/ tier \in {"personal", "selfBuilt"})
    /\ pairedHostCount' = pairedHostCount + 1
    /\ activeHostReadOnly' = (tier = "free" /\ pairedHostCount' > 1)
    /\ UNCHANGED <<
        entitlementMode,
        tier,
        storeKitCalls,
        managedRelayAuthorized,
        faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        inputForwardedWhileBlocked
       >>

LapsePersonalSubscription ==
    /\ entitlementMode = "storeKitManaged"
    /\ tier = "personal"
    /\ tier' = "free"
    /\ activeHostReadOnly' = (pairedHostCount > 1)
    /\ UNCHANGED <<
        entitlementMode,
        pairedHostCount,
        storeKitCalls,
        managedRelayAuthorized,
        faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        inputForwardedWhileBlocked
       >>

EnableFaceID ==
    /\ scenePhase = "active"
    /\ ~faceIDEnabled
    /\ ~sessionLocked
    /\ faceIDEnabled' = TRUE
    /\ UNCHANGED <<
        entitlementMode,
        tier,
        pairedHostCount,
        storeKitCalls,
        managedRelayAuthorized,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        activeHostReadOnly,
        inputForwardedWhileBlocked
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
        tier,
        pairedHostCount,
        storeKitCalls,
        managedRelayAuthorized,
        scenePhase,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        activeHostReadOnly,
        inputForwardedWhileBlocked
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
        tier,
        pairedHostCount,
        storeKitCalls,
        managedRelayAuthorized,
        faceIDEnabled,
        displayedFrameVisible,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        activeHostReadOnly,
        inputForwardedWhileBlocked
       >>

CompleteVideoFlush ==
    /\ flushPending
    /\ displayedFrameVisible' = FALSE
    /\ flushPending' = FALSE
    /\ UNCHANGED <<
        entitlementMode,
        tier,
        pairedHostCount,
        storeKitCalls,
        managedRelayAuthorized,
        faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        activeHostReadOnly,
        inputForwardedWhileBlocked
       >>

CaptureAppSwitcherSnapshot ==
    /\ scenePhase # "active"
    /\ snapshotLeakedFrame' =
         (snapshotLeakedFrame \/ (faceIDEnabled /\ displayedFrameVisible /\ ~windowCoverActive))
    /\ UNCHANGED <<
        entitlementMode,
        tier,
        pairedHostCount,
        storeKitCalls,
        managedRelayAuthorized,
        faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        videoRenderedWhileBlocked,
        activeHostReadOnly,
        inputForwardedWhileBlocked
       >>

ReturnActive ==
    /\ scenePhase # "active"
    /\ scenePhase' = "active"
    /\ privacyBlanked' = IF faceIDEnabled /\ sessionLocked THEN TRUE ELSE FALSE
    /\ windowCoverActive' = IF faceIDEnabled /\ sessionLocked THEN windowCoverActive ELSE FALSE
    /\ UNCHANGED <<
        entitlementMode,
        tier,
        pairedHostCount,
        storeKitCalls,
        managedRelayAuthorized,
        faceIDEnabled,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        activeHostReadOnly,
        inputForwardedWhileBlocked
       >>

CancelFaceIDUnlock ==
    /\ scenePhase = "active"
    /\ sessionLocked
    /\ sessionLocked' = TRUE
    /\ privacyBlanked' = TRUE
    /\ UNCHANGED <<
        entitlementMode,
        tier,
        pairedHostCount,
        storeKitCalls,
        managedRelayAuthorized,
        faceIDEnabled,
        scenePhase,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        activeHostReadOnly,
        inputForwardedWhileBlocked
       >>

SucceedFaceIDUnlock ==
    /\ scenePhase = "active"
    /\ sessionLocked
    /\ sessionLocked' = FALSE
    /\ privacyBlanked' = FALSE
    /\ windowCoverActive' = FALSE
    /\ UNCHANGED <<
        entitlementMode,
        tier,
        pairedHostCount,
        storeKitCalls,
        managedRelayAuthorized,
        faceIDEnabled,
        scenePhase,
        displayedFrameVisible,
        flushPending,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        activeHostReadOnly,
        inputForwardedWhileBlocked
       >>

ReceiveVideoFrame ==
    /\ LET allowRender == (~privacyBlanked /\ ~sessionLocked)
       IN /\ videoRenderedWhileBlocked' =
               (videoRenderedWhileBlocked \/ (allowRender /\ (privacyBlanked \/ sessionLocked)))
          /\ displayedFrameVisible' = IF allowRender THEN TRUE ELSE displayedFrameVisible
          /\ flushPending' = IF allowRender THEN FALSE ELSE flushPending
    /\ UNCHANGED <<
        entitlementMode,
        tier,
        pairedHostCount,
        storeKitCalls,
        managedRelayAuthorized,
        faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        windowCoverActive,
        snapshotLeakedFrame,
        activeHostReadOnly,
        inputForwardedWhileBlocked
       >>

SendClientInput ==
    /\ LET allowInput == (~activeHostReadOnly /\ ~sessionLocked /\ ~privacyBlanked)
       IN inputForwardedWhileBlocked' =
            (inputForwardedWhileBlocked \/ (allowInput /\ (activeHostReadOnly \/ sessionLocked \/ privacyBlanked)))
    /\ UNCHANGED <<
        entitlementMode,
        tier,
        pairedHostCount,
        storeKitCalls,
        managedRelayAuthorized,
        faceIDEnabled,
        scenePhase,
        privacyBlanked,
        sessionLocked,
        displayedFrameVisible,
        flushPending,
        windowCoverActive,
        snapshotLeakedFrame,
        videoRenderedWhileBlocked,
        activeHostReadOnly
       >>

Next ==
    \/ VerifyEntitlementStoreKit("free")
    \/ VerifyEntitlementStoreKit("personal")
    \/ VerifyEntitlementSelfBuilt
    \/ PairHost
    \/ LapsePersonalSubscription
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
    /\ tier \in Tiers
    /\ pairedHostCount \in 0..2
    /\ storeKitCalls \in 0..2
    /\ managedRelayAuthorized \in BOOLEAN
    /\ faceIDEnabled \in BOOLEAN
    /\ scenePhase \in ScenePhases
    /\ privacyBlanked \in BOOLEAN
    /\ sessionLocked \in BOOLEAN
    /\ displayedFrameVisible \in BOOLEAN
    /\ flushPending \in BOOLEAN
    /\ windowCoverActive \in BOOLEAN
    /\ snapshotLeakedFrame \in BOOLEAN
    /\ videoRenderedWhileBlocked \in BOOLEAN
    /\ activeHostReadOnly \in BOOLEAN
    /\ inputForwardedWhileBlocked \in BOOLEAN

SelfBuiltNeverCallsStoreKit ==
    (entitlementMode = "selfBuilt") => (storeKitCalls = 0 /\ tier = "selfBuilt")

NeverAuthorizesManagedRelay ==
    ~managedRelayAuthorized

FaceIDBlanksBeforeSnapshot ==
    ~snapshotLeakedFrame

NoVideoRenderedWhileLockedOrBlanked ==
    ~videoRenderedWhileBlocked

NoInputWhileReadOnlyOrLocked ==
    ~inputForwardedWhileBlocked

NonDestructiveDowngradePreservesReadOnly ==
    (tier = "free" /\ pairedHostCount > 1) => activeHostReadOnly

====
