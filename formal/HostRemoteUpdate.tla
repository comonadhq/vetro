---- MODULE HostRemoteUpdate ----
EXTENDS Naturals

Versions == {"none", "v101", "v102"}
Phases == {
    "idle", "checking", "available", "preflight",
    "sparklePrep", "sparkleExtracted", "sparkleReady", "relaunching"
}
Outcomes == {
    "none", "upToDate", "requiresAdminAuth", "cancelled",
    "viewOnlyDenied", "versionMismatch", "unconfigured",
    "signatureInvalid", "networkError", "installFailed", "relaunched"
}
RevokeReasons == {"none", "hostStopped", "hostUpdating"}

VARIABLES
    sessionActive,
    welcomeSent,
    featureNegotiated,
    arbiterSynced,
    viewOnly,
    accessibilityTrusted,
    updaterReady,
    adminAuthRequired,
    stagedVersion,
    requestedVersion,
    preflightArchiveVerified,
    sparkleArchiveVerified,
    stagedAppVerified,
    updatePhase,
    hostingActive,
    rejectingNewSessions,
    relaunchAuditLogged,
    relaunchAuthorizedAtCommit,
    relaunchCommitted,
    sessionClosedForUpdate,
    emittedRevokeReason,
    lastOutcome,
    clientReconnectActive,
    clientBackgroundedOrLocked,
    clientDisconnected

vars == <<
    sessionActive,
    welcomeSent,
    featureNegotiated,
    arbiterSynced,
    viewOnly,
    accessibilityTrusted,
    updaterReady,
    adminAuthRequired,
    stagedVersion,
    requestedVersion,
    preflightArchiveVerified,
    sparkleArchiveVerified,
    stagedAppVerified,
    updatePhase,
    hostingActive,
    rejectingNewSessions,
    relaunchAuditLogged,
    relaunchAuthorizedAtCommit,
    relaunchCommitted,
    sessionClosedForUpdate,
    emittedRevokeReason,
    lastOutcome,
    clientReconnectActive,
    clientBackgroundedOrLocked,
    clientDisconnected
>>

AuthorizedSession ==
    /\ sessionActive
    /\ welcomeSent
    /\ featureNegotiated
    /\ arbiterSynced
    /\ ~viewOnly
    /\ accessibilityTrusted

VersionMatched ==
    /\ stagedVersion # "none"
    /\ requestedVersion = stagedVersion

Init ==
    /\ sessionActive = FALSE
    /\ welcomeSent = FALSE
    /\ featureNegotiated = FALSE
    /\ arbiterSynced = FALSE
    /\ viewOnly = FALSE
    /\ accessibilityTrusted = TRUE
    /\ updaterReady = TRUE
    /\ adminAuthRequired = FALSE
    /\ stagedVersion = "none"
    /\ requestedVersion = "none"
    /\ preflightArchiveVerified = FALSE
    /\ sparkleArchiveVerified = FALSE
    /\ stagedAppVerified = FALSE
    /\ updatePhase = "idle"
    /\ hostingActive = TRUE
    /\ rejectingNewSessions = FALSE
    /\ relaunchAuditLogged = FALSE
    /\ relaunchAuthorizedAtCommit = FALSE
    /\ relaunchCommitted = FALSE
    /\ sessionClosedForUpdate = FALSE
    /\ emittedRevokeReason = "none"
    /\ lastOutcome = "none"
    /\ clientReconnectActive = FALSE
    /\ clientBackgroundedOrLocked = FALSE
    /\ clientDisconnected = FALSE

