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
    ipadOrientationsComplete

vars == <<
    stage,
    buildConfig,
    signingIdentity,
    developmentTeamSet,
    buildNumberValid,
    packageResolvedInstalled,
    trackedTreeClean,
    appIconCompiled,
    ipadOrientationsComplete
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

RejectInvalidBuildNumber ==
    /\ stage = "cloned"
    /\ stage' = "rejected"
    /\ buildNumberValid' = FALSE
    /\ UNCHANGED <<buildConfig, signingIdentity, developmentTeamSet, packageResolvedInstalled, trackedTreeClean, appIconCompiled, ipadOrientationsComplete>>

GenerateProject ==
    /\ stage = "cloned"
    /\ stage' = "generated"
    /\ buildNumberValid' = TRUE
    /\ packageResolvedInstalled' = TRUE
    /\ trackedTreeClean' = TRUE
    /\ UNCHANGED <<buildConfig, signingIdentity, developmentTeamSet, appIconCompiled, ipadOrientationsComplete>>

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
    /\ UNCHANGED <<buildNumberValid, packageResolvedInstalled, trackedTreeClean>>

BuildDebug ==
    /\ stage = "generated"
    /\ stage' = "archived"
    /\ buildConfig' = "debug"
    /\ signingIdentity' = "adhoc"
    /\ developmentTeamSet' = FALSE
    /\ appIconCompiled' = TRUE
    /\ ipadOrientationsComplete' = TRUE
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

====
