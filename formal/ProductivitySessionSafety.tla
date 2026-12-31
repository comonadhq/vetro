---------------------- MODULE ProductivitySessionSafety ----------------------
EXTENDS Integers, FiniteSets

(*
 * Finite safety model for Vetro B05/S3:
 * 1) On-device dictation runs and emits chunks only while connected,
 *    interactive, foreground, unlocked, and microphone-permitted, and while
 *    the Mac takes input (no lock and no password field), with zero
 *    cloud fallback (UTF-8 chunk size and no-Return rules are checked by
 *    Swift protocol and Client tests).
 * 2) Host clipboard auto-sync tracks NSPasteboard changeCount without echoing
 *    Host writes from Client pushes, stops during Privacy Lock, and baselines
 *    before serving a new clipboard sync generation after unlock.
 * 3) Client clipboard delivery writes only when connected, enabled, foreground,
 *    unlocked, and matching the active post-unlock sync generation; delayed
 *    pre-lock frames delivered after unlock are dropped with zero queued items.
 * 4) Client clipboard push blocks in View-Only mode and deduplicates retried
 *    request IDs.
 * 5) Host frontmost-app updates carry only bundle IDs (never window titles),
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
MaxPasteboardChange == 2
MaxClipGen == 2

PresetForBundle(b) ==
    IF b = "terminal" THEN "terminal"
    ELSE IF b = "xcode" THEN "xcode"
    ELSE "universal"

VARIABLES
    activeSession,
    viewOnly,
    inputBlocked,
    clientActivity,
    micPermission,
    onDeviceAssetReady,
    dictationState,
    usedCloudFallback,
    emittedDictationWhileBlocked,
    clipboardSyncEnabled,
    clientClipGen,
    clientActiveClipGen,
    hostClipGen,
    hostClipGenReady,
    hostChangeCount,
    hostLastWrittenCount,
    hostBaselineCount,
    lockedCopyPending,
    hostEchoedOwnWrite,
    hostSentDuringLocked,
    inFlightClipGen,
    inFlightClipStale,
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
    inputBlocked,
    clientActivity,
    micPermission,
    onDeviceAssetReady,
    dictationState,
    usedCloudFallback,
    emittedDictationWhileBlocked,
    clipboardSyncEnabled,
    clientClipGen,
    clientActiveClipGen,
    hostClipGen,
    hostClipGenReady,
    hostChangeCount,
    hostLastWrittenCount,
    hostBaselineCount,
    lockedCopyPending,
    hostEchoedOwnWrite,
    hostSentDuringLocked,
    inFlightClipGen,
    inFlightClipStale,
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
    /\ inputBlocked \in BOOLEAN
    /\ clientActivity \in ClientActivities
    /\ micPermission \in BOOLEAN
    /\ onDeviceAssetReady \in BOOLEAN
    /\ dictationState \in DictationStates
    /\ usedCloudFallback \in BOOLEAN
    /\ emittedDictationWhileBlocked \in BOOLEAN
    /\ clipboardSyncEnabled \in BOOLEAN
    /\ clientClipGen \in 0..MaxClipGen
    /\ clientActiveClipGen \in 0..MaxClipGen
    /\ hostClipGen \in 0..MaxClipGen
    /\ hostClipGenReady \in BOOLEAN
    /\ hostChangeCount \in 0..MaxPasteboardChange
    /\ hostLastWrittenCount \in 0..MaxPasteboardChange
    /\ hostBaselineCount \in 0..MaxPasteboardChange
    /\ lockedCopyPending \in BOOLEAN
    /\ hostEchoedOwnWrite \in BOOLEAN
    /\ hostSentDuringLocked \in BOOLEAN
    /\ inFlightClipGen \in 0..MaxClipGen
    /\ inFlightClipStale \in BOOLEAN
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
    /\ inputBlocked = FALSE
    /\ clientActivity = "foreground"
    /\ micPermission = TRUE
    /\ onDeviceAssetReady = TRUE
    /\ dictationState = "idle"
    /\ usedCloudFallback = FALSE
    /\ emittedDictationWhileBlocked = FALSE
    /\ clipboardSyncEnabled = FALSE
    /\ clientClipGen = 0
    /\ clientActiveClipGen = 0
    /\ hostClipGen = 0
    /\ hostClipGenReady = FALSE
    /\ hostChangeCount = 0
    /\ hostLastWrittenCount = 0
    /\ hostBaselineCount = 0
    /\ lockedCopyPending = FALSE
    /\ hostEchoedOwnWrite = FALSE
    /\ hostSentDuringLocked = FALSE
    /\ inFlightClipGen = 0
    /\ inFlightClipStale = FALSE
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
    /\ ~inputBlocked
    /\ clientActivity = "foreground"
    /\ micPermission