OpenSession(hasBit9, isReady, needsAdmin) ==
    /\ ~sessionActive
    /\ ~relaunchCommitted
    /\ hostingActive
    /\ ~rejectingNewSessions
    /\ hasBit9 \in BOOLEAN
    /\ isReady \in BOOLEAN
    /\ needsAdmin \in BOOLEAN
    /\ sessionActive' = TRUE
    /\ welcomeSent' = TRUE
    /\ featureNegotiated' = hasBit9
    /\ arbiterSynced' = TRUE
    /\ viewOnly' = FALSE
    /\ accessibilityTrusted' = TRUE
    /\ updaterReady' = isReady
    /\ adminAuthRequired' = needsAdmin
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ preflightArchiveVerified' = FALSE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ updatePhase' = "idle"
    /\ emittedRevokeReason' = "none"
    /\ lastOutcome' = "none"
    /\ clientReconnectActive' = FALSE
    /\ clientBackgroundedOrLocked' = FALSE
    /\ clientDisconnected' = FALSE
    /\ UNCHANGED <<
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted, sessionClosedForUpdate
       >>

StartCheck ==
    /\ AuthorizedSession
    /\ updaterReady
    /\ updatePhase = "idle"
    /\ ~relaunchCommitted
    /\ updatePhase' = "checking"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ preflightArchiveVerified' = FALSE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ lastOutcome' = "none"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

CheckUnavailable ==
    /\ AuthorizedSession
    /\ ~updaterReady
    /\ updatePhase = "idle"
    /\ lastOutcome' = "unconfigured"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        stagedVersion, requestedVersion, preflightArchiveVerified, sparkleArchiveVerified,
        stagedAppVerified, updatePhase,
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

CompleteCheckAvailable(ver) ==
    /\ ver \in {"v101", "v102"}
    /\ AuthorizedSession
    /\ updaterReady
    /\ updatePhase = "checking"
    /\ stagedVersion' = ver
    /\ updatePhase' = "available"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        requestedVersion, preflightArchiveVerified, sparkleArchiveVerified, stagedAppVerified,
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason, lastOutcome,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

CompleteCheckUpToDate ==
    /\ AuthorizedSession
    /\ updatePhase = "checking"
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ lastOutcome' = "upToDate"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        requestedVersion, preflightArchiveVerified, sparkleArchiveVerified, stagedAppVerified,
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

SwitchToViewOnlyWhileAvailable ==
    /\ sessionActive
    /\ updatePhase = "available"
    /\ ~viewOnly
    /\ viewOnly' = TRUE
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        stagedVersion, requestedVersion, preflightArchiveVerified, sparkleArchiveVerified,
        stagedAppVerified, updatePhase,
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason, lastOutcome,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

RejectVersionMismatch(ver) ==
    /\ ver \in {"v101", "v102"}
    /\ AuthorizedSession
    /\ updatePhase = "available"
    /\ ver # stagedVersion
    /\ lastOutcome' = "versionMismatch"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        stagedVersion, requestedVersion, preflightArchiveVerified, sparkleArchiveVerified,
        stagedAppVerified, updatePhase,
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

FailAdminAuth ==
    /\ AuthorizedSession
    /\ updatePhase \in {"available", "preflight"}
    /\ adminAuthRequired
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ preflightArchiveVerified' = FALSE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ lastOutcome' = "requiresAdminAuth"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

ApproveInstall ==
    /\ AuthorizedSession
    /\ updaterReady
    /\ ~adminAuthRequired
    /\ updatePhase = "available"
    /\ stagedVersion # "none"
    /\ requestedVersion' = stagedVersion
    /\ preflightArchiveVerified' = FALSE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ updatePhase' = "preflight"
    /\ lastOutcome' = "none"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        stagedVersion, hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

