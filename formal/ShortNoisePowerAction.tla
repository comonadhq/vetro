---- MODULE ShortNoisePowerAction ----
EXTENDS Naturals

CONSTANTS MaxPowerCalls

VARIABLES
    deviceLocked,
    faceIDLockEnabled,
    appLocked,
    keychainLocked,
    clientViewOnly,
    hostViewOnly,
    accessibilityTrusted,
    peerRevoked,
    activeSession,
    displayHoldActive,
    pendingControlAction,
    wireMode,
    inFlightFrame,
    hostPowerCalls,
    clientSentWhileBlocked,
    hostExecutedWhileBlocked,
    lockPreemptedSession,
    sleepLeftSessionConnected,
    pendingControlStale,
    queuedWhileDeviceLocked,
    renderedDesktopFrames,
    mediaLanesOpened

vars == <<
    deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
    clientViewOnly, hostViewOnly, accessibilityTrusted, peerRevoked,
    activeSession, displayHoldActive, pendingControlAction,
    wireMode, inFlightFrame, hostPowerCalls,
    clientSentWhileBlocked, hostExecutedWhileBlocked,
    lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
    renderedDesktopFrames, mediaLanesOpened
>>

SessionStates == {"none", "connected", "endedHostSleeping"}
PowerActions == {"lock", "sleep"}
PendingActions == {"none", "lock", "sleep"}
WireModes == {"idle", "powerAction0x04"}
FrameKinds == {"none", "lock", "sleep", "other"}

ClientBlocked ==
    deviceLocked \/ appLocked \/ keychainLocked \/ clientViewOnly

HostBlocked ==
    hostViewOnly \/ ~accessibilityTrusted \/ peerRevoked

TypeOK ==
    /\ deviceLocked \in BOOLEAN
    /\ faceIDLockEnabled \in BOOLEAN
    /\ appLocked \in BOOLEAN
    /\ keychainLocked \in BOOLEAN
    /\ clientViewOnly \in BOOLEAN
    /\ hostViewOnly \in BOOLEAN
    /\ accessibilityTrusted \in BOOLEAN
    /\ peerRevoked \in BOOLEAN
    /\ activeSession \in SessionStates
    /\ displayHoldActive \in BOOLEAN
    /\ pendingControlAction \in PendingActions
    /\ wireMode \in WireModes
    /\ inFlightFrame \in FrameKinds
    /\ hostPowerCalls \in 0..MaxPowerCalls
    /\ clientSentWhileBlocked \in BOOLEAN
    /\ hostExecutedWhileBlocked \in BOOLEAN
    /\ lockPreemptedSession \in BOOLEAN
    /\ sleepLeftSessionConnected \in BOOLEAN
    /\ pendingControlStale \in BOOLEAN
    /\ queuedWhileDeviceLocked \in BOOLEAN
    /\ renderedDesktopFrames \in 0..1
    /\ mediaLanesOpened \in 0..1

Init ==
    /\ deviceLocked \in BOOLEAN
    /\ faceIDLockEnabled \in BOOLEAN
    /\ appLocked = faceIDLockEnabled
    /\ keychainLocked \in BOOLEAN
    /\ clientViewOnly \in BOOLEAN
    /\ hostViewOnly \in BOOLEAN
    /\ accessibilityTrusted \in BOOLEAN
    /\ peerRevoked = FALSE
    /\ activeSession \in {"none", "connected"}
    /\ displayHoldActive = (activeSession = "connected")
    /\ pendingControlAction = "none"
    /\ wireMode = "idle"
    /\ inFlightFrame = "none"
    /\ hostPowerCalls = 0
    /\ clientSentWhileBlocked = FALSE
    /\ hostExecutedWhileBlocked = FALSE
    /\ lockPreemptedSession = FALSE
    /\ sleepLeftSessionConnected = FALSE
    /\ pendingControlStale = FALSE
    /\ queuedWhileDeviceLocked = FALSE
    /\ renderedDesktopFrames = 0
    /\ mediaLanesOpened = 0

ToggleDeviceLock ==
    /\ deviceLocked' = ~deviceLocked
    /\ UNCHANGED <<
        faceIDLockEnabled, appLocked, keychainLocked, clientViewOnly,
        hostViewOnly, accessibilityTrusted, peerRevoked, activeSession,
        displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        renderedDesktopFrames, mediaLanesOpened
        >>

