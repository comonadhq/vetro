---- MODULE WakeOnLANSafety ----
EXTENDS Naturals

CONSTANTS MaxBroadcasts

VARIABLES
    deviceLocked,
    faceIDLockEnabled,
    appLocked,
    keychainLocked,
    isPairing,
    multicastEntitled,
    hasStoredMAC,
    onLocalNetwork,
    hasPrivateLANTarget,
    socketBoundWithTTL1,
    hostAwake,
    wakeState,
    broadcastsSent,
    widgetPowerState,
    appGroupHasMAC,
    storedMacPassword,
    broadcastWhileBlocked,
    reportedReadyWhileAsleepOrBlocked,
    renderedFramesDuringIntent

vars == <<
    deviceLocked, faceIDLockEnabled, appLocked, keychainLocked, isPairing,
    multicastEntitled, hasStoredMAC, onLocalNetwork, hasPrivateLANTarget, socketBoundWithTTL1, hostAwake,
    wakeState, broadcastsSent, widgetPowerState,
    appGroupHasMAC, storedMacPassword,
    broadcastWhileBlocked, reportedReadyWhileAsleepOrBlocked,
    renderedFramesDuringIntent
>>

WakeStates == {"idle", "broadcasting", "probing", "ready", "timedOut", "cancelled"}
WidgetPowerStates == {"asleep", "awake"}

ClientWakeBlocked ==
    deviceLocked
        \/ appLocked
        \/ keychainLocked
        \/ isPairing
        \/ ~multicastEntitled
        \/ ~hasStoredMAC
        \/ ~onLocalNetwork
        \/ ~hasPrivateLANTarget
        \/ ~socketBoundWithTTL1

TypeOK ==
    /\ deviceLocked \in BOOLEAN
    /\ faceIDLockEnabled \in BOOLEAN
    /\ appLocked \in BOOLEAN
    /\ keychainLocked \in BOOLEAN
    /\ isPairing \in BOOLEAN
    /\ multicastEntitled \in BOOLEAN
    /\ hasStoredMAC \in BOOLEAN
    /\ onLocalNetwork \in BOOLEAN
    /\ hasPrivateLANTarget \in BOOLEAN
    /\ socketBoundWithTTL1 \in BOOLEAN
    /\ hostAwake \in BOOLEAN
    /\ wakeState \in WakeStates
    /\ broadcastsSent \in 0..MaxBroadcasts
    /\ widgetPowerState \in WidgetPowerStates
    /\ appGroupHasMAC \in BOOLEAN
    /\ storedMacPassword \in BOOLEAN
    /\ broadcastWhileBlocked \in BOOLEAN
    /\ reportedReadyWhileAsleepOrBlocked \in BOOLEAN
    /\ renderedFramesDuringIntent \in 0..1

Init ==
    /\ deviceLocked \in BOOLEAN
    /\ faceIDLockEnabled \in BOOLEAN
    /\ appLocked = faceIDLockEnabled
    /\ keychainLocked \in BOOLEAN
    /\ isPairing \in BOOLEAN
    /\ multicastEntitled \in BOOLEAN
    /\ hasStoredMAC \in BOOLEAN
    /\ onLocalNetwork \in BOOLEAN
    /\ hasPrivateLANTarget \in BOOLEAN
    /\ socketBoundWithTTL1 \in BOOLEAN
    /\ hostAwake = FALSE
    /\ wakeState = "idle"
    /\ broadcastsSent = 0
    /\ widgetPowerState = "asleep"
    /\ appGroupHasMAC = FALSE
    /\ storedMacPassword = FALSE
    /\ broadcastWhileBlocked = FALSE
    /\ reportedReadyWhileAsleepOrBlocked = FALSE
    /\ renderedFramesDuringIntent = 0

ToggleDeviceLock ==
    /\ deviceLocked' = ~deviceLocked
    /\ wakeState' =
        IF (~deviceLocked) /\ wakeState \in {"broadcasting", "probing"}
        THEN "cancelled"
        ELSE wakeState
    /\ UNCHANGED <<
        faceIDLockEnabled, appLocked, keychainLocked, isPairing,
        multicastEntitled, hasStoredMAC, onLocalNetwork, hasPrivateLANTarget, socketBoundWithTTL1, hostAwake,
        broadcastsSent, widgetPowerState, appGroupHasMAC, storedMacPassword,
        broadcastWhileBlocked, reportedReadyWhileAsleepOrBlocked,
        renderedFramesDuringIntent
        >>

