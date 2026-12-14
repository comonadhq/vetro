---- MODULE HostLiveAccessibilityRevocation ----
EXTENDS Naturals, FiniteSets

Surfaces == {"care", "power", "fileDrop", "clipboardPush", "virtualDisplay"}
MaxEpoch == 2

VARIABLES
    hosting,
    hostingEpoch,
    observerEpoch,
    sessionPhase,
    accessibilityTrusted,
    forcedViewOnly,
    viewOnly,
    gatesArmed,
    pendingWelcome,
    pendingEnableInput,
    pendingAction,
    pendingOSNotificationEpoch,
    executedWithoutTrust,
    welcomedWithInputWhileUntrusted,
    welcomedWithInputInViewOnly,
    enabledInputWhileUntrusted

vars == <<
    hosting,
    hostingEpoch,
    observerEpoch,
    sessionPhase,
    accessibilityTrusted,
    forcedViewOnly,
    viewOnly,
    gatesArmed,
    pendingWelcome,
    pendingEnableInput,
    pendingAction,
    pendingOSNotificationEpoch,
    executedWithoutTrust,
    welcomedWithInputWhileUntrusted,
    welcomedWithInputInViewOnly,
    enabledInputWhileUntrusted
>>

Init ==
    /\ hosting = FALSE
    /\ hostingEpoch = 0
    /\ observerEpoch = 0
    /\ sessionPhase = "none"
    /\ accessibilityTrusted \in BOOLEAN
    /\ forcedViewOnly = FALSE
    /\ viewOnly = FALSE
    /\ gatesArmed = FALSE
    /\ pendingWelcome = "none"
    /\ pendingEnableInput = FALSE
    /\ pendingAction = "none"
    /\ pendingOSNotificationEpoch = 0
    /\ executedWithoutTrust = FALSE
    /\ welcomedWithInputWhileUntrusted = FALSE
    /\ welcomedWithInputInViewOnly = FALSE
    /\ enabledInputWhileUntrusted = FALSE

StartHosting ==
    /\ ~hosting
    /\ hostingEpoch < MaxEpoch
    /\ hosting' = TRUE
    /\ hostingEpoch' = hostingEpoch + 1
    /\ observerEpoch' = hostingEpoch + 1
    /\ forcedViewOnly' = ~accessibilityTrusted
    /\ viewOnly' = IF accessibilityTrusted THEN viewOnly ELSE TRUE
    /\ gatesArmed' = FALSE
    /\ UNCHANGED <<
        sessionPhase,
        accessibilityTrusted,
        pendingWelcome,
        pendingEnableInput,
        pendingAction,
        pendingOSNotificationEpoch,
        executedWithoutTrust,
        welcomedWithInputWhileUntrusted,
        welcomedWithInputInViewOnly,
        enabledInputWhileUntrusted
       >>

StopHosting ==
    /\ hosting
    /\ hosting' = FALSE
    /\ observerEpoch' = 0
    /\ sessionPhase' = "none"
    /\ gatesArmed' = FALSE
    /\ pendingWelcome' = "none"
    /\ pendingEnableInput' = FALSE
    /\ pendingAction' = "none"
    /\ UNCHANGED <<
        hostingEpoch,
        accessibilityTrusted,
        forcedViewOnly,
        viewOnly,
        pendingOSNotificationEpoch,
        executedWithoutTrust,
        welcomedWithInputWhileUntrusted,
        welcomedWithInputInViewOnly,
        enabledInputWhileUntrusted
       >>

ConnectSession ==
    /\ hosting
    /\ sessionPhase = "none"
    /\ sessionPhase' = "connected"
    /\ gatesArmed' = FALSE
    /\ pendingWelcome' = "none"
    /\ pendingAction' = "none"
    /\ UNCHANGED <<
        hosting,
        hostingEpoch,
        observerEpoch,
        accessibilityTrusted,
        forcedViewOnly,
        viewOnly,
        pendingEnableInput,
        pendingOSNotificationEpoch,
        executedWithoutTrust,
        welcomedWithInputWhileUntrusted,
        welcomedWithInputInViewOnly,
        enabledInputWhileUntrusted
       >>

