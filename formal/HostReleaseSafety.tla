---- MODULE HostReleaseSafety ----
EXTENDS Naturals

Channels == {"none", "stable", "beta"}
Builds == 0..3

VARIABLES
    inTests,
    feedIsHttps,
    keyIs32Bytes,
    sparkleStarted,
    lastStableBuild,
    lastBetaBuild,
    appcastHasStable,
    appcastHasBeta,
    stableCaskBuild,
    betaCaskBuild,
    pendingChannel,
    pendingBuild,
    appNotarizedStapled,
    archivesSignedHashed,
    slsaAttested,
    publishedUnverified

vars == <<
    inTests,
    feedIsHttps,
    keyIs32Bytes,
    sparkleStarted,
    lastStableBuild,
    lastBetaBuild,
    appcastHasStable,
    appcastHasBeta,
    stableCaskBuild,
    betaCaskBuild,
    pendingChannel,
    pendingBuild,
    appNotarizedStapled,
    archivesSignedHashed,
    slsaAttested,
    publishedUnverified
>>

Init ==
    /\ inTests \in BOOLEAN
    /\ feedIsHttps \in BOOLEAN
    /\ keyIs32Bytes \in BOOLEAN
    /\ sparkleStarted = FALSE
    /\ lastStableBuild = 0
    /\ lastBetaBuild = 0
    /\ appcastHasStable = FALSE
    /\ appcastHasBeta = FALSE
    /\ stableCaskBuild = 0
    /\ betaCaskBuild = 0
    /\ pendingChannel = "none"
    /\ pendingBuild = 0
    /\ appNotarizedStapled = FALSE
    /\ archivesSignedHashed = FALSE
    /\ slsaAttested = FALSE
    /\ publishedUnverified = FALSE

ConfigureHostUpdater ==
    /\ sparkleStarted' = (~inTests /\ feedIsHttps /\ keyIs32Bytes)
    /\ UNCHANGED <<inTests, feedIsHttps, keyIs32Bytes, lastStableBuild, lastBetaBuild, appcastHasStable, appcastHasBeta, stableCaskBuild, betaCaskBuild, pendingChannel, pendingBuild, appNotarizedStapled, archivesSignedHashed, slsaAttested, publishedUnverified>>

BeginStableRelease ==
    /\ pendingChannel = "none"
    /\ lastStableBuild < 3
    /\ pendingChannel' = "stable"
    /\ pendingBuild' = lastStableBuild + 1
    /\ appNotarizedStapled' = FALSE
    /\ archivesSignedHashed' = FALSE
    /\ slsaAttested' = FALSE
    /\ UNCHANGED <<inTests, feedIsHttps, keyIs32Bytes, sparkleStarted, lastStableBuild, lastBetaBuild, appcastHasStable, appcastHasBeta, stableCaskBuild, betaCaskBuild, publishedUnverified>>

BeginBetaRelease ==
    /\ pendingChannel = "none"
    /\ lastBetaBuild < 3
    /\ pendingChannel' = "beta"
    /\ pendingBuild' = lastBetaBuild + 1
    /\ appNotarizedStapled' = FALSE
    /\ archivesSignedHashed' = FALSE
    /\ slsaAttested' = FALSE
    /\ UNCHANGED <<inTests, feedIsHttps, keyIs32Bytes, sparkleStarted, lastStableBuild, lastBetaBuild, appcastHasStable, appcastHasBeta, stableCaskBuild, betaCaskBuild, publishedUnverified>>

NotarizeAndStapleApp ==
    /\ pendingChannel # "none"
    /\ ~appNotarizedStapled
    /\ appNotarizedStapled' = TRUE
    /\ UNCHANGED <<inTests, feedIsHttps, keyIs32Bytes, sparkleStarted, lastStableBuild, lastBetaBuild, appcastHasStable, appcastHasBeta, stableCaskBuild, betaCaskBuild, pendingChannel, pendingBuild, archivesSignedHashed, slsaAttested, publishedUnverified>>

