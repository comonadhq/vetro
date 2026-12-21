---- MODULE ShortNoisePowerAction ----
EXTENDS Naturals

CONSTANTS MaxPowerCalls, MaxUnauthChannels, MaxConcurrentPower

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
    unauthChannels,
    activePowerExecutions,
    clientSentWhileBlocked,
    hostExecutedWhileBlocked,
    lockPreemptedSession,
    sleepLeftSessionConnected,
    pendingControlStale,
    queuedWhileDeviceLocked,
    oversizedMsg1Decrypted,
    oversizedConfirmationAccepted,
    unauthCapExceeded,
    powerCapExceeded,
    powerExecutedWithoutSlot,
    renderedDesktopFrames,
    mediaLanesOpened

vars == <<
    deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
    clientViewOnly, hostViewOnly, accessibilityTrusted, peerRevoked,
    activeSession, displayHoldActive, pendingControlAction,
    wireMode, inFlightFrame, hostPowerCalls,
    unauthChannels, activePowerExecutions,
    clientSentWhileBlocked, hostExecutedWhileBlocked,
    lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
    oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
    powerExecutedWithoutSlot,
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
    /\ unauthChannels \in 0..MaxUnauthChannels
    /\ activePowerExecutions \in 0..MaxConcurrentPower
    /\ clientSentWhileBlocked \in BOOLEAN
    /\ hostExecutedWhileBlocked \in BOOLEAN
    /\ lockPreemptedSession \in BOOLEAN
    /\ sleepLeftSessionConnected \in BOOLEAN
    /\ pendingControlStale \in BOOLEAN
    /\ queuedWhileDeviceLocked \in BOOLEAN
    /\ oversizedMsg1Decrypted \in BOOLEAN
    /\ oversizedConfirmationAccepted \in BOOLEAN
    /\ unauthCapExceeded \in BOOLEAN
    /\ powerCapExceeded \in BOOLEAN
    /\ powerExecutedWithoutSlot \in BOOLEAN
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
    /\ unauthChannels = 0
    /\ activePowerExecutions = 0
    /\ clientSentWhileBlocked = FALSE
    /\ hostExecutedWhileBlocked = FALSE
    /\ lockPreemptedSession = FALSE
    /\ sleepLeftSessionConnected = FALSE
    /\ pendingControlStale = FALSE
    /\ queuedWhileDeviceLocked = FALSE
    /\ oversizedMsg1Decrypted = FALSE
    /\ oversizedConfirmationAccepted = FALSE
    /\ unauthCapExceeded = FALSE
    /\ powerCapExceeded = FALSE
    /\ powerExecutedWithoutSlot = FALSE
    /\ renderedDesktopFrames = 0
    /\ mediaLanesOpened = 0

ToggleDeviceLock ==
    /\ deviceLocked' = ~deviceLocked
    /\ UNCHANGED <<
        faceIDLockEnabled, appLocked, keychainLocked, clientViewOnly,
        hostViewOnly, accessibilityTrusted, peerRevoked, activeSession,
        displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, unauthChannels, activePowerExecutions,
        clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
        powerExecutedWithoutSlot,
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
        hostPowerCalls, unauthChannels, activePowerExecutions,
        clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
        powerExecutedWithoutSlot,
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
        unauthChannels, activePowerExecutions,
        clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, queuedWhileDeviceLocked,
        oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
        powerExecutedWithoutSlot,
        renderedDesktopFrames, mediaLanesOpened
        >>

ToggleKeychainLock ==
    /\ keychainLocked' = ~keychainLocked
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, clientViewOnly,
        hostViewOnly, accessibilityTrusted, peerRevoked, activeSession,
        displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, unauthChannels, activePowerExecutions,
        clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
        powerExecutedWithoutSlot,
        renderedDesktopFrames, mediaLanesOpened
        >>

ToggleHostViewOnly ==
    /\ hostViewOnly' = ~hostViewOnly
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
        clientViewOnly, accessibilityTrusted, peerRevoked, activeSession,
        displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, unauthChannels, activePowerExecutions,
        clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
        powerExecutedWithoutSlot,
        renderedDesktopFrames, mediaLanesOpened
        >>

ToggleAccessibility ==
    /\ accessibilityTrusted' = ~accessibilityTrusted
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
        clientViewOnly, hostViewOnly, peerRevoked, activeSession,
        displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, unauthChannels, activePowerExecutions,
        clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
        powerExecutedWithoutSlot,
        renderedDesktopFrames, mediaLanesOpened
        >>

RevokePeer ==
    /\ ~peerRevoked
    /\ peerRevoked' = TRUE
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
        clientViewOnly, hostViewOnly, accessibilityTrusted, activeSession,
        displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, unauthChannels, activePowerExecutions,
        clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
        powerExecutedWithoutSlot,
        renderedDesktopFrames, mediaLanesOpened
        >>

AdmitUnauthChannel ==
    /\ unauthChannels < MaxUnauthChannels
    /\ unauthChannels' =
        IF unauthChannels < MaxUnauthChannels
        THEN unauthChannels + 1
        ELSE MaxUnauthChannels
    /\ unauthCapExceeded' = (unauthCapExceeded \/ (unauthChannels >= MaxUnauthChannels))
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
        clientViewOnly, hostViewOnly, accessibilityTrusted, peerRevoked,
        activeSession, displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, activePowerExecutions,
        clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        oversizedMsg1Decrypted, oversizedConfirmationAccepted, powerCapExceeded,
        powerExecutedWithoutSlot,
        renderedDesktopFrames, mediaLanesOpened
        >>