FinishPreflightVerification(verified) ==
    /\ verified \in BOOLEAN
    /\ AuthorizedSession
    /\ updaterReady
    /\ VersionMatched
    /\ ~adminAuthRequired
    /\ updatePhase = "preflight"
    /\ ~preflightArchiveVerified
    /\ IF verified THEN
           /\ preflightArchiveVerified' = TRUE
           /\ sparkleArchiveVerified' = FALSE
           /\ stagedAppVerified' = FALSE
           /\ updatePhase' = "preflight"
           /\ stagedVersion' = stagedVersion
           /\ requestedVersion' = requestedVersion
           /\ lastOutcome' = "none"
       ELSE
           /\ preflightArchiveVerified' = FALSE
           /\ sparkleArchiveVerified' = FALSE
           /\ stagedAppVerified' = FALSE
           /\ updatePhase' = "idle"
           /\ stagedVersion' = "none"
           /\ requestedVersion' = "none"
           /\ lastOutcome' = "signatureInvalid"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

CommitAndStartSparkle ==
    /\ AuthorizedSession
    /\ updaterReady
    /\ VersionMatched
    /\ preflightArchiveVerified
    /\ ~adminAuthRequired
    /\ updatePhase = "preflight"
    /\ ~relaunchCommitted
    /\ hostingActive
    /\ ~rejectingNewSessions
    /\ relaunchAuditLogged' = TRUE
    /\ relaunchAuthorizedAtCommit' = TRUE
    /\ relaunchCommitted' = TRUE
    /\ rejectingNewSessions' = TRUE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ updatePhase' = "sparklePrep"
    /\ lastOutcome' = "none"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        stagedVersion, requestedVersion, preflightArchiveVerified,
        hostingActive, sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

VerifySparkleDownloadedArchive(verified) ==
    /\ verified \in BOOLEAN
    /\ relaunchCommitted
    /\ updaterReady
    /\ VersionMatched
    /\ preflightArchiveVerified
    /\ ~adminAuthRequired
    /\ updatePhase = "sparklePrep"
    /\ sparkleArchiveVerified' = verified
    /\ stagedAppVerified' = FALSE
    /\ updatePhase' = "sparkleExtracted"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        stagedVersion, requestedVersion, preflightArchiveVerified,
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason, lastOutcome,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

VerifyStagedAppBundle(verified) ==
    /\ verified \in BOOLEAN
    /\ relaunchCommitted
    /\ updaterReady
    /\ VersionMatched
    /\ preflightArchiveVerified
    /\ ~adminAuthRequired
    /\ updatePhase = "sparkleExtracted"
    /\ stagedAppVerified' = verified
    /\ updatePhase' = "sparkleReady"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        stagedVersion, requestedVersion, preflightArchiveVerified, sparkleArchiveVerified,
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason, lastOutcome,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

RejectInvalidSparkleArtifact ==
    /\ updatePhase = "sparkleReady"
    /\ relaunchCommitted
    /\ (~sparkleArchiveVerified \/ ~stagedAppVerified)
    /\ relaunchCommitted' = FALSE
    /\ rejectingNewSessions' = FALSE
    /\ relaunchAuditLogged' = FALSE
    /\ relaunchAuthorizedAtCommit' = FALSE
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ preflightArchiveVerified' = FALSE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ lastOutcome' = "signatureInvalid"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        hostingActive, sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

FailConnectedSparklePreparation(reason) ==
    /\ reason \in {"networkError", "requiresAdminAuth"}
    /\ sessionActive
    /\ updatePhase \in {"sparklePrep", "sparkleExtracted"}
    /\ relaunchCommitted
    /\ hostingActive
    /\ relaunchCommitted' = FALSE
    /\ rejectingNewSessions' = FALSE
    /\ relaunchAuditLogged' = FALSE
    /\ relaunchAuthorizedAtCommit' = FALSE
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ preflightArchiveVerified' = FALSE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ lastOutcome' = reason
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        hostingActive, sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

RecoverDisconnectedPrepFailure(reason) ==
    /\ reason \in {"networkError", "requiresAdminAuth"}
    /\ ~sessionActive
    /\ updatePhase \in {"sparklePrep", "sparkleExtracted"}
    /\ relaunchCommitted
    /\ hostingActive
    /\ relaunchCommitted' = FALSE
    /\ rejectingNewSessions' = FALSE
    /\ relaunchAuditLogged' = FALSE
    /\ relaunchAuthorizedAtCommit' = FALSE
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ preflightArchiveVerified' = FALSE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ lastOutcome' = reason
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        hostingActive, sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

