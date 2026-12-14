---- MODULE HostRemoteUpdate ----
EXTENDS Naturals

Versions == {"none", "v101", "v102"}
Phases == {"idle", "checking", "available", "downloading", "extracting", "installing", "relaunching"}
Outcomes == {
    "none", "upToDate", "requiresAdminAuth", "cancelled",
    "viewOnlyDenied", "versionMismatch", "unconfigured",
    "signatureInvalid", "relaunched"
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
    archiveVerified,
    updatePhase,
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
    archiveVerified,
    updatePhase,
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
    /\ archiveVerified = FALSE
    /\ updatePhase = "idle"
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
    /\ archiveVerified' = FALSE
    /\ updatePhase' = "idle"
    /\ emittedRevokeReason' = "none"
    /\ lastOutcome' = "none"
    /\ clientReconnectActive' = FALSE
    /\ clientBackgroundedOrLocked' = FALSE
    /\ clientDisconnected' = FALSE
    /\ UNCHANGED <<relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted, sessionClosedForUpdate>>

StartCheck ==
    /\ AuthorizedSession
    /\ updaterReady
    /\ updatePhase = "idle"
    /\ ~relaunchCommitted
    /\ updatePhase' = "checking"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ archiveVerified' = FALSE
    /\ lastOutcome' = "none"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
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
        stagedVersion, requestedVersion, archiveVerified, updatePhase,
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
        requestedVersion, archiveVerified,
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
        requestedVersion, archiveVerified,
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
        stagedVersion, requestedVersion, archiveVerified, updatePhase,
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
        stagedVersion, requestedVersion, archiveVerified, updatePhase,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

FailAdminAuth ==
    /\ AuthorizedSession
    /\ updatePhase \in {"available", "extracting"}
    /\ adminAuthRequired
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ archiveVerified' = FALSE
    /\ lastOutcome' = "requiresAdminAuth"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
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
    /\ updatePhase' = "downloading"
    /\ lastOutcome' = "none"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        stagedVersion, archiveVerified,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

FinishDownloadAndExtract(verified) ==
    /\ verified \in BOOLEAN
    /\ AuthorizedSession
    /\ updaterReady
    /\ VersionMatched
    /\ updatePhase = "downloading"
    /\ updatePhase' = "extracting"
    /\ archiveVerified' = verified
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        stagedVersion, requestedVersion,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason, lastOutcome,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

RejectInvalidSignature ==
    /\ updatePhase = "extracting"
    /\ ~archiveVerified
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ archiveVerified' = FALSE
    /\ lastOutcome' = "signatureInvalid"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

CommitRelaunch ==
    /\ AuthorizedSession
    /\ updaterReady
    /\ VersionMatched
    /\ archiveVerified
    /\ ~adminAuthRequired
    /\ updatePhase = "extracting"
    /\ ~relaunchCommitted
    /\ relaunchAuditLogged' = TRUE
    /\ relaunchAuthorizedAtCommit' = TRUE
    /\ relaunchCommitted' = TRUE
    /\ updatePhase' = "relaunching"
    /\ sessionActive' = FALSE
    /\ sessionClosedForUpdate' = TRUE
    /\ emittedRevokeReason' = IF featureNegotiated THEN "hostUpdating" ELSE "hostStopped"
    /\ lastOutcome' = "relaunched"
    /\ clientReconnectActive' = (~clientBackgroundedOrLocked /\ ~clientDisconnected)
    /\ UNCHANGED <<
        welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        stagedVersion, requestedVersion, archiveVerified,
        clientBackgroundedOrLocked, clientDisconnected
       >>

CancelUpdate ==
    /\ updatePhase \in {"checking", "available", "downloading", "extracting"}
    /\ ~relaunchCommitted
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ archiveVerified' = FALSE
    /\ lastOutcome' = "cancelled"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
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
    /\ archiveVerified' = FALSE
    /\ lastOutcome' = "viewOnlyDenied"
    /\ UNCHANGED <<
        sessionActive, welcomeSent, featureNegotiated, arbiterSynced,
        updaterReady, adminAuthRequired,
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
    /\ archiveVerified' = FALSE
    /\ UNCHANGED <<
        welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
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
    /\ archiveVerified' = FALSE
    /\ UNCHANGED <<
        welcomeSent, featureNegotiated, arbiterSynced, viewOnly,
        accessibilityTrusted, updaterReady, adminAuthRequired,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason, lastOutcome,
        clientReconnectActive, clientBackgroundedOrLocked, clientDisconnected
       >>

FinishHostRelaunchWithoutAutoReconnect ==
    /\ relaunchCommitted
    /\ ~clientReconnectActive
    /\ relaunchCommitted' = FALSE
    /\ sessionClosedForUpdate' = FALSE
    /\ relaunchAuditLogged' = FALSE
    /\ relaunchAuthorizedAtCommit' = FALSE
    /\ updatePhase' = "idle"
    /\ stagedVersion' = "none"
    /\ requestedVersion' = "none"
    /\ archiveVerified' = FALSE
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
        stagedVersion, requestedVersion, archiveVerified, updatePhase,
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
        stagedVersion, requestedVersion, archiveVerified, updatePhase,
        relaunchAuditLogged, relaunchAuthorizedAtCommit, relaunchCommitted,
        sessionClosedForUpdate, emittedRevokeReason, lastOutcome,
        clientBackgroundedOrLocked
       >>

CompletePostUpdateReconnect ==
    /\ relaunchCommitted
    /\ clientReconnectActive
    /\ ~clientBackgroundedOrLocked
    /\ ~clientDisconnected
    /\ relaunchCommitted' = FALSE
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
    /\ archiveVerified' = FALSE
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
    \/ \E ok \in BOOLEAN : FinishDownloadAndExtract(ok)
    \/ RejectInvalidSignature
    \/ CommitRelaunch
    \/ CancelUpdate
    \/ RevokeAccessibilityOrForceViewOnly
    \/ EmitLegacyHostStopped
    \/ CloseSession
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
    /\ archiveVerified \in BOOLEAN
    /\ updatePhase \in Phases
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
    (updatePhase \in {"downloading", "extracting", "installing"}) =>
        (AuthorizedSession /\ updaterReady /\ VersionMatched /\ ~adminAuthRequired)

NoRelaunchWithoutVerifiedArchive ==
    relaunchCommitted =>
        (archiveVerified /\ ~adminAuthRequired /\ relaunchAuditLogged /\ relaunchAuthorizedAtCommit /\ sessionClosedForUpdate)

AdminAuthOrCancelSafe ==
    (lastOutcome \in {"requiresAdminAuth", "cancelled", "viewOnlyDenied"}) =>
        (updatePhase = "idle" /\ ~relaunchCommitted)

BackwardsCompatibleRevokeReason ==
    (emittedRevokeReason = "hostUpdating") => featureNegotiated

ClientReconnectCancellable ==
    (clientBackgroundedOrLocked \/ clientDisconnected) => ~clientReconnectActive

====
