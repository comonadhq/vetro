---- MODULE BiometricUnlockSafety ----
EXTENDS Naturals

CONSTANTS MaxAttempts

VARIABLES
    optedIn,
    hasStoredPassword,
    screenLocked,
    viewOnly,
    accessibilityTrusted,
    peerPaired,
    clientIsPhone,
    clientAppLocked,
    challengeState,
    challengeExpired,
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
    optedIn, hasStoredPassword, screenLocked, viewOnly, accessibilityTrusted,
    peerPaired, clientIsPhone, clientAppLocked,
    challengeState, challengeExpired, attemptsInWindow, typedKeysCount,
    passwordSentOnWire, passwordInAuditLog,
    typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
    typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
>>

ChallengeStates == {"none", "issued", "consumed"}

HostUnlockBlocked ==
    ~optedIn
        \/ ~hasStoredPassword
        \/ ~peerPaired
        \/ viewOnly
        \/ ~accessibilityTrusted
        \/ ~screenLocked

TypeOK ==
    /\ optedIn \in BOOLEAN
    /\ hasStoredPassword \in BOOLEAN
    /\ screenLocked \in BOOLEAN
    /\ viewOnly \in BOOLEAN
    /\ accessibilityTrusted \in BOOLEAN
    /\ peerPaired \in BOOLEAN
    /\ clientIsPhone \in BOOLEAN
    /\ clientAppLocked \in BOOLEAN
    /\ challengeState \in ChallengeStates
    /\ challengeExpired \in BOOLEAN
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
    /\ viewOnly \in BOOLEAN
    /\ accessibilityTrusted \in BOOLEAN
    /\ clientIsPhone \in BOOLEAN
    /\ clientAppLocked \in BOOLEAN
    /\ challengeState = "none"
    /\ challengeExpired = FALSE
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
    /\ optedIn' = TRUE
    /\ hasStoredPassword' = TRUE
    /\ challengeState' = "none"
    /\ challengeExpired' = FALSE
    /\ UNCHANGED <<
        screenLocked, viewOnly, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, attemptsInWindow, typedKeysCount,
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
        screenLocked, viewOnly, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, attemptsInWindow, typedKeysCount,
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
        screenLocked, viewOnly, accessibilityTrusted,
        clientIsPhone, clientAppLocked, attemptsInWindow, typedKeysCount,
        passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, clientRequestedWhenBlocked
        >>

ToggleScreenLock ==
    /\ screenLocked' = ~screenLocked
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, viewOnly, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, challengeState, challengeExpired,
        attemptsInWindow, typedKeysCount, passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

ToggleViewOnly ==
    /\ viewOnly' = ~viewOnly
    /\ challengeState' = IF ~viewOnly THEN "none" ELSE challengeState
    /\ challengeExpired' = IF ~viewOnly THEN FALSE ELSE challengeExpired
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, attemptsInWindow, typedKeysCount,
        passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

ToggleAccessibility ==
    /\ accessibilityTrusted' = ~accessibilityTrusted
    /\ challengeState' = IF accessibilityTrusted THEN "none" ELSE challengeState
    /\ challengeExpired' = IF accessibilityTrusted THEN FALSE ELSE challengeExpired
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, viewOnly, peerPaired,
        clientIsPhone, clientAppLocked, attemptsInWindow, typedKeysCount,
        passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

ToggleClientAppLock ==
    /\ clientAppLocked' = ~clientAppLocked
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, viewOnly, accessibilityTrusted,
        peerPaired, clientIsPhone, challengeState, challengeExpired,
        attemptsInWindow, typedKeysCount, passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

ExpireChallenge ==
    /\ challengeState = "issued"
    /\ ~challengeExpired
    /\ challengeExpired' = TRUE
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, viewOnly, accessibilityTrusted,
        peerPaired, clientIsPhone, clientAppLocked, challengeState,
        attemptsInWindow, typedKeysCount, passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

AdvanceRateLimitWindow ==
    /\ attemptsInWindow > 0
    /\ attemptsInWindow' = 0
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, viewOnly, accessibilityTrusted,
        peerPaired, clientIsPhone, clientAppLocked, challengeState, challengeExpired,
        typedKeysCount, passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

IssueChallenge ==
    /\ clientIsPhone
    /\ ~clientAppLocked
    /\ optedIn
    /\ hasStoredPassword
    /\ peerPaired
    /\ ~viewOnly
    /\ accessibilityTrusted
    /\ screenLocked
    /\ attemptsInWindow < MaxAttempts
    /\ challengeState' = "issued"
    /\ challengeExpired' = FALSE
    /\ clientRequestedWhenBlocked' = (clientRequestedWhenBlocked \/ ~clientIsPhone \/ clientAppLocked)
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, viewOnly, accessibilityTrusted,
        peerPaired, clientIsPhone, clientAppLocked, attemptsInWindow, typedKeysCount,
        passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke
        >>

EvaluateApprovedUnlock ==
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
    /\ challengeState' = "consumed"
    /\ challengeExpired' = FALSE
    /\ attemptsInWindow' = attemptsInWindow + 1
    /\ typedKeysCount' = typedKeysCount + 1
    /\ screenLocked' = FALSE
    /\ typedWhileBlocked' = (typedWhileBlocked \/ HostUnlockBlocked)
    /\ typedOnReplayOrExpired' = (typedOnReplayOrExpired \/ challengeState # "issued" \/ challengeExpired)
    /\ typedOverRateLimit' = (typedOverRateLimit \/ attemptsInWindow >= MaxAttempts)
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, viewOnly, accessibilityTrusted, peerPaired,
        clientIsPhone, clientAppLocked, passwordSentOnWire, passwordInAuditLog,
        typedWithoutBiometry, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

EvaluateRejectedBiometry ==
    /\ challengeState = "issued"
    /\ ~challengeExpired
    /\ attemptsInWindow < MaxAttempts
    /\ challengeState' = "consumed"
    /\ challengeExpired' = FALSE
    /\ attemptsInWindow' = attemptsInWindow + 1
    /\ UNCHANGED <<
        optedIn, hasStoredPassword, screenLocked, viewOnly, accessibilityTrusted,
        peerPaired, clientIsPhone, clientAppLocked, typedKeysCount,
        passwordSentOnWire, passwordInAuditLog,
        typedWhileBlocked, typedWithoutBiometry, typedOnReplayOrExpired,
        typedOverRateLimit, secretSurvivedDisableOrRevoke, clientRequestedWhenBlocked
        >>

Next ==
    \/ EnableOptIn
    \/ DisableOptIn
    \/ RevokeAnyPeer
    \/ ToggleScreenLock
    \/ ToggleViewOnly
    \/ ToggleAccessibility
    \/ ToggleClientAppLock
    \/ ExpireChallenge
    \/ AdvanceRateLimitWindow
    \/ IssueChallenge
    \/ EvaluateApprovedUnlock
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