UnlockAppWithFaceID ==
    /\ ~deviceLocked
    /\ appLocked
    /\ appLocked' = FALSE
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, keychainLocked, isPairing,
        multicastEntitled, hasStoredMAC, onLocalNetwork, hasPrivateLANTarget, socketBoundWithTTL1, hostAwake,
        wakeState, broadcastsSent, widgetPowerState, appGroupHasMAC, storedMacPassword,
        broadcastWhileBlocked, reportedReadyWhileAsleepOrBlocked,
        renderedFramesDuringIntent
        >>

LockApp ==
    /\ faceIDLockEnabled
    /\ ~appLocked
    /\ appLocked' = TRUE
    /\ wakeState' =
        IF wakeState \in {"broadcasting", "probing"}
        THEN "cancelled"
        ELSE wakeState
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, keychainLocked, isPairing,
        multicastEntitled, hasStoredMAC, onLocalNetwork, hasPrivateLANTarget, socketBoundWithTTL1, hostAwake,
        broadcastsSent, widgetPowerState, appGroupHasMAC, storedMacPassword,
        broadcastWhileBlocked, reportedReadyWhileAsleepOrBlocked,
        renderedFramesDuringIntent
        >>

ToggleKeychainLock ==
    /\ keychainLocked' = ~keychainLocked
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, isPairing,
        multicastEntitled, hasStoredMAC, onLocalNetwork, hasPrivateLANTarget, socketBoundWithTTL1, hostAwake,
        wakeState, broadcastsSent, widgetPowerState, appGroupHasMAC, storedMacPassword,
        broadcastWhileBlocked, reportedReadyWhileAsleepOrBlocked,
        renderedFramesDuringIntent
        >>

ToggleLocalNetwork ==
    /\ onLocalNetwork' = ~onLocalNetwork
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked, isPairing,
        multicastEntitled, hasStoredMAC, hasPrivateLANTarget, socketBoundWithTTL1, hostAwake,
        wakeState, broadcastsSent, widgetPowerState, appGroupHasMAC, storedMacPassword,
        broadcastWhileBlocked, reportedReadyWhileAsleepOrBlocked,
        renderedFramesDuringIntent
        >>

TogglePrivateLANTarget ==
    /\ hasPrivateLANTarget' = ~hasPrivateLANTarget
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked, isPairing,
        multicastEntitled, hasStoredMAC, onLocalNetwork, socketBoundWithTTL1, hostAwake,
        wakeState, broadcastsSent, widgetPowerState, appGroupHasMAC, storedMacPassword,
        broadcastWhileBlocked, reportedReadyWhileAsleepOrBlocked,
        renderedFramesDuringIntent
        >>

ToggleSocketBinding ==
    /\ socketBoundWithTTL1' = ~socketBoundWithTTL1
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked, isPairing,
        multicastEntitled, hasStoredMAC, onLocalNetwork, hasPrivateLANTarget, hostAwake,
        wakeState, broadcastsSent, widgetPowerState, appGroupHasMAC, storedMacPassword,
        broadcastWhileBlocked, reportedReadyWhileAsleepOrBlocked,
        renderedFramesDuringIntent
        >>

TogglePairing ==
    /\ isPairing' = ~isPairing
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked,
        multicastEntitled, hasStoredMAC, onLocalNetwork, hasPrivateLANTarget, socketBoundWithTTL1, hostAwake,
        wakeState, broadcastsSent, widgetPowerState, appGroupHasMAC, storedMacPassword,
        broadcastWhileBlocked, reportedReadyWhileAsleepOrBlocked,
        renderedFramesDuringIntent
        >>

HostWakesAfterBroadcast ==
    /\ broadcastsSent > 0
    /\ ~hostAwake
    /\ hostAwake' = TRUE
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked, isPairing,
        multicastEntitled, hasStoredMAC, onLocalNetwork, hasPrivateLANTarget, socketBoundWithTTL1,
        wakeState, broadcastsSent, widgetPowerState, appGroupHasMAC, storedMacPassword,
        broadcastWhileBlocked, reportedReadyWhileAsleepOrBlocked,
        renderedFramesDuringIntent
        >>

RunWakeIntent ==
    /\ wakeState \in {"idle", "ready", "timedOut", "cancelled"}
    /\ broadcastsSent < MaxBroadcasts
    /\ ~deviceLocked
    /\ ~appLocked
    /\ ~keychainLocked
    /\ ~isPairing
    /\ multicastEntitled
    /\ hasStoredMAC
    /\ onLocalNetwork
    /\ hasPrivateLANTarget
    /\ socketBoundWithTTL1
    /\ broadcastsSent' = broadcastsSent + 1
    /\ wakeState' = "probing"
    /\ broadcastWhileBlocked' = (broadcastWhileBlocked \/ ClientWakeBlocked)
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked, isPairing,
        multicastEntitled, hasStoredMAC, onLocalNetwork, hasPrivateLANTarget, socketBoundWithTTL1, hostAwake,
        widgetPowerState, appGroupHasMAC, storedMacPassword,
        reportedReadyWhileAsleepOrBlocked, renderedFramesDuringIntent
        >>

