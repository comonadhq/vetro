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
    heldKeys,
    heldButtons,
    osHeldInputs,
    pendingReleases,
    pendingInput,
    sharingBadgeVisible,
    injectedWhileBlocked

vars == <<
    hosting,
    sessionActive,
    accessibilityTrusted,
    forcedViewOnly,
    inputEnabled,
    heldKeys,
    heldButtons,
    osHeldInputs,
    pendingReleases,
    pendingInput,
    sharingBadgeVisible,
    injectedWhileBlocked
>>

CanInjectInput ==
    sessionActive /\ inputEnabled /\ ~forcedViewOnly /\ accessibilityTrusted

Init ==
    /\ hosting = FALSE
    /\ sessionActive = FALSE
    /\ accessibilityTrusted \in BOOLEAN
    /\ forcedViewOnly = FALSE
    /\ inputEnabled = TRUE
    /\ heldKeys = {}
    /\ heldButtons = {}
    /\ osHeldInputs = FALSE
    /\ pendingReleases = FALSE
    /\ pendingInput = FALSE
    /\ sharingBadgeVisible = FALSE
    /\ injectedWhileBlocked = FALSE

StartHosting ==
    /\ ~hosting
    /\ hosting' = TRUE
    /\ forcedViewOnly' = ~accessibilityTrusted
    /\ inputEnabled' = IF accessibilityTrusted THEN TRUE ELSE FALSE
    /\ osHeldInputs' = IF accessibilityTrusted THEN FALSE ELSE osHeldInputs
    /\ pendingReleases' = IF accessibilityTrusted THEN FALSE ELSE pendingReleases
    /\ UNCHANGED <<sessionActive, accessibilityTrusted, heldKeys, heldButtons, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

ConnectSession ==
    /\ hosting
    /\ ~sessionActive
    /\ sessionActive' = TRUE
    /\ sharingBadgeVisible' = TRUE
    /\ UNCHANGED <<hosting, accessibilityTrusted, forcedViewOnly, inputEnabled, heldKeys, heldButtons, osHeldInputs, pendingReleases, pendingInput, injectedWhileBlocked>>

EnqueueClientInput ==
    /\ sessionActive
    /\ ~pendingInput
    /\ pendingInput' = TRUE
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, heldKeys, heldButtons, osHeldInputs, pendingReleases, sharingBadgeVisible, injectedWhileBlocked>>

ProcessKeyPress(k) ==
    /\ k \in Keys
    /\ pendingInput
    /\ pendingInput' = FALSE
    /\ IF sessionActive /\ inputEnabled /\ ~forcedViewOnly /\ accessibilityTrusted
       THEN /\ heldKeys' = heldKeys \cup {k}
            /\ osHeldInputs' = TRUE
            /\ pendingReleases' = FALSE
            /\ injectedWhileBlocked' = (injectedWhileBlocked \/ ~CanInjectInput)
            /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, heldButtons, sharingBadgeVisible>>
       ELSE IF sessionActive /\ inputEnabled /\ ~forcedViewOnly /\ ~accessibilityTrusted
       THEN /\ forcedViewOnly' = TRUE
            /\ inputEnabled' = FALSE
            /\ pendingReleases' = (pendingReleases \/ heldKeys # {} \/ heldButtons # {})
            /\ heldKeys' = {}
            /\ heldButtons' = {}
            /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, osHeldInputs, sharingBadgeVisible, injectedWhileBlocked>>
       ELSE UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, heldKeys, heldButtons, osHeldInputs, pendingReleases, sharingBadgeVisible, injectedWhileBlocked>>

ReleaseKey(k) ==
    /\ k \in heldKeys
    /\ CanInjectInput
    /\ heldKeys' = heldKeys \ {k}
    /\ osHeldInputs' = (heldKeys' # {} \/ heldButtons # {})
    /\ pendingReleases' = FALSE
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, heldButtons, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

PressButton(b) ==
    /\ b \in Buttons
    /\ CanInjectInput
    /\ heldButtons' = heldButtons \cup {b}
    /\ osHeldInputs' = TRUE
    /\ pendingReleases' = FALSE
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, heldKeys, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

ReleaseButton(b) ==
    /\ b \in heldButtons
    /\ CanInjectInput
    /\ heldButtons' = heldButtons \ {b}
    /\ osHeldInputs' = (heldKeys # {} \/ heldButtons' # {})
    /\ pendingReleases' = FALSE
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, heldKeys, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

