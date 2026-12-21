---- MODULE BiometricUnlockSafety ----
EXTENDS Naturals

CONSTANTS MaxAttempts

VARIABLES
    optedIn,
    hasStoredPassword,
    screenLocked,
    onConsole,
    loginDone,
    secureEventInput,
    viewOnly,
    accessibilityTrusted,
    peerPaired,
    clientIsPhone,
    clientAppLocked,
    challengeState,
    challengeExpired,
    typingPhase,
    attemptsInWindow,
    typedKeysCount,
    passwordSentOnWire,
    passwordInAuditLog,
    typedWhileBlocked,
    typedWithoutBiometry,
    typedOnReplayOrExpired,
    typedOverRateLimit,
    secretSurvivedDisableOrRevoke,
    clientRequestedWhenBlocked

vars == <<
    optedIn, hasStoredPassword, screenLocked, onConsole, loginDone, secureEventInput,
    viewOnly, accessibilityTrusted,
    peerPaired, clientIsPhone, clientAppLocked,
    challengeState, challengeExpired, typingPhase, attemptsInWindow, typedKeysCount,
    passwordSentOnWire, passwordInAuditLog,
    typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
    typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
>>

ChallengeStates == {"none", "issued", "consumed"}
TypingPhases == {"idle", "passwordTyped"}

HostUnlockBlocked ==
    ~optedIn
        \/ ~hasStoredPassword
        \/ ~peerPaired
        \/ viewOnly
        \/ ~accessibilityTrusted
        \/ ~screenLocked
        \/ ~onConsole
        \/ ~loginDone
        \/ ~secureEventInput

TypeOK ==
    /\ optedIn \in BOOLEAN
    /\ hasStoredPassword \in BOOLEAN
    /\ screenLocked \in BOOLEAN
    /\ onConsole \in BOOLEAN
    /\ loginDone \in BOOLEAN
    /\ secureEventInput \in BOOLEAN
    /\ viewOnly \in BOOLEAN
    /\ accessibilityTrusted \in BOOLEAN
    /\ peerPaired \in BOOLEAN
    /\ clientIsPhone \in BOOLEAN
    /\ clientAppLocked \in BOOLEAN
    /\ challengeState \in ChallengeStates
    /\ challengeExpired \in BOOLEAN
    /\ typingPhase \in TypingPhases
    /\ attemptsInWindow \in 0..MaxAttempts
    /\ typedKeysCount \in 0..MaxAttempts
    /\ passwordSentOnWire \in BOOLEAN
    /\ passwordInAuditLog \in BOOLEAN
    /\ typedWhileBlocked \in BOOLEAN
    /\ typedWithoutBiometry \in BOOLEAN
    /\ typedOnReplayOrExpired \in BOOLEAN
    /\ typedOverRateLimit \in BOOLEAN
    /\ secretSurvivedDisableOrRevoke \in BOOLEAN
    /\ clientRequestedWhenBlocked \in BOOLEAN

Init ==
    /\ peerPaired = TRUE
    /\ optedIn \in BOOLEAN
    /\ hasStoredPassword = optedIn
    /\ screenLocked \in BOOLEAN
    /\ onConsole \in BOOLEAN
    /\ loginDone \in BOOLEAN
    /\ secureEventInput \in BOOLEAN
    /\ viewOnly \in BOOLEAN
    /\ accessibilityTrusted \in BOOLEAN
    /\ clientIsPhone \in BOOLEAN
    /\ clientAppLocked \in BOOLEAN
    /\ challengeState = "none"
    /\ challengeExpired = FALSE
    /\ typingPhase = "idle"
    /\ attemptsInWindow = 0
    /\ typedKeysCount = 0
    /\ passwordSentOnWire = FALSE
    /\ passwordInAuditLog = FALSE
    /\ typedWhileBlocked = FALSE
    /\ typedWithoutBiometry = FALSE
    /\ typedOnReplayOrExpired = FALSE
    /\ typedOverRateLimit = FALSE
    /\ secretSurvivedDisableOrRevoke = FALSE
    /\ clientRequestedWhenBlocked = FALSE

EnableOptIn ==
    /\ peerPaired
    /\ ~optedIn
    /\ typingPhase = "idle"
    /\ optedIn' = TRUE
    /\ hasStoredPassword' = TRUE
    /\ challengeState' = "none"
    /\ challengeExpired' = FALSE
    /\ UNCHANGED <<
        screenLocked, onConsole, loginDone, secureEventInput, viewOnly, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, typingPhase, attemptsInWindow, typedKeysCount,
        passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