BeginHello ==
    /\ hosting
    /\ sessionPhase = "connected"
    /\ pendingWelcome = "none"
    /\ IF ~forcedViewOnly /\ ~accessibilityTrusted
       THEN /\ forcedViewOnly' = TRUE
            /\ viewOnly' = TRUE
            /\ gatesArmed' = FALSE
            /\ pendingWelcome' = "disabled"
            /\ pendingEnableInput' = FALSE
            /\ UNCHANGED <<
                hosting,
                hostingEpoch,
                observerEpoch,
                sessionPhase,
                accessibilityTrusted,
                pendingAction,
                pendingOSNotificationEpoch,
                executedWithoutTrust,
                welcomedWithInputWhileUntrusted,
                welcomedWithInputInViewOnly,
                enabledInputWhileUntrusted
               >>
       ELSE /\ pendingWelcome' = IF ~viewOnly /\ ~forcedViewOnly THEN "enabled" ELSE "disabled"
            /\ UNCHANGED <<
                hosting,
                hostingEpoch,
                observerEpoch,
                sessionPhase,
                accessibilityTrusted,
                forcedViewOnly,
                viewOnly,
                gatesArmed,
                pendingEnableInput,
                pendingAction,
                pendingOSNotificationEpoch,
                executedWithoutTrust,
                welcomedWithInputWhileUntrusted,
                welcomedWithInputInViewOnly,
                enabledInputWhileUntrusted
               >>

SendWelcome ==
    /\ hosting
    /\ sessionPhase = "connected"
    /\ pendingWelcome # "none"
    /\ sessionPhase' = "welcomed"
    /\ pendingWelcome' = "none"
    /\ IF pendingWelcome = "enabled" /\ ~accessibilityTrusted
       THEN /\ forcedViewOnly' = TRUE
            /\ viewOnly' = TRUE
            /\ gatesArmed' = FALSE
            /\ pendingEnableInput' = FALSE
            /\ UNCHANGED <<
                hosting,
                hostingEpoch,
                observerEpoch,
                accessibilityTrusted,
                pendingAction,
                pendingOSNotificationEpoch,
                executedWithoutTrust,
                welcomedWithInputWhileUntrusted,
                welcomedWithInputInViewOnly,
                enabledInputWhileUntrusted
               >>
       ELSE LET sentEnabled == pendingWelcome = "enabled" /\ ~viewOnly /\ ~forcedViewOnly
            IN  /\ gatesArmed' = sentEnabled
                /\ welcomedWithInputWhileUntrusted' =
                    (welcomedWithInputWhileUntrusted \/ (sentEnabled /\ ~accessibilityTrusted))
                /\ welcomedWithInputInViewOnly' =
                    (welcomedWithInputInViewOnly \/ (sentEnabled /\ (viewOnly \/ forcedViewOnly)))
                /\ UNCHANGED <<
                    hosting,
                    hostingEpoch,
                    observerEpoch,
                    accessibilityTrusted,
                    forcedViewOnly,
                    viewOnly,
                    pendingEnableInput,
                    pendingAction,
                    pendingOSNotificationEpoch,
                    executedWithoutTrust,
                    enabledInputWhileUntrusted
                   >>

FailWelcomeSend ==
    /\ hosting
    /\ sessionPhase = "connected"
    /\ pendingWelcome # "none"
    /\ sessionPhase' = "none"
    /\ gatesArmed' = FALSE
    /\ pendingWelcome' = "none"
    /\ pendingAction' = "none"
    /\ UNCHANGED <<
        hosting,
        hostingEpoch,
        observerEpoch,
        accessibilityTrusted,
        forcedViewOnly,
        viewOnly,
        pendingEnableInput,
        pendingOSNotificationEpoch,
        executedWithoutTrust,
        welcomedWithInputWhileUntrusted,
        welcomedWithInputInViewOnly,
        enabledInputWhileUntrusted
       >>

