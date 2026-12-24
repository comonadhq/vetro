---- MODULE HostInputSafety ----
EXTENDS Naturals, FiniteSets

Keys == {"k1", "k2"}
Buttons == {"left", "right"}

VARIABLES
    hosting,
    sessionActive,
    accessibilityTrusted,
    forcedViewOnly,
    inputEnabled,
    screenLocked,
    secureEventInput,
    heldKeys,
    heldButtons,
    osHeldInputs,
    pendingReleases,
    pendingInput,
    sharingBadgeVisible,
    injectedWhileBlocked,
    pendingPress

inputVars == <<
    hosting,
    sessionActive,
    accessibilityTrusted,
    forcedViewOnly,
    inputEnabled,
    screenLocked,
    secureEventInput,
    heldKeys,
    heldButtons,
    osHeldInputs,
    pendingReleases,
    pendingInput,
    sharingBadgeVisible,
    injectedWhileBlocked
>>

vars == <<inputVars, pendingPress>>

CanInjectInput ==
    sessionActive /\ inputEnabled /\ ~forcedViewOnly /\ accessibilityTrusted /\ ~screenLocked /\ ~secureEventInput

Init ==
    /\ hosting = FALSE
    /\ sessionActive = FALSE
    /\ accessibilityTrusted \in BOOLEAN
    /\ forcedViewOnly = FALSE
    /\ inputEnabled = TRUE
    /\ screenLocked \in BOOLEAN
    /\ secureEventInput \in BOOLEAN
    /\ heldKeys = {}
    /\ heldButtons = {}
    /\ osHeldInputs = FALSE
    /\ pendingReleases = FALSE
    /\ pendingInput = FALSE
    /\ sharingBadgeVisible = FALSE
    /\ injectedWhileBlocked = FALSE
    /\ pendingPress = FALSE

StartHosting ==
    /\ ~hosting
    /\ hosting' = TRUE
    /\ forcedViewOnly' = ~accessibilityTrusted
    /\ inputEnabled' = IF accessibilityTrusted THEN TRUE ELSE FALSE
    /\ osHeldInputs' = IF accessibilityTrusted THEN FALSE ELSE osHeldInputs
    /\ pendingReleases' = IF accessibilityTrusted THEN FALSE ELSE pendingReleases
    /\ UNCHANGED <<sessionActive, accessibilityTrusted, screenLocked, secureEventInput, heldKeys, heldButtons, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

ConnectSession ==
    /\ hosting
    /\ ~sessionActive
    /\ sessionActive' = TRUE
    /\ sharingBadgeVisible' = TRUE
    /\ UNCHANGED <<hosting, accessibilityTrusted, forcedViewOnly, inputEnabled, screenLocked, secureEventInput, heldKeys, heldButtons, osHeldInputs, pendingReleases, pendingInput, injectedWhileBlocked>>

EnqueueClientInput ==
    /\ sessionActive
    /\ ~pendingInput
    /\ pendingInput' = TRUE
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, screenLocked, secureEventInput, heldKeys, heldButtons, osHeldInputs, pendingReleases, sharingBadgeVisible, injectedWhileBlocked>>

ProcessKeyPress(k) ==
    /\ k \in Keys
    /\ pendingInput
    /\ pendingInput' = FALSE
    /\ IF sessionActive /\ inputEnabled /\ ~forcedViewOnly /\ accessibilityTrusted /\ ~screenLocked /\ ~secureEventInput
       THEN /\ heldKeys' = heldKeys \cup {k}
            /\ osHeldInputs' = TRUE
            /\ pendingReleases' = FALSE
            /\ injectedWhileBlocked' = (injectedWhileBlocked \/ ~CanInjectInput)
            /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, screenLocked, secureEventInput, heldButtons, sharingBadgeVisible>>
       ELSE IF sessionActive /\ inputEnabled /\ ~forcedViewOnly /\ ~accessibilityTrusted
       THEN /\ forcedViewOnly' = TRUE
            /\ inputEnabled' = FALSE
            /\ pendingReleases' = (pendingReleases \/ heldKeys # {} \/ heldButtons # {})
            /\ heldKeys' = {}
            /\ heldButtons' = {}
            /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, screenLocked, secureEventInput, osHeldInputs, sharingBadgeVisible, injectedWhileBlocked>>
       ELSE IF sessionActive /\ inputEnabled /\ ~forcedViewOnly /\ accessibilityTrusted /\ (screenLocked \/ secureEventInput)
       THEN /\ heldKeys' = {}
            /\ heldButtons' = {}
            /\ osHeldInputs' = FALSE
            /\ pendingReleases' = FALSE
            /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, screenLocked, secureEventInput, sharingBadgeVisible, injectedWhileBlocked>>
       ELSE UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, screenLocked, secureEventInput, heldKeys, heldButtons, osHeldInputs, pendingReleases, sharingBadgeVisible, injectedWhileBlocked>>