DisableOptIn ==
    /\ optedIn
    /\ optedIn' = FALSE
    /\ hasStoredPassword' = FALSE
    /\ challengeState' = "none"
    /\ challengeExpired' = FALSE
    /\ secretSurvivedDisableOrRevoke' = (secretSurvivedDisableOrRevoke \/ hasStoredPassword')
    /\ UNCHANGED <<
        screenLocked, onConsole, loginDone, secureEventInput, viewOnly, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, typingPhase, attemptsInWindow, typedKeysCount,
        passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, clientRequestedWhenBlocked
        >>

RevokeAnyPeer ==
    /\ peerPaired
    /\ peerPaired' = FALSE
    /\ optedIn' = FALSE
    /\ hasStoredPassword' = FALSE
    /\ challengeState' = "none"
    /\ challengeExpired' = FALSE
    /\ secretSurvivedDisableOrRevoke' = (secretSurvivedDisableOrRevoke \/ hasStoredPassword')
    /\ UNCHANGED <<
        screenLocked, onConsole, loginDone, secureEventInput, viewOnly, accessibilityTrusted,
        clientIsPhone, clientAppLocked, typingPhase, attemptsInWindow, typedKeysCount,
        passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, clientRequestedWhenBlocked
        >>

ToggleScreenLock ==
    /\ screenLocked' = ~screenLocked
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, onConsole, loginDone, secureEventInput, viewOnly, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, challengeState, challengeExpired, typingPhase,
        attemptsInWindow, typedKeysCount, passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

ToggleOnConsole ==
    /\ onConsole' = ~onConsole
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, loginDone, secureEventInput, viewOnly, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, challengeState, challengeExpired, typingPhase,
        attemptsInWindow, typedKeysCount, passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

ToggleLoginDone ==
    /\ loginDone' = ~loginDone
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, onConsole, secureEventInput, viewOnly, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, challengeState, challengeExpired, typingPhase,
        attemptsInWindow, typedKeysCount, passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

ToggleSecureEventInput ==
    /\ secureEventInput' = ~secureEventInput
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, onConsole, loginDone, viewOnly, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, challengeState, challengeExpired, typingPhase,
        attemptsInWindow, typedKeysCount, passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

ToggleViewOnly ==
    /\ viewOnly' = ~viewOnly
    /\ challengeState' = IF ~viewOnly THEN "none" ELSE challengeState
    /\ challengeExpired' = IF ~viewOnly THEN FALSE ELSE challengeExpired
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, onConsole, loginDone, secureEventInput, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, typingPhase, attemptsInWindow, typedKeysCount,
        passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

ToggleAccessibility ==
    /\ accessibilityTrusted' = ~accessibilityTrusted
    /\ challengeState' = IF accessibilityTrusted THEN "none" ELSE challengeState
    /\ challengeExpired' = IF accessibilityTrusted THEN FALSE ELSE challengeExpired
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, onConsole, loginDone, secureEventInput, viewOnly, peerPaired,
        clientIsPhone, clientAppLocked, typingPhase, attemptsInWindow, typedKeysCount,
        passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

ToggleClientAppLock ==
    /\ clientAppLocked' = ~clientAppLocked
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, onConsole, loginDone, secureEventInput, viewOnly, accessibilityTrusted,
        peerPaired, clientIsPhone, challengeState, challengeExpired, typingPhase,
        attemptsInWindow, typedKeysCount, passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

ExpireChallenge ==
    /\ challengeState = "issued"
    /\ ~challengeExpired
    /\ challengeExpired' = TRUE
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, onConsole, loginDone, secureEventInput, viewOnly, accessibilityTrusted,
        peerPaired, clientIsPhone, clientAppLocked, challengeState, typingPhase,
        attemptsInWindow, typedKeysCount, passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

AdvanceRateLimitWindow ==
    /\ attemptsInWindow > 0
    /\ typingPhase = "idle"
    /\ attemptsInWindow' = 0
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, onConsole, loginDone, secureEventInput, viewOnly, accessibilityTrusted,
        peerPaired, clientIsPhone, clientAppLocked, challengeState, challengeExpired, typingPhase,
        typedKeysCount, passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

IssueChallenge ==
    /\ typingPhase = "idle"
    /\ clientIsPhone
    /\ ~clientAppLocked
    /\ optedIn
    /\ hasStoredPassword
    /\ peerPaired
    /\ ~viewOnly
    /\ accessibilityTrusted
    /\ screenLocked
    /\ onConsole
    /\ loginDone
    /\ secureEventInput
    /\ attemptsInWindow < MaxAttempts
    /\ challengeState' = "issued"
    /\ challengeExpired' = FALSE
    /\ clientRequestedWhenBlocked' = (clientRequestedWhenBlocked \/ ~clientIsPhone \/ clientAppLocked)
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, onConsole, loginDone, secureEventInput, viewOnly, accessibilityTrusted,
        peerPaired, clientIsPhone, clientAppLocked, typingPhase, attemptsInWindow, typedKeysCount,
        passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke
        >>