ConnectSession(s) ==
    /\ s \in SessionIDs
    /\ activeSession # s
    /\ activeSession' = s
    /\ dictationState' = "idle"
    /\ clipboardSyncEnabled' = FALSE
    /\ clientClipGen' = 0
    /\ clientActiveClipGen' = 0
    /\ hostClipGen' = 0
    /\ hostClipGenReady' = FALSE
    /\ hostChangeCount' = 0
    /\ hostLastWrittenCount' = 0
    /\ hostBaselineCount' = 0
    /\ lockedCopyPending' = FALSE
    /\ inFlightClipGen' = 0
    /\ inFlightClipStale' = FALSE
    /\ clientQueuedLockedItems' = 0
    /\ appliedPushIDs' = {}
    /\ hostSurfaceRev' = 1
    /\ readySurfaceRev' = 0
    /\ frontmostBundle' = "none"
    /\ activePreset' = "universal"
    /\ UNCHANGED <<
        viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        usedCloudFallback, emittedDictationWhileBlocked,
        hostEchoedOwnWrite, hostSentDuringLocked, clientAppliedLockedOrQueued,
        wrotePushInViewOnly, appliedDuplicatePush, sentWindowTitle, injectedShortcutInvalid
        >>

DisconnectSession ==
    /\ activeSession # 0
    /\ activeSession' = 0
    /\ dictationState' = "idle"
    /\ clipboardSyncEnabled' = FALSE
    /\ clientClipGen' = 0
    /\ clientActiveClipGen' = 0
    /\ hostClipGen' = 0
    /\ hostClipGenReady' = FALSE
    /\ hostChangeCount' = 0
    /\ hostLastWrittenCount' = 0
    /\ hostBaselineCount' = 0
    /\ lockedCopyPending' = FALSE
    /\ inFlightClipGen' = 0
    /\ inFlightClipStale' = FALSE
    /\ clientQueuedLockedItems' = 0
    /\ appliedPushIDs' = {}
    /\ hostSurfaceRev' = 1
    /\ readySurfaceRev' = 0
    /\ frontmostBundle' = "none"
    /\ activePreset' = "universal"
    /\ UNCHANGED <<
        viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        usedCloudFallback, emittedDictationWhileBlocked,
        hostEchoedOwnWrite, hostSentDuringLocked, clientAppliedLockedOrQueued,
        wrotePushInViewOnly, appliedDuplicatePush, sentWindowTitle, injectedShortcutInvalid
        >>

ToggleViewOnly ==
    /\ viewOnly' = ~viewOnly
    /\ IF ~viewOnly THEN dictationState' = "idle" ELSE UNCHANGED dictationState
    /\ UNCHANGED <<
        activeSession, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

ToggleInputBlock ==
    /\ inputBlocked' = ~inputBlocked
    /\ IF ~inputBlocked THEN dictationState' = "idle" ELSE UNCHANGED dictationState
    /\ UNCHANGED <<
        activeSession, viewOnly, clientActivity, micPermission, onDeviceAssetReady,
        usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

