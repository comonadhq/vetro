---- MODULE XcodeCloudReleaseConfig ----
EXTENDS Naturals

VARIABLES
    stage,
    buildConfig,
    signingIdentity,
    developmentTeamSet,
    buildNumberValid,
    packageResolvedInstalled,
    trackedTreeClean,
    appIconCompiled,
    ipadOrientationsComplete,
    clientVersionIsOnePointZero,
    privacyManifestBundled,
    thirdPartyNoticesComplete,
    noticeAuditExcluded,
    testBootstrapExcluded

vars == <<
    stage,
    buildConfig,
    signingIdentity,
    developmentTeamSet,
    buildNumberValid,
    packageResolvedInstalled,
    trackedTreeClean,
    appIconCompiled,
    ipadOrientationsComplete,
    clientVersionIsOnePointZero,
    privacyManifestBundled,
    thirdPartyNoticesComplete,
    noticeAuditExcluded,
    testBootstrapExcluded
>>

TypeOK ==
    /\ stage \in {"cloned", "generated", "archived", "rejected"}
    /\ buildConfig \in {"none", "debug", "release"}
    /\ signingIdentity \in {"none", "adhoc", "apple_dev"}
    /\ developmentTeamSet \in BOOLEAN
    /\ buildNumberValid \in BOOLEAN
    /\ packageResolvedInstalled \in BOOLEAN
    /\ trackedTreeClean \in BOOLEAN
    /\ appIconCompiled \in BOOLEAN
    /\ ipadOrientationsComplete \in BOOLEAN
    /\ clientVersionIsOnePointZero \in BOOLEAN
    /\ privacyManifestBundled \in BOOLEAN
    /\ thirdPartyNoticesComplete \in BOOLEAN
    /\ noticeAuditExcluded \in BOOLEAN
    /\ testBootstrapExcluded \in BOOLEAN

Init ==
    /\ stage = "cloned"
    /\ buildConfig = "none"
    /\ signingIdentity = "none"
    /\ developmentTeamSet = FALSE
    /\ buildNumberValid = FALSE
    /\ packageResolvedInstalled = FALSE
    /\ trackedTreeClean = TRUE
    /\ appIconCompiled = FALSE
    /\ ipadOrientationsComplete = FALSE
    /\ clientVersionIsOnePointZero = FALSE
    /\ privacyManifestBundled = FALSE
    /\ thirdPartyNoticesComplete = FALSE
    /\ noticeAuditExcluded = FALSE
    /\ testBootstrapExcluded = FALSE

RejectInvalidBuildNumber ==
    /\ stage = "cloned"
    /\ stage' = "rejected"
    /\ buildNumberValid' = FALSE
    /\ UNCHANGED <<buildConfig, signingIdentity, developmentTeamSet, packageResolvedInstalled, trackedTreeClean, appIconCompiled, ipadOrientationsComplete, clientVersionIsOnePointZero, privacyManifestBundled, thirdPartyNoticesComplete, noticeAuditExcluded, testBootstrapExcluded>>

GenerateProject ==
    /\ stage = "cloned"
    /\ stage' = "generated"
    /\ buildNumberValid' = TRUE
    /\ packageResolvedInstalled' = TRUE
    /\ trackedTreeClean' = TRUE
    /\ UNCHANGED <<buildConfig, signingIdentity, developmentTeamSet, appIconCompiled, ipadOrientationsComplete, clientVersionIsOnePointZero, privacyManifestBundled, thirdPartyNoticesComplete, noticeAuditExcluded, testBootstrapExcluded>>

ArchiveRelease ==
    /\ stage = "generated"
    /\ buildNumberValid = TRUE
    /\ LET releaseIdentity == "apple_dev"
       IN /\ signingIdentity' = releaseIdentity
    /\ stage' = "archived"
    /\ buildConfig' = "release"
    /\ developmentTeamSet' = TRUE
    /\ appIconCompiled' = TRUE
    /\ ipadOrientationsComplete' = TRUE
    /\ clientVersionIsOnePointZero' = TRUE
    /\ privacyManifestBundled' = TRUE
    /\ thirdPartyNoticesComplete' = TRUE
    /\ noticeAuditExcluded' = TRUE
    /\ testBootstrapExcluded' = TRUE
    /\ UNCHANGED <<buildNumberValid, packageResolvedInstalled, trackedTreeClean>>

BuildDebug ==
    /\ stage = "generated"
    /\ stage' = "archived"
    /\ buildConfig' = "debug"
    /\ signingIdentity' = "adhoc"
    /\ developmentTeamSet' = FALSE
    /\ appIconCompiled' = TRUE
    /\ ipadOrientationsComplete' = TRUE
    /\ clientVersionIsOnePointZero' = TRUE
    /\ privacyManifestBundled' = TRUE
    /\ thirdPartyNoticesComplete' = TRUE
    /\ noticeAuditExcluded' = TRUE
    /\ testBootstrapExcluded' = FALSE
    /\ UNCHANGED <<buildNumberValid, packageResolvedInstalled, trackedTreeClean>>

Stutter == UNCHANGED vars

Next ==
    \/ RejectInvalidBuildNumber
    \/ GenerateProject
    \/ ArchiveRelease
    \/ BuildDebug
    \/ Stutter

Spec == Init /\ [][Next]_vars

NoAdHocIdentityInRelease ==
    buildConfig = "release" => (signingIdentity = "apple_dev" /\ developmentTeamSet = TRUE)

ValidBuildNumberRequired ==
    stage \in {"generated", "archived"} => (buildNumberValid = TRUE /\ trackedTreeClean = TRUE)

FrozenPackageResolutionReady ==
    stage \in {"generated", "archived"} => packageResolvedInstalled = TRUE

TestFlightMetadataComplete ==
    (stage = "archived" /\ buildConfig = "release") => (appIconCompiled = TRUE /\ ipadOrientationsComplete = TRUE)

ClientReleaseComplianceComplete ==
    (stage = "archived" /\ buildConfig = "release") =>
        (clientVersionIsOnePointZero = TRUE /\ privacyManifestBundled = TRUE /\ thirdPartyNoticesComplete = TRUE)

ClientReleaseIsolationComplete ==
    /\ (stage = "archived" /\ buildConfig \in {"debug", "release"}) => noticeAuditExcluded = TRUE
    /\ (stage = "archived" /\ buildConfig = "release") => testBootstrapExcluded = TRUE

====