RevokeAccessibilityOS ==
    /\ accessibilityTrusted
    /\ accessibilityTrusted' = FALSE
    /\ pendingOSNotificationEpoch' = IF observerEpoch > 0 THEN observerEpoch ELSE pendingOSNotificationEpoch
    /\ UNCHANGED <<
        hosting,
        hostingEpoch,
        observerEpoch,
        sessionPhase,
        forcedViewOnly,
        viewOnly,
        gatesArmed,
        pendingWelcome,
        pendingEnableInput,
        pendingAction,
        executedWithoutTrust,
        welcomedWithInputWhileUntrusted,
        welcomedWithInputInViewOnly,
        enabledInputWhileUntrusted
       >>

GrantAccessibilityOS ==
    /\ ~accessibilityTrusted
    /\ accessibilityTrusted' = TRUE
    /\ pendingOSNotificationEpoch' = IF observerEpoch > 0 THEN observerEpoch ELSE pendingOSNotificationEpoch
    /\ UNCHANGED <<
        hosting,
        hostingEpoch,
        observerEpoch,
        sessionPhase,
        forcedViewOnly,
        viewOnly,
        gatesArmed,
        pendingWelcome,
        pendingEnableInput,
        pendingAction,
        executedWithoutTrust,
        welcomedWithInputWhileUntrusted,
        welcomedWithInputInViewOnly,
        enabledInputWhileUntrusted
       >>

ObserveAccessibilityNotification ==
    /\ pendingOSNotificationEpoch > 0
    /\ pendingOSNotificationEpoch' = 0
    /\ IF ~hosting \/ pendingOSNotificationEpoch # hostingEpoch
       THEN UNCHANGED <<
            hosting,
            hostingEpoch,
            observerEpoch,
            sessionPhase,
            accessibilityTrusted,
            forcedViewOnly,
            viewOnly,
            gatesArmed,
            pendingWelcome,
            pendingEnableInput,
            pendingAction,
            executedWithoutTrust,
            welcomedWithInputWhileUntrusted,
            welcomedWithInputInViewOnly,
            enabledInputWhileUntrusted
           >>
       ELSE IF accessibilityTrusted
       THEN /\ forcedViewOnly' = FALSE
            /\ UNCHANGED <<
                hosting,
                hostingEpoch,
                observerEpoch,
                sessionPhase,
                accessibilityTrusted,
                viewOnly,
                gatesArmed,
                pendingWelcome,
                pendingEnableInput,
                pendingAction,
                executedWithoutTrust,
                welcomedWithInputWhileUntrusted,
                welcomedWithInputInViewOnly,
                enabledInputWhileUntrusted
               >>
       ELSE /\ forcedViewOnly' = TRUE
            /\ viewOnly' = TRUE
            /\ gatesArmed' = FALSE
            /\ pendingEnableInput' = FALSE
            /\ UNCHANGED <<
                hosting,
                hostingEpoch,
                observerEpoch,
                sessionPhase,
                accessibilityTrusted,
                pendingWelcome,
                pendingAction,
                executedWithoutTrust,
                welcomedWithInputWhileUntrusted,
                welcomedWithInputInViewOnly,
                enabledInputWhileUntrusted
               >>

BeginEnableInput ==
    /\ hosting
    /\ viewOnly
    /\ ~forcedViewOnly
    /\ ~pendingEnableInput
    /\ IF ~accessibilityTrusted
       THEN /\ forcedViewOnly' = TRUE
            /\ viewOnly' = TRUE
            /\ gatesArmed' = FALSE
            /\ UNCHANGED <<
                hosting,
                hostingEpoch,
                observerEpoch,
                sessionPhase,
                accessibilityTrusted,
                pendingWelcome,
                pendingEnableInput,
                pendingAction,
                pendingOSNotificationEpoch,
                executedWithoutTrust,
                welcomedWithInputWhileUntrusted,
                welcomedWithInputInViewOnly,
                enabledInputWhileUntrusted
               >>
       ELSE /\ pendingEnableInput' = TRUE
            /\ UNCHANGED <<
                hosting,
                hostingEpoch,
                observerEpoch,
                sessionPhase,
                accessibilityTrusted,
                forcedViewOnly,
                viewOnly,
                gatesArmed,
                pendingWelcome,
                pendingAction,
                pendingOSNotificationEpoch,
                executedWithoutTrust,
                welcomedWithInputWhileUntrusted,
                welcomedWithInputInViewOnly,
                enabledInputWhileUntrusted
               >>

