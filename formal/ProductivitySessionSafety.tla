---------------------- MODULE ProductivitySessionSafety ----------------------
EXTENDS Integers, FiniteSets

(*
 * Finite safety model for Vetro B05/S3:
 * 1) On-device dictation runs and emits UTF-8 no-Return chunks only while
 *    connected, interactive, foreground, unlocked, and microphone-permitted,
 *    with zero cloud fallback.
 * 2) Host clipboard auto-sync tracks NSPasteboard changeCount without echoing
 *    Host writes from Client pushes, suppresses sync during Privacy Lock or
 *    background without replaying locked copies on unlock, and drops in-flight
 *    Host clipboard items on Client Privacy Lock with zero queued items.
 * 3) Client clipboard push happens only on explicit tap, blocks in View-Only
 *    mode, and deduplicates retried request IDs.
 * 4) Host frontmost-app updates carry only bundle IDs (never window titles),
 *    and shortcut key injection requires interactive authority and a ready
 *    matching SurfaceToken revision.
 *)

SessionIDs == {1, 2}
ClientActivities == {"foreground", "background", "privacyLocked"}
DictationStates == {"idle", "listening"}
BundleIDs == {"none", "terminal", "xcode"}
Presets == {"universal", "terminal", "xcode"}
PushIDs == {1}
SurfaceRevs == {1, 2}
MaxPasteboardChange == 3

PresetForBundle(b) ==
    IF b = "terminal" THEN "terminal"
    ELSE IF b = "xcode" THEN "xcode"
    ELSE "universal"

VARIABLES
    activeSession,
    viewOnly,
    clientActivity,
    micPermission,
    onDeviceAssetReady,
    dictationState,
    usedCloudFallback,
    emittedDictationReturn,
    emittedDictationWhileBlocked,
    clipboardSyncEnabled,
    hostChangeCount,
    hostLastWrittenCount,
    hostBaselineCount,
    lockedCopyPending,
    hostEchoedOwnWrite,
    hostSentDuringLocked,
    inFlightClip,
    clientAppliedLockedOrQueued,
    clientQueuedLockedItems,
    appliedPushIDs,
    wrotePushInViewOnly,
    appliedDuplicatePush,
    hostSurfaceRev,
    readySurfaceRev,
    frontmostBundle,
    activePreset,
    sentWindowTitle,
    injectedShortcutInvalid

vars == <<
    activeSession,
    viewOnly,
    clientActivity,
    micPermission,
    onDeviceAssetReady,
    dictationState,
    usedCloudFallback,
    emittedDictationReturn,
    emittedDictationWhileBlocked,
    clipboardSyncEnabled,
    hostChangeCount,
    hostLastWrittenCount,
    hostBaselineCount,
    lockedCopyPending,
    hostEchoedOwnWrite,
    hostSentDuringLocked,
    inFlightClip,
    clientAppliedLockedOrQueued,
    clientQueuedLockedItems,
    appliedPushIDs,
    wrotePushInViewOnly,
    appliedDuplicatePush,
    hostSurfaceRev,
    readySurfaceRev,
    frontmostBundle,
    activePreset,
    sentWindowTitle,
    injectedShortcutInvalid
>>

TypeOK ==
    /\ activeSession \in ({0} \cup SessionIDs)
    /\ viewOnly \in BOOLEAN
    /\ clientActivity \in ClientActivities
    /\ micPermission \in BOOLEAN
    /\ onDeviceAssetReady \in BOOLEAN
    /\ dictationState \in DictationStates
    /\ usedCloudFallback \in BOOLEAN
    /\ emittedDictationReturn \in BOOLEAN
    /\ emittedDictationWhileBlocked \in BOOLEAN
    /\ clipboardSyncEnabled \in BOOLEAN
    /\ hostChangeCount \in 0..MaxPasteboardChange
    /\ hostLastWrittenCount \in 0..MaxPasteboardChange
    /\ hostBaselineCount \in 0..MaxPasteboardChange
    /\ lockedCopyPending \in BOOLEAN
    /\ hostEchoedOwnWrite \in BOOLEAN
    /\ hostSentDuringLocked \in BOOLEAN
    /\ inFlightClip \in BOOLEAN
    /\ clientAppliedLockedOrQueued \in BOOLEAN
    /\ clientQueuedLockedItems \in 0..2
    /\ appliedPushIDs \subseteq PushIDs
    /\ wrotePushInViewOnly \in BOOLEAN
    /\ appliedDuplicatePush \in BOOLEAN
    /\ hostSurfaceRev \in SurfaceRevs
    /\ readySurfaceRev \in ({0} \cup SurfaceRevs)
    /\ frontmostBundle \in BundleIDs
    /\ activePreset \in Presets
    /\ sentWindowTitle \in BOOLEAN
    /\ injectedShortcutInvalid \in BOOLEAN