ToggleViewOnlyOn ==
    /\ hosting
    /\ inputEnabled
    /\ inputEnabled' = FALSE
    /\ osHeldInputs' = IF accessibilityTrusted THEN FALSE ELSE osHeldInputs
    /\ pendingReleases' = IF accessibilityTrusted THEN FALSE ELSE (pendingReleases \/ heldKeys # {} \/ heldButtons # {})
    /\ heldKeys' = {}
    /\ heldButtons' = {}
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

ToggleViewOnlyOff ==
    /\ hosting
    /\ ~inputEnabled
    /\ ~forcedViewOnly
    /\ accessibilityTrusted
    /\ inputEnabled' = TRUE
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, heldKeys, heldButtons, osHeldInputs, pendingReleases, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

RevokeAccessibilityOS ==
    /\ accessibilityTrusted
    /\ accessibilityTrusted' = FALSE
    /\ UNCHANGED <<hosting, sessionActive, forcedViewOnly, inputEnabled, heldKeys, heldButtons, osHeldInputs, pendingReleases, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

GrantAccessibilityOS ==
    /\ ~accessibilityTrusted
    /\ accessibilityTrusted' = TRUE
    /\ UNCHANGED <<hosting, sessionActive, forcedViewOnly, inputEnabled, heldKeys, heldButtons, osHeldInputs, pendingReleases, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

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
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, pendingInput, sharingBadgeVisible, injectedWhileBlocked>>

DisconnectSession ==
    /\ sessionActive
    /\ sessionActive' = FALSE
    /\ sharingBadgeVisible' = FALSE
    /\ pendingInput' = FALSE
    /\ osHeldInputs' = IF accessibilityTrusted THEN FALSE ELSE osHeldInputs
    /\ pendingReleases' = IF accessibilityTrusted THEN FALSE ELSE (pendingReleases \/ heldKeys # {} \/ heldButtons # {})
    /\ heldKeys' = {}
    /\ heldButtons' = {}
    /\ UNCHANGED <<hosting, accessibilityTrusted, forcedViewOnly, inputEnabled, injectedWhileBlocked>>

RevokeActivePeer ==
    /\ sessionActive
    /\ sessionActive' = FALSE
    /\ sharingBadgeVisible' = FALSE
    /\ pendingInput' = FALSE
    /\ osHeldInputs' = IF accessibilityTrusted THEN FALSE ELSE osHeldInputs
    /\ pendingReleases' = IF accessibilityTrusted THEN FALSE ELSE (pendingReleases \/ heldKeys # {} \/ heldButtons # {})
    /\ heldKeys' = {}
    /\ heldButtons' = {}
    /\ UNCHANGED <<hosting, accessibilityTrusted, forcedViewOnly, inputEnabled, injectedWhileBlocked>>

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
    /\ UNCHANGED <<accessibilityTrusted, forcedViewOnly, inputEnabled, injectedWhileBlocked>>

Next ==
    \/ StartHosting
    \/ ConnectSession
    \/ EnqueueClientInput
    \/ \E k \in Keys : ProcessKeyPress(k)
    \/ \E k \in Keys : ReleaseKey(k)
    \/ \E b \in Buttons : PressButton(b)
    \/ \E b \in Buttons : ReleaseButton(b)
    \/ ToggleViewOnlyOn
    \/ ToggleViewOnlyOff
    \/ RevokeAccessibilityOS
    \/ GrantAccessibilityOS
    \/ RecheckPermissions
    \/ DisconnectSession
    \/ RevokeActivePeer
    \/ StopHosting

Spec == Init /\ [][Next]_vars /\ WF_vars(\E k \in Keys : ProcessKeyPress(k))

TypeOK ==
    /\ hosting \in BOOLEAN
    /\ sessionActive \in BOOLEAN
    /\ accessibilityTrusted \in BOOLEAN
    /\ forcedViewOnly \in BOOLEAN
    /\ inputEnabled \in BOOLEAN
    /\ heldKeys \subseteq Keys
    /\ heldButtons \subseteq Buttons
    /\ osHeldInputs \in BOOLEAN
    /\ pendingReleases \in BOOLEAN
    /\ pendingInput \in BOOLEAN
    /\ sharingBadgeVisible \in BOOLEAN
    /\ injectedWhileBlocked \in BOOLEAN

NoInjectionWhenBlocked ==
    ~injectedWhileBlocked

NoStuckInputsWhenInactiveOrViewOnly ==
    (~sessionActive \/ ~inputEnabled \/ forcedViewOnly) => (heldKeys = {} /\ heldButtons = {})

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