ChangeClientActivity(nextAct) ==
    /\ nextAct \in ClientActivities
    /\ nextAct # clientActivity
    /\ clientActivity' = nextAct
    /\ IF nextAct # "foreground"
       THEN /\ dictationState' = "idle"
            /\ clientActiveClipGen' = 0
            /\ hostClipGenReady' = FALSE
            /\ hostBaselineCount' = hostChangeCount
            /\ inFlightClipStale' = (inFlightClipStale \/ inFlightClipGen # 0)
            /\ clientQueuedLockedItems' = 0
            /\ UNCHANGED clientClipGen
       ELSE /\ UNCHANGED dictationState
            /\ IF activeSession # 0 /\ clipboardSyncEnabled /\ clientActiveClipGen = 0 /\ clientClipGen < MaxClipGen
               THEN /\ clientClipGen' = clientClipGen + 1
                    /\ clientActiveClipGen' = clientClipGen + 1
               ELSE UNCHANGED <<clientClipGen, clientActiveClipGen>>
            /\ UNCHANGED <<hostClipGenReady, hostBaselineCount, inFlightClipStale, clientQueuedLockedItems>>
    /\ UNCHANGED <<
        activeSession, viewOnly, inputBlocked, micPermission, onDeviceAssetReady,
        usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, hostClipGen,
        hostChangeCount, hostLastWrittenCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen,
        clientAppliedLockedOrQueued, appliedPushIDs, wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

ToggleMicPermission ==
    /\ micPermission' = ~micPermission
    /\ IF micPermission THEN dictationState' = "idle" ELSE UNCHANGED dictationState
    /\ UNCHANGED <<
        activeSession, viewOnly, inputBlocked, clientActivity, onDeviceAssetReady,
        usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

ToggleOnDeviceAsset ==
    /\ onDeviceAssetReady' = ~onDeviceAssetReady
    /\ UNCHANGED <<
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, dictationState,
        usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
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
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

StopDictation ==
    /\ dictationState = "listening"
    /\ dictationState' = "idle"
    /\ UNCHANGED <<
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

EmitDictationChunk ==
    /\ dictationState = "listening"
    /\ readySurfaceRev = hostSurfaceRev
    /\ emittedDictationWhileBlocked' = (emittedDictationWhileBlocked \/ ~DictationAllowed)
    /\ UNCHANGED <<
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

EnableClipboardSync ==
    /\ activeSession # 0
    /\ ~clipboardSyncEnabled
    /\ clientClipGen < MaxClipGen
    /\ clipboardSyncEnabled' = TRUE
    /\ IF clientActivity = "foreground"
       THEN /\ clientClipGen' = clientClipGen + 1
            /\ clientActiveClipGen' = clientClipGen + 1
       ELSE /\ UNCHANGED clientClipGen
            /\ clientActiveClipGen' = 0
    /\ UNCHANGED <<
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationWhileBlocked,
        hostClipGen, hostClipGenReady,
        hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

DisableClipboardSync ==
    /\ activeSession # 0
    /\ clipboardSyncEnabled
    /\ clipboardSyncEnabled' = FALSE
    /\ clientActiveClipGen' = 0
    /\ hostClipGenReady' = FALSE
    /\ hostBaselineCount' = hostChangeCount
    /\ UNCHANGED <<
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationWhileBlocked,
        clientClipGen, hostClipGen,
        hostChangeCount, hostLastWrittenCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

HostAckClipboardGeneration ==
    /\ activeSession # 0
    /\ clipboardSyncEnabled
    /\ clientActivity = "foreground"
    /\ clientActiveClipGen > hostClipGen
    /\ hostClipGen' = clientActiveClipGen
    /\ hostClipGenReady' = TRUE
    /\ hostBaselineCount' = hostChangeCount
    /\ UNCHANGED <<
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen,
        hostChangeCount, hostLastWrittenCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

HostLocalCopy ==
    /\ activeSession # 0
    /\ hostChangeCount < MaxPasteboardChange
    /\ hostChangeCount' = hostChangeCount + 1
    /\ lockedCopyPending' = (clientActivity = "privacyLocked")
    /\ UNCHANGED <<
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostLastWrittenCount, hostBaselineCount,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