EvaluateApprovedUnlock ==
    /\ typingPhase = "idle"
    /\ challengeState = "issued"
    /\ ~challengeExpired
    /\ attemptsInWindow < MaxAttempts
    /\ typedKeysCount < MaxAttempts
    /\ optedIn
    /\ hasStoredPassword
    /\ peerPaired
    /\ ~viewOnly
    /\ accessibilityTrusted
    /\ screenLocked
    /\ onConsole
    /\ loginDone
    /\ secureEventInput
    /\ challengeState' = "consumed"
    /\ challengeExpired' = FALSE
    /\ typingPhase' = "passwordTyped"
    /\ attemptsInWindow' = attemptsInWindow + 1
    /\ typedWhileBlocked' = (typedWhileBlocked \/ HostUnlockBlocked)
    /\ typedOnReplayOrExpired' = (typedOnReplayOrExpired \/ challengeState # "issued" \/ challengeExpired)
    /\ typedOverRateLimit' = (typedOverRateLimit \/ attemptsInWindow >= MaxAttempts)
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, onConsole, loginDone, secureEventInput,
        viewOnly, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, typedKeysCount, passwordSentOnWire, passwordInAuditLog,
        typedWithoutBiometry, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

SubmitReturnKey ==
    /\ typingPhase = "passwordTyped"
    /\ typedKeysCount < MaxAttempts
    /\ optedIn
    /\ hasStoredPassword
    /\ peerPaired
    /\ ~viewOnly
    /\ accessibilityTrusted
    /\ screenLocked
    /\ onConsole
    /\ loginDone
    /\ secureEventInput
    /\ typingPhase' = "idle"
    /\ typedKeysCount' = typedKeysCount + 1
    /\ screenLocked' = FALSE
    /\ typedWhileBlocked' = (typedWhileBlocked \/ HostUnlockBlocked)
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, onConsole, loginDone, secureEventInput,
        viewOnly, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, challengeState, challengeExpired,
        attemptsInWindow, passwordSentOnWire, passwordInAuditLog,
        typedWithoutBiometry, typedOnReplayOrExpired, typedOverRateLimit,
        secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

AbortReturnAfterGateLoss ==
    /\ typingPhase = "passwordTyped"
    /\ HostUnlockBlocked
    /\ typingPhase' = "idle"
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, onConsole, loginDone, secureEventInput,
        viewOnly, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, challengeState, challengeExpired,
        attemptsInWindow, typedKeysCount, passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

EvaluateRejectedBiometry ==
    /\ typingPhase = "idle"
    /\ challengeState = "issued"
    /\ ~challengeExpired
    /\ attemptsInWindow < MaxAttempts
    /\ challengeState' = "consumed"
    /\ challengeExpired' = FALSE
    /\ attemptsInWindow' = attemptsInWindow + 1
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, onConsole, loginDone, secureEventInput, viewOnly, accessibilityTrusted,
        peerPaired, clientIsPhone, clientAppLocked, typingPhase, typedKeysCount,
        passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

Next ==
    \/ EnableOptIn
    \/ DisableOptIn
    \/ RevokeAnyPeer
    \/ ToggleScreenLock
    \/ ToggleOnConsole
    \/ ToggleLoginDone
    \/ ToggleSecureEventInput
    \/ ToggleViewOnly
    \/ ToggleAccessibility
    \/ ToggleClientAppLock
    \/ ExpireChallenge
    \/ AdvanceRateLimitWindow
    \/ IssueChallenge
    \/ EvaluateApprovedUnlock
    \/ SubmitReturnKey
    \/ AbortReturnAfterGateLoss
    \/ EvaluateRejectedBiometry

Spec == Init /\ [][Next]_vars

UnlockSafety ==
    /\ ~typedWhileBlocked
    /\ ~typedWithoutBiometry
    /\ ~typedOnReplayOrExpired
    /\ ~typedOverRateLimit
    /\ ~secretSurvivedDisableOrRevoke
    /\ ~clientRequestedWhenBlocked
    /\ ~passwordSentOnWire
    /\ ~passwordInAuditLog
    /\ (~optedIn => ~hasStoredPassword)
    /\ (~peerPaired => (~optedIn /\ ~hasStoredPassword /\ challengeState # "issued"))
    /\ ~(viewOnly /\ challengeState = "issued")
    /\ ~(~accessibilityTrusted /\ challengeState = "issued")

====