StartRelaunchTeardown ==
    /\ relaunchCommitted
    /\ relaunchAuditLogged
    /\ relaunchAuthorizedAtCommit
    /\ updaterReady
    /\ VersionMatched
    /\ preflightArchiveVerified
    /\ sparkleArchiveVerified
    /\ stagedAppVerified
    /\ ~adminAuthRequired
    /\ updatePhase = "sparkleReady"
    /\ hostingActive
    /\ rejectingNewSessions
    /\ hostingActive' = FALSE
    /\ updatePhase' = "relaunching"
    /\ sessionActive' = FALSE
    /\ sessionClosedForUpdate' = TRUE
    /\ emittedRevokeReason' =
        IF sessionActive
        THEN (IF featureNegotiated THEN "hostUpdating" ELSE "hostStopped")
        ELSE "none"
    /\ lastOutcome' = "relaunched"
    /\ clientReconnectActive' = (sessionActive /\ ~clientBackgroundedOrLocked /\ ~clientDisconnected)
    /\ UNCHANGED <<
        welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        stagedVersion, requestedVersion, preflightArchiveVerified, sparkleArchiveVerified,
        stagedAppVerified, rejectingNewSessions, relaunchAuditLogged, relaunchAuthorizedAtCommit,
        relaunchCommitted, clientBackgroundedOrLocked, clientDisconnected
       >>

RecoverFailedRelaunchHandoff ==
    /\ relaunchCommitted
    /\ updatePhase = "relaunching"
    /\ relaunchCommitted' = FALSE
    /\ hostingActive' = TRUE
    /\ rejectingNewSessions' = FALSE
    /\ sessionClosedForUpdate' = FALSE
    /\ relaunchAuditLogged' = FALSE
    /\ relaunchAuthorizedAtCommit' = FALSE
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ preflightArchiveVerified' = FALSE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ emittedRevokeReason' = "none"
    /\ lastOutcome' = "installFailed"
    /\ clientReconnectActive' = FALSE
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        clientBackgroundedOrLocked, clientDisconnected
       >>

CancelUpdate ==
    /\ updatePhase \in {"checking", "available", "preflight"}
    /\ ~relaunchCommitted
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ preflightArchiveVerified' = FALSE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ lastOutcome' = "cancelled"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

RevokeAccessibilityOrForceViewOnly ==
    /\ sessionActive
    /\ ~relaunchCommitted
    /\ accessibilityTrusted' = FALSE
    /\ viewOnly' = TRUE
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ preflightArchiveVerified' = FALSE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ lastOutcome' = "viewOnlyDenied"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced,
        updaterReady, adminAuthRequired,
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

EmitLegacyHostStopped ==
    /\ sessionActive
    /\ ~featureNegotiated
    /\ ~relaunchCommitted
    /\ sessionActive' = FALSE
    /\ emittedRevokeReason' = "hostStopped"
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ preflightArchiveVerified' = FALSE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ UNCHANGED <<
        welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, lastOutcome,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

CloseSession ==
    /\ sessionActive
    /\ ~relaunchCommitted
    /\ sessionActive' = FALSE
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ preflightArchiveVerified' = FALSE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ UNCHANGED <<
        welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason, lastOutcome,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

CloseSessionDuringCommittedPrep ==
    /\ sessionActive
    /\ relaunchCommitted
    /\ updatePhase \in {"sparklePrep", "sparkleExtracted", "sparkleReady"}
    /\ sessionActive' = FALSE
    /\ UNCHANGED <<
        welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        stagedVersion, requestedVersion, preflightArchiveVerified, sparkleArchiveVerified,
        stagedAppVerified, updatePhase, hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason, lastOutcome,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