ReleaseUnauthChannel ==
    /\ unauthChannels > activePowerExecutions
    /\ unauthChannels' = unauthChannels - 1
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
        clientViewOnly, hostViewOnly, accessibilityTrusted, peerRevoked,
        activeSession, displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, activePowerExecutions,
        clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
        powerExecutedWithoutSlot,
        renderedDesktopFrames, mediaLanesOpened
        >>

StartPowerHandshake(msg1WithinLimit, confirmWithinLimit) ==
    /\ msg1WithinLimit \in BOOLEAN
    /\ confirmWithinLimit \in BOOLEAN
    /\ unauthChannels > activePowerExecutions
    /\ msg1WithinLimit
    /\ activePowerExecutions < MaxConcurrentPower
    /\ confirmWithinLimit
    /\ activePowerExecutions' =
        IF activePowerExecutions < MaxConcurrentPower
        THEN activePowerExecutions + 1
        ELSE MaxConcurrentPower
    /\ oversizedMsg1Decrypted' = (oversizedMsg1Decrypted \/ ~msg1WithinLimit)
    /\ powerCapExceeded' = (powerCapExceeded \/ (activePowerExecutions >= MaxConcurrentPower))
    /\ oversizedConfirmationAccepted' = (oversizedConfirmationAccepted \/ ~confirmWithinLimit)
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
        clientViewOnly, hostViewOnly, accessibilityTrusted, peerRevoked,
        activeSession, displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, unauthChannels,
        clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        unauthCapExceeded, powerExecutedWithoutSlot, renderedDesktopFrames, mediaLanesOpened
        >>

FinishPowerHandshake ==
    /\ activePowerExecutions > 0
    /\ activePowerExecutions' = activePowerExecutions - 1
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
        clientViewOnly, hostViewOnly, accessibilityTrusted, peerRevoked,
        activeSession, displayHoldActive, pendingControlAction, wireMode, inFlightFrame,
        hostPowerCalls, unauthChannels,
        clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
        powerExecutedWithoutSlot,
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
        hostPowerCalls, unauthChannels, activePowerExecutions,
        hostExecutedWhileBlocked, lockPreemptedSession, sleepLeftSessionConnected,
        pendingControlStale, queuedWhileDeviceLocked,
        oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
        powerExecutedWithoutSlot,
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
               hostPowerCalls, unauthChannels, activePowerExecutions,
               clientSentWhileBlocked, hostExecutedWhileBlocked,
               lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale,
               oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
               powerExecutedWithoutSlot,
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
               activeSession, displayHoldActive, hostPowerCalls, unauthChannels, activePowerExecutions,
               hostExecutedWhileBlocked, lockPreemptedSession, sleepLeftSessionConnected,
               pendingControlStale,
               oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
               powerExecutedWithoutSlot,
               renderedDesktopFrames, mediaLanesOpened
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
        activeSession, displayHoldActive, hostPowerCalls, unauthChannels, activePowerExecutions,
        hostExecutedWhileBlocked, lockPreemptedSession, sleepLeftSessionConnected,
        pendingControlStale, queuedWhileDeviceLocked,
        oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
        powerExecutedWithoutSlot,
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
        hostPowerCalls, unauthChannels, activePowerExecutions,
        clientSentWhileBlocked, hostExecutedWhileBlocked,
        lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
        oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
        powerExecutedWithoutSlot,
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
               hostPowerCalls, unauthChannels, activePowerExecutions,
               clientSentWhileBlocked, hostExecutedWhileBlocked,
               lockPreemptedSession, sleepLeftSessionConnected, pendingControlStale, queuedWhileDeviceLocked,
               oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
               powerExecutedWithoutSlot,
               renderedDesktopFrames, mediaLanesOpened
               >>
       ELSE
           /\ unauthChannels > 0
           /\ activePowerExecutions > 0
           /\ hostPowerCalls < MaxPowerCalls
           /\ hostPowerCalls' = hostPowerCalls + 1
           /\ activePowerExecutions' = IF activePowerExecutions > 0 THEN activePowerExecutions - 1 ELSE 0
           /\ unauthChannels' = IF unauthChannels > 0 THEN unauthChannels - 1 ELSE 0
           /\ powerExecutedWithoutSlot' =
                (powerExecutedWithoutSlot \/ unauthChannels = 0 \/ activePowerExecutions = 0)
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
               pendingControlAction,
               clientSentWhileBlocked,
               pendingControlStale, queuedWhileDeviceLocked,
               oversizedMsg1Decrypted, oversizedConfirmationAccepted, unauthCapExceeded, powerCapExceeded,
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
    \/ AdmitUnauthChannel
    \/ ReleaseUnauthChannel
    \/ \E msg1Ok, confirmOk \in BOOLEAN: StartPowerHandshake(msg1Ok, confirmOk)
    \/ FinishPowerHandshake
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
    /\ ~oversizedMsg1Decrypted
    /\ ~oversizedConfirmationAccepted
    /\ ~unauthCapExceeded
    /\ ~powerCapExceeded
    /\ ~powerExecutedWithoutSlot
    /\ activePowerExecutions <= unauthChannels
    /\ renderedDesktopFrames = 0
    /\ mediaLanesOpened = 0

====