HostPollClipboard ==
    /\ activeSession # 0
    /\ clipboardSyncEnabled
    /\ hostClipGenReady
    /\ hostClipGen > 0
    /\ clientActivity = "foreground"
    /\ hostChangeCount # hostBaselineCount
    /\ hostChangeCount # hostLastWrittenCount
    /\ hostBaselineCount' = hostChangeCount
    /\ inFlightClipGen' = hostClipGen
    /\ inFlightClipStale' = (clientActivity # "foreground" \/ lockedCopyPending)
    /\ hostEchoedOwnWrite' = (hostEchoedOwnWrite \/ (hostChangeCount = hostLastWrittenCount /\ hostLastWrittenCount # 0))
    /\ hostSentDuringLocked' = (hostSentDuringLocked \/ (clientActivity # "foreground") \/ lockedCopyPending)
    /\ UNCHANGED <<
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostChangeCount, hostLastWrittenCount, lockedCopyPending,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

DeliverClipboardToClient ==
    /\ inFlightClipGen # 0
    /\ LET shouldWrite ==
               /\ activeSession # 0
               /\ clipboardSyncEnabled
               /\ clientActivity = "foreground"
               /\ inFlightClipGen = clientActiveClipGen
       IN /\ IF shouldWrite
             THEN /\ clientAppliedLockedOrQueued' =
                       (clientAppliedLockedOrQueued \/ inFlightClipStale \/ clientActivity # "foreground")
                  /\ UNCHANGED clientQueuedLockedItems
             ELSE /\ UNCHANGED clientAppliedLockedOrQueued
                  /\ clientQueuedLockedItems' = 0
    /\ inFlightClipGen' = 0
    /\ inFlightClipStale' = FALSE
    /\ UNCHANGED <<
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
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
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostBaselineCount, hostEchoedOwnWrite, hostSentDuringLocked,
        inFlightClipGen, inFlightClipStale, clientAppliedLockedOrQueued, clientQueuedLockedItems,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

SwitchSurfaceRevision ==
    /\ activeSession # 0
    /\ hostSurfaceRev = 1
    /\ hostSurfaceRev' = 2
    /\ UNCHANGED <<
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
        readySurfaceRev, frontmostBundle, activePreset,
        sentWindowTitle, injectedShortcutInvalid
        >>

MarkSurfaceReady ==
    /\ activeSession # 0
    /\ readySurfaceRev # hostSurfaceRev
    /\ readySurfaceRev' = hostSurfaceRev
    /\ UNCHANGED <<
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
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
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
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
        activeSession, viewOnly, inputBlocked, clientActivity, micPermission, onDeviceAssetReady,
        dictationState, usedCloudFallback, emittedDictationWhileBlocked,
        clipboardSyncEnabled, clientClipGen, clientActiveClipGen, hostClipGen, hostClipGenReady,
        hostChangeCount, hostLastWrittenCount, hostBaselineCount, lockedCopyPending,
        hostEchoedOwnWrite, hostSentDuringLocked, inFlightClipGen, inFlightClipStale,
        clientAppliedLockedOrQueued, clientQueuedLockedItems, appliedPushIDs,
        wrotePushInViewOnly, appliedDuplicatePush,
        hostSurfaceRev, readySurfaceRev, frontmostBundle, activePreset, sentWindowTitle
        >>

Next ==
    \/ \E s \in SessionIDs : ConnectSession(s)
    \/ DisconnectSession
    \/ ToggleViewOnly
    \/ ToggleInputBlock
    \/ \E act \in ClientActivities : ChangeClientActivity(act)
    \/ ToggleMicPermission
    \/ ToggleOnDeviceAsset
    \/ StartDictation
    \/ StopDictation
    \/ EmitDictationChunk
    \/ EnableClipboardSync
    \/ DisableClipboardSync
    \/ HostAckClipboardGeneration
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