SendMagicPacket ==
    /\ wakeState = "broadcasting"
    /\ broadcastsSent < MaxBroadcasts
    /\ ~deviceLocked
    /\ ~appLocked
    /\ ~keychainLocked
    /\ ~isPairing
    /\ multicastEntitled
    /\ hasStoredMAC
    /\ onLocalNetwork
    /\ hasPrivateLANTarget
    /\ socketBoundWithTTL1
    /\ broadcastsSent' = broadcastsSent + 1
    /\ wakeState' = "probing"
    /\ broadcastWhileBlocked' = (broadcastWhileBlocked \/ ClientWakeBlocked)
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked, isPairing,
        multicastEntitled, hasStoredMAC, onLocalNetwork, hasPrivateLANTarget, socketBoundWithTTL1, hostAwake,
        widgetPowerState, appGroupHasMAC, storedMacPassword,
        reportedReadyWhileAsleepOrBlocked, renderedFramesDuringIntent
        >>

ProbeHostReadiness ==
    /\ wakeState = "probing"
    /\ ~deviceLocked
    /\ ~appLocked
    /\ ~keychainLocked
    /\ ~isPairing
    /\ IF hostAwake
       THEN
           /\ wakeState' = "ready"
           /\ widgetPowerState' = "awake"
           /\ reportedReadyWhileAsleepOrBlocked' =
                (reportedReadyWhileAsleepOrBlocked \/ ~hostAwake \/ deviceLocked \/ appLocked \/ keychainLocked \/ isPairing)
           /\ UNCHANGED <<
               deviceLocked, faceIDLockEnabled, appLocked, keychainLocked, isPairing,
               multicastEntitled, hasStoredMAC, onLocalNetwork, hasPrivateLANTarget, socketBoundWithTTL1, hostAwake,
               broadcastsSent, appGroupHasMAC, storedMacPassword,
               broadcastWhileBlocked, renderedFramesDuringIntent
               >>
       ELSE
           /\ wakeState' = IF broadcastsSent < MaxBroadcasts THEN "broadcasting" ELSE "timedOut"
           /\ UNCHANGED <<
               deviceLocked, faceIDLockEnabled, appLocked, keychainLocked, isPairing,
               multicastEntitled, hasStoredMAC, onLocalNetwork, hasPrivateLANTarget, socketBoundWithTTL1, hostAwake,
               broadcastsSent, widgetPowerState, appGroupHasMAC, storedMacPassword,
               broadcastWhileBlocked, reportedReadyWhileAsleepOrBlocked,
               renderedFramesDuringIntent
               >>

CancelWake ==
    /\ wakeState \in {"broadcasting", "probing"}
    /\ wakeState' = "cancelled"
    /\ UNCHANGED <<
        deviceLocked, faceIDLockEnabled, appLocked, keychainLocked, isPairing,
        multicastEntitled, hasStoredMAC, onLocalNetwork, hasPrivateLANTarget, socketBoundWithTTL1, hostAwake,
        broadcastsSent, widgetPowerState, appGroupHasMAC, storedMacPassword,
        broadcastWhileBlocked, reportedReadyWhileAsleepOrBlocked,
        renderedFramesDuringIntent
        >>

Next ==
    \/ ToggleDeviceLock
    \/ UnlockAppWithFaceID
    \/ LockApp
    \/ ToggleKeychainLock
    \/ ToggleLocalNetwork
    \/ TogglePrivateLANTarget
    \/ ToggleSocketBinding
    \/ TogglePairing
    \/ HostWakesAfterBroadcast
    \/ RunWakeIntent
    \/ SendMagicPacket
    \/ ProbeHostReadiness
    \/ CancelWake

Spec == Init /\ [][Next]_vars

NoBroadcastWhenBlocked ==
    /\ ~broadcastWhileBlocked
    /\ ~reportedReadyWhileAsleepOrBlocked
    /\ ~(deviceLocked /\ wakeState \in {"broadcasting", "probing"})
    /\ ~(appLocked /\ wakeState \in {"broadcasting", "probing"})
    /\ ~appGroupHasMAC
    /\ ~storedMacPassword
    /\ renderedFramesDuringIntent = 0

====