FinalizeArchives ==
    /\ pendingChannel # "none"
    /\ appNotarizedStapled
    /\ ~archivesSignedHashed
    /\ archivesSignedHashed' = TRUE
    /\ UNCHANGED <<inTests, feedIsHttps, keyIs32Bytes, sparkleStarted, lastStableBuild, lastBetaBuild, appcastHasStable, appcastHasBeta, stableCaskBuild, betaCaskBuild, pendingChannel, pendingBuild, appNotarizedStapled, slsaAttested, publishedUnverified>>

AttestSLSA ==
    /\ pendingChannel # "none"
    /\ appNotarizedStapled
    /\ archivesSignedHashed
    /\ ~slsaAttested
    /\ slsaAttested' = TRUE
    /\ UNCHANGED <<inTests, feedIsHttps, keyIs32Bytes, sparkleStarted, lastStableBuild, lastBetaBuild, appcastHasStable, appcastHasBeta, stableCaskBuild, betaCaskBuild, pendingChannel, pendingBuild, appNotarizedStapled, archivesSignedHashed, publishedUnverified>>

PublishStableRelease ==
    /\ pendingChannel = "stable"
    /\ appNotarizedStapled
    /\ archivesSignedHashed
    /\ slsaAttested
    /\ publishedUnverified' = (publishedUnverified \/ ~(appNotarizedStapled /\ archivesSignedHashed /\ slsaAttested))
    /\ lastStableBuild' = pendingBuild
    /\ appcastHasStable' = TRUE
    /\ stableCaskBuild' = pendingBuild
    /\ pendingChannel' = "none"
    /\ pendingBuild' = 0
    /\ appNotarizedStapled' = FALSE
    /\ archivesSignedHashed' = FALSE
    /\ slsaAttested' = FALSE
    /\ UNCHANGED <<inTests, feedIsHttps, keyIs32Bytes, sparkleStarted, lastBetaBuild, appcastHasBeta, betaCaskBuild>>

PublishBetaRelease ==
    /\ pendingChannel = "beta"
    /\ appNotarizedStapled
    /\ archivesSignedHashed
    /\ slsaAttested
    /\ publishedUnverified' = (publishedUnverified \/ ~(appNotarizedStapled /\ archivesSignedHashed /\ slsaAttested))
    /\ lastBetaBuild' = pendingBuild
    /\ appcastHasBeta' = TRUE
    /\ betaCaskBuild' = pendingBuild
    /\ appcastHasStable' = appcastHasStable
    /\ stableCaskBuild' = stableCaskBuild
    /\ pendingChannel' = "none"
    /\ pendingBuild' = 0
    /\ appNotarizedStapled' = FALSE
    /\ archivesSignedHashed' = FALSE
    /\ slsaAttested' = FALSE
    /\ UNCHANGED <<inTests, feedIsHttps, keyIs32Bytes, sparkleStarted, lastStableBuild>>

Next ==
    \/ ConfigureHostUpdater
    \/ BeginStableRelease
    \/ BeginBetaRelease
    \/ NotarizeAndStapleApp
    \/ FinalizeArchives
    \/ AttestSLSA
    \/ PublishStableRelease
    \/ PublishBetaRelease

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ inTests \in BOOLEAN
    /\ feedIsHttps \in BOOLEAN
    /\ keyIs32Bytes \in BOOLEAN
    /\ sparkleStarted \in BOOLEAN
    /\ lastStableBuild \in Builds
    /\ lastBetaBuild \in Builds
    /\ appcastHasStable \in BOOLEAN
    /\ appcastHasBeta \in BOOLEAN
    /\ stableCaskBuild \in Builds
    /\ betaCaskBuild \in Builds
    /\ pendingChannel \in Channels
    /\ pendingBuild \in Builds
    /\ appNotarizedStapled \in BOOLEAN
    /\ archivesSignedHashed \in BOOLEAN
    /\ slsaAttested \in BOOLEAN
    /\ publishedUnverified \in BOOLEAN

UpdaterStartsOnlyWhenConfigured ==
    sparkleStarted => (~inTests /\ feedIsHttps /\ keyIs32Bytes)

StableAppcastPreservedAcrossBeta ==
    lastStableBuild > 0 => appcastHasStable

StableCaskNeverOverwrittenByBeta ==
    stableCaskBuild = lastStableBuild

AttestedAndStapledBeforePublish ==
    ~publishedUnverified /\ (slsaAttested => (appNotarizedStapled /\ archivesSignedHashed))

====