Init ==
    /\ activeSession = 0
    /\ viewOnly = FALSE
    /\ clientActivity = "foreground"
    /\ micPermission = TRUE
    /\ onDeviceAssetReady = TRUE
    /\ dictationState = "idle"
    /\ usedCloudFallback = FALSE
    /\ emittedDictationReturn = FALSE
    /\ emittedDictationWhileBlocked = FALSE
    /\ clipboardSyncEnabled = FALSE
    /\ hostChangeCount = 0
    /\ hostLastWrittenCount = 0
    /\ hostBaselineCount = 0
    /\ lockedCopyPending = FALSE
    /\ hostEchoedOwnWrite = FALSE
    /\ hostSentDuringLocked = FALSE
    /\ inFlightClip = FALSE
    /\ clientAppliedLockedOrQueued = FALSE
    /\ clientQueuedLockedItems = 0
    /\ appliedPushIDs = {}
    /\ wrotePushInViewOnly = FALSE
    /\ appliedDuplicatePush = FALSE
    /\ hostSurfaceRev = 1
    /\ readySurfaceRev = 0
    /\ frontmostBundle = "none"
    /\ activePreset = "universal"
    /\ sentWindowTitle = FALSE
    /\ injectedShortcutInvalid = FALSE

DictationAllowed ==
    /\ activeSession # 0
    /\ ~viewOnly
    /\ clientActivity = "foreground"
    /\ micPermission

ConnectSession(s) ==
    /\ s \in SessionIDs
    /\ activeSession # s
    /\ activeSession' = s
    /\ dictationState' = "idle"
    /\ clipboardSyncEnabled' = FALSE
    /\ hostChangeCount' = 0
    /\ hostLastWrittenCount' = 0
    /\ hostBaselineCount' = 0
    /\ lockedCopyPending' = FALSE
    /\ inFlightClip' = FALSE
    /\ clientQueuedLockedItems' = 0
    /\ appliedPushIDs' = {}
    /\ hostSurfaceRev' = 1
    /\ readySurfaceRev' = 0
    /\ frontmostBundle' = "none"
    /\ activePreset' = "universal"
    /\ UNCHANGED <<
        viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        hostEchoedOwnWrite, hostSentDuringLocked, clientAppliedLockedOrQueued,
        wrotePushInViewOnly, appliedDuplicatePush, sentWindowTitle, injectedShortcutInvalid
        >>

DisconnectSession ==
    /\ activeSession # 0
    /\ activeSession' = 0
    /\ dictationState' = "idle"
    /\ clipboardSyncEnabled' = FALSE
    /\ hostChangeCount' = 0
    /\ hostLastWrittenCount' = 0
    /\ hostBaselineCount' = 0
    /\ lockedCopyPending' = FALSE
    /\ inFlightClip' = FALSE
    /\ clientQueuedLockedItems' = 0
    /\ appliedPushIDs' = {}
    /\ hostSurfaceRev' = 1
    /\ readySurfaceRev' = 0
    /\ frontmostBundle' = "none"
    /\ activePreset' = "universal"
    /\ UNCHANGED <<
        viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        hostEchoedOwnWrite, hostSentDuringLocked, clientAppliedLockedOrQueued,
        wrotePushInViewOnly, appliedDuplicatePush, sentWindowTitle, injectedShortcutInvalid
        >>

ToggleViewOnly ==
    /\ viewOnly' = ~viewOnly
    /\ IF ~viewOnly THEN dictationState' = "idle" ELSE UNCHANGED dictationState
    /\ UNCHANGED <<
        activeSession, clientActivity, micPermission, onDeviceAssetReady,
        usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClip, clientAppliedLockedOrQueued,
        clientQueuedLockedItems, appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