ExecuteEnableInput ==
    /\ hosting
    /\ pendingEnableInput
    /\ pendingEnableInput' = FALSE
    /\ IF forcedViewOnly \/ ~accessibilityTrusted
       THEN /\ forcedViewOnly' = TRUE
            /\ viewOnly' = TRUE
            /\ gatesArmed' = FALSE
            /\ UNCHANGED <<
                hosting,
                hostingEpoch,
                observerEpoch,
                sessionPhase,
                accessibilityTrusted,
                pendingWelcome,
                pendingAction,
                pendingOSNotificationEpoch,
                executedWithoutTrust,
                welcomedWithInputWhileUntrusted,
                welcomedWithInputInViewOnly,
                enabledInputWhileUntrusted
               >>
       ELSE /\ viewOnly' = FALSE
            /\ gatesArmed' = (sessionPhase = "welcomed")
            /\ enabledInputWhileUntrusted' = (enabledInputWhileUntrusted \/ ~accessibilityTrusted)
            /\ UNCHANGED <<
                hosting,
                hostingEpoch,
                observerEpoch,
                sessionPhase,
                accessibilityTrusted,
                forcedViewOnly,
                pendingWelcome,
                pendingAction,
                pendingOSNotificationEpoch,
                executedWithoutTrust,
                welcomedWithInputWhileUntrusted,
                welcomedWithInputInViewOnly
               >>

ToggleViewOnlyOn ==
    /\ hosting
    /\ ~viewOnly
    /\ viewOnly' = TRUE
    /\ gatesArmed' = FALSE
    /\ pendingEnableInput' = FALSE
    /\ UNCHANGED <<
        hosting,
        hostingEpoch,
        observerEpoch,
        sessionPhase,
        accessibilityTrusted,
        forcedViewOnly,
        pendingWelcome,
        pendingAction,
        pendingOSNotificationEpoch,
        executedWithoutTrust,
        welcomedWithInputWhileUntrusted,
        welcomedWithInputInViewOnly,
        enabledInputWhileUntrusted
       >>

BeginPrivilegedAction(surface) ==
    /\ surface \in Surfaces
    /\ hosting
    /\ sessionPhase = "welcomed"
    /\ pendingAction = "none"
    /\ IF viewOnly \/ forcedViewOnly
       THEN UNCHANGED vars
       ELSE IF ~accessibilityTrusted
       THEN /\ forcedViewOnly' = TRUE
            /\ viewOnly' = TRUE
            /\ gatesArmed' = FALSE
            /\ pendingEnableInput' = FALSE
            /\ UNCHANGED <<
                hosting,
                hostingEpoch,
                observerEpoch,
                sessionPhase,
                accessibilityTrusted,
                pendingWelcome,
                pendingAction,
                pendingOSNotificationEpoch,
                executedWithoutTrust,
                welcomedWithInputWhileUntrusted,
                welcomedWithInputInViewOnly,
                enabledInputWhileUntrusted
               >>
       ELSE /\ pendingAction' = surface
            /\ UNCHANGED <<
                hosting,
                hostingEpoch,
                observerEpoch,
                sessionPhase,
                accessibilityTrusted,
                forcedViewOnly,
                viewOnly,
                gatesArmed,
                pendingWelcome,
                pendingEnableInput,
                pendingOSNotificationEpoch,
                executedWithoutTrust,
                welcomedWithInputWhileUntrusted,
                welcomedWithInputInViewOnly,
                enabledInputWhileUntrusted
               >>

