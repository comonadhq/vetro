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
    sharingBadgeVisible,
    injectedWhileBlocked
>>

Init ==
    /\ hosting = FALSE
    /\ sessionActive = FALSE
    /\ accessibilityTrusted \in BOOLEAN
    /\ forcedViewOnly = FALSE
    /\ inputEnabled = TRUE
    /\ heldKeys = {}
    /\ heldButtons = {}
    /\ sharingBadgeVisible = FALSE
    /\ injectedWhileBlocked = FALSE

StartHosting ==
    /\ ~hosting
    /\ hosting' = TRUE
    /\ forcedViewOnly' = ~accessibilityTrusted
    /\ inputEnabled' = IF accessibilityTrusted THEN TRUE ELSE FALSE
    /\ UNCHANGED <<sessionActive, accessibilityTrusted, heldKeys, heldButtons, sharingBadgeVisible, injectedWhileBlocked>>

ConnectSession ==
    /\ hosting
    /\ ~sessionActive
    /\ sessionActive' = TRUE
    /\ sharingBadgeVisible' = TRUE
    /\ UNCHANGED <<hosting, accessibilityTrusted, forcedViewOnly, inputEnabled, heldKeys, heldButtons, injectedWhileBlocked>>

PressKey(k) ==
    /\ k \in Keys
    /\ sessionActive
    /\ inputEnabled
    /\ ~forcedViewOnly
    /\ accessibilityTrusted
    /\ heldKeys' = heldKeys \cup {k}
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, heldButtons, sharingBadgeVisible, injectedWhileBlocked>>

ReleaseKey(k) ==
    /\ k \in heldKeys
    /\ sessionActive
    /\ inputEnabled
    /\ ~forcedViewOnly
    /\ accessibilityTrusted
    /\ heldKeys' = heldKeys \ {k}
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, heldButtons, sharingBadgeVisible, injectedWhileBlocked>>

PressButton(b) ==
    /\ b \in Buttons
    /\ sessionActive
    /\ inputEnabled
    /\ ~forcedViewOnly
    /\ accessibilityTrusted
    /\ heldButtons' = heldButtons \cup {b}
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, heldKeys, sharingBadgeVisible, injectedWhileBlocked>>

ReleaseButton(b) ==
    /\ b \in heldButtons
    /\ sessionActive
    /\ inputEnabled
    /\ ~forcedViewOnly
    /\ accessibilityTrusted
    /\ heldButtons' = heldButtons \ {b}
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, inputEnabled, heldKeys, sharingBadgeVisible, injectedWhileBlocked>>

RejectBlockedInput ==
    /\ (~sessionActive \/ ~inputEnabled \/ forcedViewOnly)
    /\ UNCHANGED vars