FinishHostRelaunchWithoutAutoReconnect ==
    /\ relaunchCommitted
    /\ updatePhase = "relaunching"
    /\ ~clientReconnectActive
    /\ relaunchCommitted' = FALSE
    /\ hostingActive' = TRUE
    /\ rejectingNewSessions' = FALSE
    /\ sessionClosedForUpdate' = FALSE
    /\ relaunchAuditLogged' = FALSE
    /\ relaunchAuthorizedAtCommit' = FALSE
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ preflightArchiveVerified' = FALSE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ emittedRevokeReason' = "none"
    /\ lastOutcome' = "none"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

ClientBackgroundOrLock ==
    /\ clientReconnectActive
    /\ clientBackgroundedOrLocked' = TRUE
    /\ clientReconnectActive' = FALSE
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        stagedVersion, requestedVersion, preflightArchiveVerified, sparkleArchiveVerified,
        stagedAppVerified, updatePhase, hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason, lastOutcome,
        clientDisconnected
       >>

ClientDisconnectDuringReconnect ==
    /\ clientReconnectActive
    /\ clientDisconnected' = TRUE
    /\ clientReconnectActive' = FALSE
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        stagedVersion, requestedVersion, preflightArchiveVerified, sparkleArchiveVerified,
        stagedAppVerified, updatePhase, hostingActive, rejectingNewSessions,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason, lastOutcome,
        clientBackgroundedOrLocked
       >>

CompletePostUpdateReconnect ==
    /\ relaunchCommitted
    /\ updatePhase = "relaunching"
    /\ clientReconnectActive
    /\ ~clientBackgroundedOrLocked
    /\ ~clientDisconnected
    /\ relaunchCommitted' = FALSE
    /\ hostingActive' = TRUE
    /\ rejectingNewSessions' = FALSE
    /\ sessionClosedForUpdate' = FALSE
    /\ relaunchAuditLogged' = FALSE
    /\ relaunchAuthorizedAtCommit' = FALSE
    /\ sessionActive' = TRUE
    /\ welcomeSent' = TRUE
    /\ featureNegotiated' = TRUE
    /\ arbiterSynced' = TRUE
    /\ viewOnly' = FALSE
    /\ accessibilityTrusted' = TRUE
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ preflightArchiveVerified' = FALSE
    /\ sparkleArchiveVerified' = FALSE
    /\ stagedAppVerified' = FALSE
    /\ emittedRevokeReason' = "none"
    /\ lastOutcome' = "none"
    /\ clientReconnectActive' = FALSE
    /\ UNCHANGED <<updaterReady, adminAuthRequired, clientBackgroundedOrLocked, clientDisconnected>>