ReleaseKey(k) ==
    /\ k \in heldKeys
    /\ CanInjectInput
    /\ heldKeys' = heldKeys \ {k}
    /\ osHeldInputs' = (heldKeys' # {} \/ heldButtons # {})
    /\ pendingReleases' = FALSE
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, screenLocked, secureEventInput, heldButtons, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

PressButton(b) ==
    /\ b \in Buttons
    /\ CanInjectInput
    /\ heldButtons' = heldButtons \cup {b}
    /\ osHeldInputs' = TRUE
    /\ pendingReleases' = FALSE
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, screenLocked, secureEventInput, heldKeys, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

ReleaseButton(b) ==
    /\ b \in heldButtons
    /\ CanInjectInput
    /\ heldButtons' = heldButtons \ {b}
    /\ osHeldInputs' = (heldKeys # {} \/ heldButtons' # {})
    /\ pendingReleases' = FALSE
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, screenLocked, secureEventInput, heldKeys, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

ToggleViewOnlyOn ==
    /\ hosting
    /\ inputEnabled
    /\ inputEnabled' = FALSE
    /\ osHeldInputs' = IF accessibilityTrusted THEN FALSE ELSE osHeldInputs
    /\ pendingReleases' = IF accessibilityTrusted THEN FALSE ELSE (pendingReleases \/ heldKeys # {} \/ heldButtons # {})
    /\ heldKeys' = {}
    /\ heldButtons' = {}
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, screenLocked, secureEventInput, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

ToggleViewOnlyOff ==
    /\ hosting
    /\ ~inputEnabled
    /\ ~forcedViewOnly
    /\ accessibilityTrusted
    /\ inputEnabled' = TRUE
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, screenLocked, secureEventInput, heldKeys, heldButtons, osHeldInputs, pendingReleases, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

LockScreen ==
    /\ ~screenLocked
    /\ screenLocked' = TRUE
    /\ osHeldInputs' = IF accessibilityTrusted THEN FALSE ELSE osHeldInputs
    /\ pendingReleases' = IF accessibilityTrusted THEN FALSE ELSE (pendingReleases \/ heldKeys # {} \/ heldButtons # {})
    /\ heldKeys' = {}
    /\ heldButtons' = {}
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, secureEventInput, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

UnlockScreen ==
    /\ screenLocked
    /\ screenLocked' = FALSE
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, secureEventInput, heldKeys, heldButtons, osHeldInputs, pendingReleases, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

EnableSecureEventInput ==
    /\ ~secureEventInput
    /\ secureEventInput' = TRUE
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, screenLocked, heldKeys, heldButtons, osHeldInputs, pendingReleases, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

DisableSecureEventInput ==
    /\ secureEventInput
    /\ secureEventInput' = FALSE
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, screenLocked, heldKeys, heldButtons, osHeldInputs, pendingReleases, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

RevokeAccessibilityOS ==
    /\ accessibilityTrusted
    /\ accessibilityTrusted' = FALSE
    /\ UNCHANGED <<hosting, sessionActive, forcedViewOnly, inputEnabled, screenLocked, secureEventInput, heldKeys, heldButtons, osHeldInputs, pendingReleases, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

GrantAccessibilityOS ==
    /\ ~accessibilityTrusted
    /\ accessibilityTrusted' = TRUE
    /\ UNCHANGED <<hosting, sessionActive, forcedViewOnly, inputEnabled, screenLocked, secureEventInput, heldKeys, heldButtons, osHeldInputs, pendingReleases, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

RecheckPermissions ==
    /\ hosting
    /\ IF accessibilityTrusted
       THEN /\ forcedViewOnly' = FALSE
            /\ osHeldInputs' = (heldKeys # {} \/ heldButtons # {})
            /\ pendingReleases' = FALSE
            /\ UNCHANGED <<inputEnabled, heldKeys, heldButtons>>
       ELSE /\ forcedViewOnly' = TRUE
            /\ inputEnabled' = FALSE
            /\ pendingReleases' = (pendingReleases \/ heldKeys # {} \/ heldButtons # {})
            /\ heldKeys' = {}
            /\ heldButtons' = {}
            /\ UNCHANGED <<osHeldInputs>>
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, screenLocked, secureEventInput, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

DisconnectSession ==
    /\ sessionActive
    /\ sessionActive' = FALSE
    /\ sharingBadgeVisible' = FALSE
    /\ pendingInput' = FALSE
    /\ osHeldInputs' = IF accessibilityTrusted THEN FALSE ELSE osHeldInputs
    /\ pendingReleases' = IF accessibilityTrusted THEN FALSE ELSE (pendingReleases \/ heldKeys # {} \/ heldButtons # {})
    /\ heldKeys' = {}
    /\ heldButtons' = {}
    /\ UNCHANGED <<hosting, accessibilityTrusted, forcedViewOnly, inputEnabled, screenLocked, secureEventInput, injectedWhileBlocked>>