DetectAccessibilityLossOnInput ==
    /\ sessionActive
    /\ ~accessibilityTrusted
    /\ (inputEnabled \/ ~forcedViewOnly \/ heldKeys # {} \/ heldButtons # {})
    /\ forcedViewOnly' = TRUE
    /\ inputEnabled' = FALSE
    /\ heldKeys' = {}
    /\ heldButtons' = {}
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, sharingBadgeVisible, injectedWhileBlocked>>

ToggleViewOnlyOn ==
    /\ hosting
    /\ inputEnabled
    /\ inputEnabled' = FALSE
    /\ heldKeys' = {}
    /\ heldButtons' = {}
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, sharingBadgeVisible, injectedWhileBlocked>>

ToggleViewOnlyOff ==
    /\ hosting
    /\ ~inputEnabled
    /\ ~forcedViewOnly
    /\ accessibilityTrusted
    /\ inputEnabled' = TRUE
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, forcedViewOnly, heldKeys, heldButtons, sharingBadgeVisible, injectedWhileBlocked>>

RevokeAccessibilityOS ==
    /\ accessibilityTrusted
    /\ accessibilityTrusted' = FALSE
    /\ UNCHANGED <<hosting, sessionActive, forcedViewOnly, inputEnabled, heldKeys, heldButtons, sharingBadgeVisible, injectedWhileBlocked>>

GrantAccessibilityOS ==
    /\ ~accessibilityTrusted
    /\ accessibilityTrusted' = TRUE
    /\ UNCHANGED <<hosting, sessionActive, forcedViewOnly, inputEnabled, heldKeys, heldButtons, sharingBadgeVisible, injectedWhileBlocked>>

RecheckPermissions ==
    /\ hosting
    /\ IF accessibilityTrusted
       THEN /\ forcedViewOnly' = FALSE
            /\ UNCHANGED <<inputEnabled, heldKeys, heldButtons>>
       ELSE /\ forcedViewOnly' = TRUE
            /\ inputEnabled' = FALSE
            /\ heldKeys' = {}
            /\ heldButtons' = {}
    /\ UNCHANGED <<hosting, sessionActive, accessibilityTrusted, sharingBadgeVisible, injectedWhileBlocked>>

DisconnectSession ==
    /\ sessionActive
    /\ sessionActive' = FALSE
    /\ sharingBadgeVisible' = FALSE
    /\ heldKeys' = {}
    /\ heldButtons' = {}
    /\ UNCHANGED <<hosting, accessibilityTrusted, forcedViewOnly, inputEnabled, injectedWhileBlocked>>

RevokeActivePeer ==
    /\ sessionActive
    /\ sessionActive' = FALSE
    /\ sharingBadgeVisible' = FALSE
    /\ heldKeys' = {}
    /\ heldButtons' = {}
    /\ UNCHANGED <<hosting, accessibilityTrusted, forcedViewOnly, inputEnabled, injectedWhileBlocked>>

StopHosting ==
    /\ hosting
    /\ hosting' = FALSE
    /\ sessionActive' = FALSE
    /\ sharingBadgeVisible' = FALSE
    /\ heldKeys' = {}
    /\ heldButtons' = {}
    /\ UNCHANGED <<accessibilityTrusted, forcedViewOnly, inputEnabled, injectedWhileBlocked>>

Next ==
    \/ StartHosting
    \/ ConnectSession
    \/ \E k \in Keys : PressKey(k)
    \/ \E k \in Keys : ReleaseKey(k)
    \/ \E b \in Buttons : PressButton(b)
    \/ \E b \in Buttons : ReleaseButton(b)
    \/ RejectBlockedInput
    \/ DetectAccessibilityLossOnInput
    \/ ToggleViewOnlyOn
    \/ ToggleViewOnlyOff
    \/ RevokeAccessibilityOS
    \/ GrantAccessibilityOS
    \/ RecheckPermissions
    \/ DisconnectSession
    \/ RevokeActivePeer
    \/ StopHosting

Spec == Init /\ [][Next]_vars /\ WF_vars(DetectAccessibilityLossOnInput)

TypeOK ==
    /\ hosting \in BOOLEAN
    /\ sessionActive \in BOOLEAN
    /\ accessibilityTrusted \in BOOLEAN
    /\ forcedViewOnly \in BOOLEAN
    /\ inputEnabled \in BOOLEAN
    /\ heldKeys \subseteq Keys
    /\ heldButtons \subseteq Buttons
    /\ sharingBadgeVisible \in BOOLEAN
    /\ injectedWhileBlocked \in BOOLEAN

NoInjectionWhenBlocked ==
    ~injectedWhileBlocked

NoStuckInputsWhenInactiveOrViewOnly ==
    (~sessionActive \/ ~inputEnabled \/ forcedViewOnly) => (heldKeys = {} /\ heldButtons = {})

BadgeMatchesActiveSession ==
    sharingBadgeVisible <=> sessionActive

ForcedViewOnlyDisablesInput ==
    forcedViewOnly => ~inputEnabled

LostAccessibilityReleasesInputs ==
    []((sessionActive /\ ~accessibilityTrusted /\ (heldKeys # {} \/ heldButtons # {})) => <>(accessibilityTrusted \/ (heldKeys = {} /\ heldButtons = {})))

====