ExecutePrivilegedAction ==
    /\ hosting
    /\ sessionPhase = "welcomed"
    /\ pendingAction # "none"
    /\ pendingAction' = "none"
    /\ IF viewOnly \/ forcedViewOnly \/ ~gatesArmed \/ ~accessibilityTrusted
       THEN /\ forcedViewOnly' = IF ~accessibilityTrusted THEN TRUE ELSE forcedViewOnly
            /\ viewOnly' = IF ~accessibilityTrusted THEN TRUE ELSE viewOnly
            /\ gatesArmed' = FALSE
            /\ pendingEnableInput' = IF ~accessibilityTrusted THEN FALSE ELSE pendingEnableInput
            /\ UNCHANGED <<
                hosting,
                hostingEpoch,
                observerEpoch,
                sessionPhase,
                accessibilityTrusted,
                pendingWelcome,
                pendingOSNotificationEpoch,
                executedWithoutTrust,
                welcomedWithInputWhileUntrusted,
                welcomedWithInputInViewOnly,
                enabledInputWhileUntrusted
               >>
       ELSE /\ executedWithoutTrust' = (executedWithoutTrust \/ ~accessibilityTrusted)
            /\ UNCHANGED <<
                hosting,
                hostingEpoch,
                observerEpoch,
                sessionPhase,
                accessibilityTrusted,
                forcedViewOnly,
                viewOnly,
                gatesArmed,
                pendingWelcome,
                pendingEnableInput,
                pendingOSNotificationEpoch,
                welcomedWithInputWhileUntrusted,
                welcomedWithInputInViewOnly,
                enabledInputWhileUntrusted
               >>

DisconnectSession ==
    /\ sessionPhase # "none"
    /\ sessionPhase' = "none"
    /\ gatesArmed' = FALSE
    /\ pendingWelcome' = "none"
    /\ pendingAction' = "none"
    /\ UNCHANGED <<
        hosting,
        hostingEpoch,
        observerEpoch,
        accessibilityTrusted,
        forcedViewOnly,
        viewOnly,
        pendingEnableInput,
        pendingOSNotificationEpoch,
        executedWithoutTrust,
        welcomedWithInputWhileUntrusted,
        welcomedWithInputInViewOnly,
        enabledInputWhileUntrusted
       >>

Next ==
    \/ StartHosting
    \/ StopHosting
    \/ ConnectSession
    \/ BeginHello
    \/ SendWelcome
    \/ FailWelcomeSend
    \/ RevokeAccessibilityOS
    \/ GrantAccessibilityOS
    \/ ObserveAccessibilityNotification
    \/ BeginEnableInput
    \/ ExecuteEnableInput
    \/ ToggleViewOnlyOn
    \/ \E s \in Surfaces : BeginPrivilegedAction(s)
    \/ ExecutePrivilegedAction
    \/ DisconnectSession
    \/ UNCHANGED vars

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ hosting \in BOOLEAN
    /\ hostingEpoch \in 0..MaxEpoch
    /\ observerEpoch \in 0..MaxEpoch
    /\ sessionPhase \in {"none", "connected", "welcomed"}
    /\ accessibilityTrusted \in BOOLEAN
    /\ forcedViewOnly \in BOOLEAN
    /\ viewOnly \in BOOLEAN
    /\ gatesArmed \in BOOLEAN
    /\ pendingWelcome \in {"none", "enabled", "disabled"}
    /\ pendingEnableInput \in BOOLEAN
    /\ pendingAction \in Surfaces \cup {"none"}
    /\ pendingOSNotificationEpoch \in 0..MaxEpoch
    /\ executedWithoutTrust \in BOOLEAN
    /\ welcomedWithInputWhileUntrusted \in BOOLEAN
    /\ welcomedWithInputInViewOnly \in BOOLEAN
    /\ enabledInputWhileUntrusted \in BOOLEAN

NoPrivilegedActionWithoutTrust ==
    ~executedWithoutTrust

NoWelcomeWithInputWithoutTrust ==
    ~welcomedWithInputWhileUntrusted

NoWelcomeWithInputInViewOnly ==
    ~welcomedWithInputInViewOnly

NoEnableInputWithoutTrust ==
    ~enabledInputWhileUntrusted

ForcedViewOnlyDisablesAndDisarms ==
    forcedViewOnly => (viewOnly /\ ~gatesArmed)

ViewOnlyDisarmsGates ==
    viewOnly => ~gatesArmed

NoArmedGatesWithoutWelcomedSession ==
    gatesArmed => (hosting /\ sessionPhase = "welcomed")
====