UnlockAppWithFaceID ==
    /\ ~deviceLocked
    /\ appLocked
    /\ appLocked' = FALSE
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, keychainLocked, clientViewOnly,
        hostViewOnly, accessibilityTrusted, peerRevoked, activeSession,
        displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        renderedDesktopFrames, mediaLanesOpened
        >>

BackgroundApp ==
    /\ pendingControlAction' = "none"
    /\ pendingControlStale' = (pendingControlAction' /= "none")
    /\ appLocked' = IF faceIDLockEnabled THEN TRUE ELSE appLocked
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, keychainLocked, clientViewOnly,
        hostViewOnly, accessibilityTrusted, peerRevoked, activeSession,
        displayHoldActive, wireMode, inFlightFrame, hostPowerCalls,
        clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, queuedWhileDeviceLocked,
        renderedDesktopFrames, mediaLanesOpened
        >>

ToggleKeychainLock ==
    /\ keychainLocked' = ~keychainLocked
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, clientViewOnly,
        hostViewOnly, accessibilityTrusted, peerRevoked, activeSession,
        displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        renderedDesktopFrames, mediaLanesOpened
        >>

ToggleHostViewOnly ==
    /\ hostViewOnly' = ~hostViewOnly
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
        clientViewOnly, accessibilityTrusted, peerRevoked, activeSession,
        displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        renderedDesktopFrames, mediaLanesOpened
        >>

ToggleAccessibility ==
    /\ accessibilityTrusted' = ~accessibilityTrusted
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
        clientViewOnly, hostViewOnly, peerRevoked, activeSession,
        displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        renderedDesktopFrames, mediaLanesOpened
        >>

RevokePeer ==
    /\ ~peerRevoked
    /\ peerRevoked' = TRUE
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
        clientViewOnly, hostViewOnly, accessibilityTrusted, activeSession,
        displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        renderedDesktopFrames, mediaLanesOpened
        >>

RunBackgroundPowerIntent(act) ==
    /\ act \in PowerActions
    /\ wireMode = "idle"
    /\ ~deviceLocked
    /\ ~appLocked
    /\ ~keychainLocked
    /\ ~clientViewOnly
    /\ wireMode' = "powerAction0x04"
    /\ inFlightFrame' = act
    /\ clientSentWhileBlocked' = (clientSentWhileBlocked \/ ClientBlocked)
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
        clientViewOnly, hostViewOnly, accessibilityTrusted, peerRevoked,
        activeSession, displayHoldActive, pendingControlAction,
        hostPowerCalls, hostExecutedWhileBlocked, lockPreemptedSession, sleepLeftSessionConnected,
        pendingControlStale, queuedWhileDeviceLocked,
        renderedDesktopFrames, mediaLanesOpened
        >>

TriggerControlCenterPower(act) ==
    /\ act \in PowerActions
    /\ ~deviceLocked
    /\ queuedWhileDeviceLocked' = (queuedWhileDeviceLocked \/ deviceLocked)
    /\ IF appLocked
       THEN
           /\ pendingControlAction' = act
           /\ UNCHANGED <<
               deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
               clientViewOnly, hostViewOnly, accessibilityTrusted, peerRevoked,
               activeSession, displayHoldActive, wireMode, inFlightFrame,
               hostPowerCalls, clientSentWhileBlocked, hostExecutedWhileBlocked,
               lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale,
               renderedDesktopFrames, mediaLanesOpened
               >>
       ELSE
           /\ wireMode = "idle"
           /\ ~keychainLocked
           /\ ~clientViewOnly
           /\ pendingControlAction' = "none"
           /\ wireMode' = "powerAction0x04"
           /\ inFlightFrame' = act
           /\ clientSentWhileBlocked' = (clientSentWhileBlocked \/ ClientBlocked)
           /\ UNCHANGED <<
               deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
               clientViewOnly, hostViewOnly, accessibilityTrusted, peerRevoked,
               activeSession, displayHoldActive, hostPowerCalls,
               hostExecutedWhileBlocked, lockPreemptedSession, sleepLeftSessionConnected,
               pendingControlStale, renderedDesktopFrames, mediaLanesOpened
               >>