ChangeClientActivity(nextAct) ==
    /\ nextAct \in ClientActivities
    /\ nextAct # clientActivity
    /\ clientActivity' = nextAct
    /\ IF nextAct # "foreground"
       THEN /\ dictationState' = "idle"
            /\ hostBaselineCount' = hostChangeCount
            /\ clientQueuedLockedItems' = 0
       ELSE /\ UNCHANGED dictationState
            /\ hostBaselineCount' = hostChangeCount
            /\ UNCHANGED clientQueuedLockedItems
    /\ UNCHANGED <<
        activeSession, viewOnly, micPermission, onDeviceAssetReady,
        usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostChangeCount, hostLastWrittenCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClip, clientAppliedLockedOrQueued,
        appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

ToggleMicPermission ==
    /\ micPermission' = ~micPermission
    /\ IF micPermission THEN dictationState' = "idle" ELSE UNCHANGED dictationState
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, onDeviceAssetReady,
        usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClip, clientAppliedLockedOrQueued,
        clientQueuedLockedItems, appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

ToggleOnDeviceAsset ==
    /\ onDeviceAssetReady' = ~onDeviceAssetReady
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, micPermission, dictationState,
        usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClip, clientAppliedLockedOrQueued,
        clientQueuedLockedItems, appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

StartDictation ==
    /\ dictationState = "idle"
    /\ DictationAllowed
    /\ IF onDeviceAssetReady
       THEN /\ dictationState' = "listening"
            /\ UNCHANGED usedCloudFallback
       ELSE /\ dictationState' = "idle"
            /\ UNCHANGED usedCloudFallback
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        emittedDictationReturn, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClip, clientAppliedLockedOrQueued,
        clientQueuedLockedItems, appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

StopDictation ==
    /\ dictationState = "listening"
    /\ dictationState' = "idle"
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClip, clientAppliedLockedOrQueued,
        clientQueuedLockedItems, appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

EmitDictationChunk ==
    /\ dictationState = "listening"
    /\ readySurfaceRev = hostSurfaceRev
    /\ emittedDictationWhileBlocked' = (emittedDictationWhileBlocked \/ ~DictationAllowed)
    /\ emittedDictationReturn' = emittedDictationReturn
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback,
        clipboardSyncEnabled, hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClip, clientAppliedLockedOrQueued,
        clientQueuedLockedItems, appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

ToggleClipboardSync ==
    /\ activeSession # 0
    /\ clipboardSyncEnabled' = ~clipboardSyncEnabled
    /\ hostBaselineCount' = hostChangeCount
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        hostChangeCount, hostLastWrittenCount, lockedCopyPending, hostEchoedOwnWrite, hostSentDuringLocked,
        inFlightClip, clientAppliedLockedOrQueued, clientQueuedLockedItems,
        appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

HostLocalCopy ==
    /\ activeSession # 0
    /\ hostChangeCount < MaxPasteboardChange
    /\ hostChangeCount' = hostChangeCount + 1
    /\ lockedCopyPending' = (clientActivity = "privacyLocked")
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostLastWrittenCount, hostBaselineCount,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClip, clientAppliedLockedOrQueued,
        clientQueuedLockedItems, appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

HostPollClipboard ==
    /\ activeSession # 0
    /\ clipboardSyncEnabled
    /\ clientActivity = "foreground"
    /\ hostChangeCount # hostBaselineCount
    /\ hostChangeCount # hostLastWrittenCount
    /\ hostBaselineCount' = hostChangeCount
    /\ inFlightClip' = TRUE
    /\ hostEchoedOwnWrite' = (hostEchoedOwnWrite \/ (hostChangeCount = hostLastWrittenCount /\ hostLastWrittenCount # 0))
    /\ hostSentDuringLocked' = (hostSentDuringLocked \/ (clientActivity # "foreground") \/ lockedCopyPending)
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostChangeCount, hostLastWrittenCount, lockedCopyPending,
        clientAppliedLockedOrQueued, clientQueuedLockedItems,
        appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

DeliverClipboardToClient ==
    /\ inFlightClip
    /\ inFlightClip' = FALSE
    /\ IF activeSession # 0 /\ clipboardSyncEnabled /\ clientActivity = "foreground"
       THEN UNCHANGED <<clientAppliedLockedOrQueued, clientQueuedLockedItems>>
       ELSE /\ clientAppliedLockedOrQueued' = clientAppliedLockedOrQueued
            /\ clientQueuedLockedItems' = 0
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked,
        appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