Next ==
    \/ \E b9, rdy, adm \in BOOLEAN : OpenSession(b9, rdy, adm)
    \/ StartCheck
    \/ CheckUnavailable
    \/ \E v \in {"v101", "v102"} : CompleteCheckAvailable(v)
    \/ CompleteCheckUpToDate
    \/ SwitchToViewOnlyWhileAvailable
    \/ \E v \in {"v101", "v102"} : RejectVersionMismatch(v)
    \/ FailAdminAuth
    \/ ApproveInstall
    \/ \E ok \in BOOLEAN : FinishPreflightVerification(ok)
    \/ CommitAndStartSparkle
    \/ \E ok \in BOOLEAN : VerifySparkleDownloadedArchive(ok)
    \/ \E ok \in BOOLEAN : VerifyStagedAppBundle(ok)
    \/ RejectInvalidSparkleArtifact
    \/ \E r \in {"networkError", "requiresAdminAuth"} : FailConnectedSparklePreparation(r)
    \/ \E r \in {"networkError", "requiresAdminAuth"} : RecoverDisconnectedPrepFailure(r)
    \/ StartRelaunchTeardown
    \/ RecoverFailedRelaunchHandoff
    \/ CancelUpdate
    \/ RevokeAccessibilityOrForceViewOnly
    \/ EmitLegacyHostStopped
    \/ CloseSession
    \/ CloseSessionDuringCommittedPrep
    \/ FinishHostRelaunchWithoutAutoReconnect
    \/ ClientBackgroundOrLock
    \/ ClientDisconnectDuringReconnect
    \/ CompletePostUpdateReconnect

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ sessionActive \in BOOLEAN
    /\ welcomeSent \in BOOLEAN
    /\ featureNegotiated \in BOOLEAN
    /\ arbiterSynced \in BOOLEAN
    /\ viewOnly \in BOOLEAN
    /\ accessibilityTrusted \in BOOLEAN
    /\ updaterReady \in BOOLEAN
    /\ adminAuthRequired \in BOOLEAN
    /\ stagedVersion \in Versions
    /\ requestedVersion \in Versions
    /\ preflightArchiveVerified \in BOOLEAN
    /\ sparkleArchiveVerified \in BOOLEAN
    /\ stagedAppVerified \in BOOLEAN
    /\ updatePhase \in Phases
    /\ hostingActive \in BOOLEAN
    /\ rejectingNewSessions \in BOOLEAN
    /\ relaunchAuditLogged \in BOOLEAN
    /\ relaunchAuthorizedAtCommit \in BOOLEAN
    /\ relaunchCommitted \in BOOLEAN
    /\ sessionClosedForUpdate \in BOOLEAN
    /\ emittedRevokeReason \in RevokeReasons
    /\ lastOutcome \in Outcomes
    /\ clientReconnectActive \in BOOLEAN
    /\ clientBackgroundedOrLocked \in BOOLEAN
    /\ clientDisconnected \in BOOLEAN

NoInstallWithoutAuthorizedSession ==
    (updatePhase = "preflight") =>
        (AuthorizedSession /\ updaterReady /\ VersionMatched /\ ~adminAuthRequired)

NoSparkleStagingWithoutCommit ==
    (updatePhase \in {"sparklePrep", "sparkleExtracted", "sparkleReady", "relaunching"}) =>
        (relaunchCommitted /\ rejectingNewSessions /\ preflightArchiveVerified
         /\ relaunchAuditLogged /\ relaunchAuthorizedAtCommit /\ updaterReady
         /\ VersionMatched /\ ~adminAuthRequired)

NoRelaunchWithoutVerifiedArchive ==
    (updatePhase = "relaunching") =>
        (relaunchCommitted /\ preflightArchiveVerified /\ sparkleArchiveVerified
         /\ stagedAppVerified /\ ~adminAuthRequired /\ relaunchAuditLogged
         /\ relaunchAuthorizedAtCommit /\ sessionClosedForUpdate)

AdminAuthOrCancelSafe ==
    (lastOutcome \in {"requiresAdminAuth", "cancelled", "viewOnlyDenied", "networkError", "signatureInvalid"}) =>
        (updatePhase = "idle" /\ ~relaunchCommitted /\ hostingActive /\ ~rejectingNewSessions)

HostingAndGateConsistentWithCommit ==
    /\ (relaunchCommitted <=> rejectingNewSessions)
    /\ ((updatePhase = "relaunching") <=> (~hostingActive /\ sessionClosedForUpdate))
    /\ ((updatePhase \in {"sparklePrep", "sparkleExtracted", "sparkleReady"}) => hostingActive)
    /\ ((lastOutcome = "installFailed") =>
        (updatePhase = "idle" /\ ~relaunchCommitted /\ hostingActive /\ ~rejectingNewSessions))

BackwardsCompatibleRevokeReason ==
    (emittedRevokeReason = "hostUpdating") => featureNegotiated

ClientReconnectCancellable ==
    (clientBackgroundedOrLocked \/ clientDisconnected) => ~clientReconnectActive

====