DrainControlCenterPower ==
    /\ pendingControlAction \in PowerActions
    /\ wireMode = "idle"
    /\ ~deviceLocked
    /\ ~appLocked
    /\ ~keychainLocked
    /\ ~clientViewOnly
    /\ wireMode' = "powerAction0x04"
    /\ inFlightFrame' = pendingControlAction
    /\ pendingControlAction' = "none"
    /\ clientSentWhileBlocked' = (clientSentWhileBlocked \/ ClientBlocked)
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
        clientViewOnly, hostViewOnly, accessibilityTrusted, peerRevoked,
        activeSession, displayHoldActive, hostPowerCalls,
        hostExecutedWhileBlocked, lockPreemptedSession, sleepLeftSessionConnected,
        pendingControlStale, queuedWhileDeviceLocked,
        renderedDesktopFrames, mediaLanesOpened
        >>

SendForbiddenFrameOnPowerMode ==
    /\ wireMode = "idle"
    /\ wireMode' = "powerAction0x04"
    /\ inFlightFrame' = "other"
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
        clientViewOnly, hostViewOnly, accessibilityTrusted, peerRevoked,
        activeSession, displayHoldActive, pendingControlAction,
        hostPowerCalls, clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        renderedDesktopFrames, mediaLanesOpened
        >>

HostProcessPowerActionFrame ==
    /\ wireMode = "powerAction0x04"
    /\ wireMode' = "idle"
    /\ inFlightFrame' = "none"
    /\ IF inFlightFrame \notin PowerActions \/ HostBlocked
       THEN
           /\ UNCHANGED <<
               deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
               clientViewOnly, hostViewOnly, accessibilityTrusted, peerRevoked,
               activeSession, displayHoldActive, pendingControlAction,
               hostPowerCalls, clientSentWhileBlocked, hostExecutedWhileBlocked,
               lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
               renderedDesktopFrames, mediaLanesOpened
               >>
       ELSE
           /\ hostPowerCalls < MaxPowerCalls
           /\ hostPowerCalls' = hostPowerCalls + 1
           /\ hostExecutedWhileBlocked' =
                (hostExecutedWhileBlocked \/ HostBlocked \/ (inFlightFrame \notin PowerActions))
           /\ displayHoldActive' = FALSE
           /\ activeSession' =
                IF inFlightFrame = "sleep" /\ activeSession = "connected"
                THEN "endedHostSleeping"
                ELSE activeSession
           /\ lockPreemptedSession' =
                (lockPreemptedSession \/ (inFlightFrame = "lock" /\ activeSession = "connected" /\ activeSession' /= "connected"))
           /\ sleepLeftSessionConnected' =
                (sleepLeftSessionConnected \/ (inFlightFrame = "sleep" /\ activeSession = "connected" /\ activeSession' /= "endedHostSleeping"))
           /\ UNCHANGED <<
               deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
               clientViewOnly, hostViewOnly, accessibilityTrusted, peerRevoked,
               pendingControlAction, clientSentWhileBlocked,
               pendingControlStale, queuedWhileDeviceLocked,
               renderedDesktopFrames, mediaLanesOpened
               >>

Next ==
    \/ ToggleDeviceLock
    \/ UnlockAppWithFaceID
    \/ BackgroundApp
    \/ ToggleKeychainLock
    \/ ToggleHostViewOnly
    \/ ToggleAccessibility
    \/ RevokePeer
    \/ \E act \in PowerActions: RunBackgroundPowerIntent(act)
    \/ \E act \in PowerActions: TriggerControlCenterPower(act)
    \/ DrainControlCenterPower
    \/ SendForbiddenFrameOnPowerMode
    \/ HostProcessPowerActionFrame

Spec == Init /\ [][Next]_vars

NoPowerCallWhenBlocked ==
    /\ ~clientSentWhileBlocked
    /\ ~hostExecutedWhileBlocked
    /\ ~lockPreemptedSession
    /\ ~sleepLeftSessionConnected
    /\ ~pendingControlStale
    /\ ~queuedWhileDeviceLocked
    /\ renderedDesktopFrames = 0
    /\ mediaLanesOpened = 0

====