RevokeActivePeer ==
    /\ sessionActive
    /\ sessionActive' = FALSE
    /\ sharingBadgeVisible' = FALSE
    /\ pendingInput' = FALSE
    /\ osHeldInputs' = IF accessibilityTrusted THEN FALSE ELSE osHeldInputs
    /\ pendingReleases' = IF accessibilityTrusted THEN FALSE ELSE (pendingReleases \/ heldKeys # {} \/ heldButtons # {})
    /\ heldKeys' = {}
    /\ heldButtons' = {}
    /\ UNCHANGED <<hosting, accessibilityTrusted, forcedViewOnly, inputEnabled, screenLocked, secureEventInput, injectedWhileBlocked>>

StopHosting ==
    /\ hosting
    /\ hosting' = FALSE
    /\ sessionActive' = FALSE
    /\ sharingBadgeVisible' = FALSE
    /\ pendingInput' = FALSE
    /\ osHeldInputs' = IF accessibilityTrusted THEN FALSE ELSE osHeldInputs
    /\ pendingReleases' = IF accessibilityTrusted THEN FALSE ELSE (pendingReleases \/ heldKeys # {} \/ heldButtons # {})
    /\ heldKeys' = {}
    /\ heldButtons' = {}
    /\ UNCHANGED <<accessibilityTrusted, forcedViewOnly, inputEnabled, screenLocked, secureEventInput, injectedWhileBlocked>>

PreparePress ==
    /\ sessionActive
    /\ ~pendingPress
    /\ pendingPress' = TRUE
    /\ UNCHANGED inputVars

RunPreparedPress ==
    /\ pendingPress
    /\ pendingPress' = FALSE
    /\ IF sessionActive /\ inputEnabled /\ ~forcedViewOnly /\ accessibilityTrusted /\ ~screenLocked /\ ~secureEventInput
       THEN /\ heldKeys' = {}
            /\ heldButtons' = {}
            /\ osHeldInputs' = FALSE
            /\ pendingReleases' = FALSE
            /\ injectedWhileBlocked' = (injectedWhileBlocked \/ ~CanInjectInput)
            /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, screenLocked, secureEventInput, pendingInput, sharingBadgeVisible>>
       ELSE UNCHANGED inputVars

InputStep ==
    \/ StartHosting
    \/ ConnectSession
    \/ EnqueueClientInput
    \/ \E k \in Keys : ReleaseKey(k)
    \/ \E b \in Buttons : PressButton(b)
    \/ \E b \in Buttons : ReleaseButton(b)
    \/ ToggleViewOnlyOn
    \/ ToggleViewOnlyOff
    \/ LockScreen
    \/ UnlockScreen
    \/ EnableSecureEventInput
    \/ DisableSecureEventInput
    \/ RevokeAccessibilityOS
    \/ GrantAccessibilityOS
    \/ RecheckPermissions
    \/ DisconnectSession
    \/ RevokeActivePeer
    \/ StopHosting

KeyPressStep ==
    /\ \E k \in Keys : ProcessKeyPress(k)
    /\ UNCHANGED pendingPress

Next ==
    \/ InputStep /\ UNCHANGED pendingPress
    \/ KeyPressStep
    \/ PreparePress
    \/ RunPreparedPress

Spec == Init /\ [][Next]_vars /\ WF_vars(KeyPressStep)

TypeOK ==
    /\ hosting \in BOOLEAN
    /\ sessionActive \in BOOLEAN
    /\ accessibilityTrusted \in BOOLEAN
    /\ forcedViewOnly \in BOOLEAN
    /\ inputEnabled \in BOOLEAN
    /\ screenLocked \in BOOLEAN
    /\ secureEventInput \in BOOLEAN
    /\ heldKeys \subseteq Keys
    /\ heldButtons \subseteq Buttons
    /\ osHeldInputs \in BOOLEAN
    /\ pendingReleases \in BOOLEAN
    /\ pendingInput \in BOOLEAN
    /\ sharingBadgeVisible \in BOOLEAN
    /\ injectedWhileBlocked \in BOOLEAN
    /\ pendingPress \in BOOLEAN

NoInjectionWhenBlocked ==
    ~injectedWhileBlocked

NoStuckInputsWhenInactiveOrViewOnly ==
    (~sessionActive \/ ~inputEnabled \/ forcedViewOnly) => (heldKeys = {} /\ heldButtons = {})

NoStuckInputsWhenLocked ==
    screenLocked => (heldKeys = {} /\ heldButtons = {})

PendingReleasePreservesOSHeldInputs ==
    (osHeldInputs /\ heldKeys = {} /\ heldButtons = {}) => pendingReleases

BadgeMatchesActiveSession ==
    sharingBadgeVisible <=> sessionActive

ForcedViewOnlyDisablesInput ==
    forcedViewOnly => ~inputEnabled

PendingInputDetectsAccessibilityLoss ==
    []((sessionActive /\ inputEnabled /\ ~forcedViewOnly /\ ~accessibilityTrusted /\ pendingInput)
       => <>(~pendingInput /\ (accessibilityTrusted \/ ~sessionActive \/ (~inputEnabled /\ heldKeys = {} /\ heldButtons = {}))))

====