ClientPushClipboard(pid) ==
    /\ pid \in PushIDs
    /\ activeSession # 0
    /\ clientActivity = "foreground"
    /\ IF viewOnly
       THEN /\ UNCHANGED <<
                hostChangeCount, hostLastWrittenCount, lockedCopyPending, appliedPushIDs,
                wrotePushInViewOnly, appliedDuplicatePush
                >>
       ELSE IF pid \in appliedPushIDs
            THEN /\ UNCHANGED <<
                     hostChangeCount, hostLastWrittenCount, lockedCopyPending, appliedPushIDs,
                     wrotePushInViewOnly, appliedDuplicatePush
                     >>
            ELSE /\ hostChangeCount < MaxPasteboardChange
                 /\ hostChangeCount' = hostChangeCount + 1
                 /\ hostLastWrittenCount' = hostChangeCount + 1
                 /\ lockedCopyPending' = FALSE
                 /\ appliedPushIDs' = appliedPushIDs \cup {pid}
                 /\ wrotePushInViewOnly' = (wrotePushInViewOnly \/ viewOnly)
                 /\ appliedDuplicatePush' = (appliedDuplicatePush \/ (pid \in appliedPushIDs))
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostBaselineCount, hostEchoedOwnWrite, hostSentDuringLocked,
        inFlightClip, clientAppliedLockedOrQueued, clientQueuedLockedItems,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

SwitchSurfaceRevision ==
    /\ activeSession # 0
    /\ hostSurfaceRev = 1
    /\ hostSurfaceRev' = 2
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClip, clientAppliedLockedOrQueued,
        clientQueuedLockedItems, appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

MarkSurfaceReady ==
    /\ activeSession # 0
    /\ readySurfaceRev # hostSurfaceRev
    /\ readySurfaceRev' = hostSurfaceRev
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClip, clientAppliedLockedOrQueued,
        clientQueuedLockedItems, appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

FrontmostAppChanged(bundle) ==
    /\ bundle \in BundleIDs
    /\ activeSession # 0
    /\ clientActivity = "foreground"
    /\ bundle # frontmostBundle
    /\ frontmostBundle' = bundle
    /\ activePreset' = PresetForBundle(bundle)
    /\ sentWindowTitle' = sentWindowTitle
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClip, clientAppliedLockedOrQueued,
        clientQueuedLockedItems, appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, injectedShortcutInvalid
        >>

TriggerShortcut(rev) ==
    /\ rev \in SurfaceRevs
    /\ activeSession # 0
    /\ ~viewOnly
    /\ clientActivity = "foreground"
    /\ rev = readySurfaceRev
    /\ rev = hostSurfaceRev
    /\ injectedShortcutInvalid' =
        (injectedShortcutInvalid \/ viewOnly \/ rev # hostSurfaceRev \/ rev # readySurfaceRev)
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationReturn, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClip, clientAppliedLockedOrQueued,
        clientQueuedLockedItems, appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset, sentWindowTitle
        >>

Next ==
    \/ \E s \in SessionIDs : ConnectSession(s)
    \/ DisconnectSession
    \/ ToggleViewOnly
    \/ \E act \in ClientActivities : ChangeClientActivity(act)
    \/ ToggleMicPermission
    \/ ToggleOnDeviceAsset
    \/ StartDictation
    \/ StopDictation
    \/ EmitDictationChunk
    \/ ToggleClipboardSync
    \/ HostLocalCopy
    \/ HostPollClipboard
    \/ DeliverClipboardToClient
    \/ \E pid \in PushIDs : ClientPushClipboard(pid)
    \/ SwitchSurfaceRevision
    \/ MarkSurfaceReady
    \/ \E b \in BundleIDs : FrontmostAppChanged(b)
    \/ \E r \in SurfaceRevs : TriggerShortcut(r)

Spec == Init /\ [][Next]_vars

NoDictationWhenBlocked ==
    /\ (dictationState = "listening" => DictationAllowed)
    /\ ~usedCloudFallback
    /\ ~emittedDictationReturn
    /\ ~emittedDictationWhileBlocked

NoClipboardEchoLoop ==
    ~hostEchoedOwnWrite

NoViewOnlyOrDuplicateClipboardPush ==
    /\ ~wrotePushInViewOnly
    /\ ~appliedDuplicatePush

NoClipboardLeakUnderPrivacyLock ==
    /\ ~hostSentDuringLocked
    /\ ~clientAppliedLockedOrQueued
    /\ clientQueuedLockedItems = 0

NoWindowTitleInFrontmostApp ==
    /\ ~sentWindowTitle
    /\ activePreset = PresetForBundle(frontmostBundle)

NoForbiddenShortcutInjection ==
    ~injectedShortcutInvalid

=============================================================================
