---- MODULE HostThirdPartyNotices ----
VARIABLES
    goRuntimeCovered,
    darwinGoModulesCovered,
    sparkleCovered,
    cloudflaredCovered,
    appBundleHasJSON,
    appBundleHasText,
    dmgHasText,
    zipHasText,
    settingsDisplaysNotices,
    phase

vars == <<goRuntimeCovered, darwinGoModulesCovered, sparkleCovered, cloudflaredCovered, appBundleHasJSON, appBundleHasText, dmgHasText, zipHasText, settingsDisplaysNotices, phase>>

CatalogComplete ==
    /\ goRuntimeCovered
    /\ darwinGoModulesCovered
    /\ sparkleCovered
    /\ cloudflaredCovered

Init ==
    /\ goRuntimeCovered \in BOOLEAN
    /\ darwinGoModulesCovered \in BOOLEAN
    /\ sparkleCovered \in BOOLEAN
    /\ cloudflaredCovered \in BOOLEAN
    /\ appBundleHasJSON = FALSE
    /\ appBundleHasText = FALSE
    /\ dmgHasText = FALSE
    /\ zipHasText = FALSE
    /\ settingsDisplaysNotices = FALSE
    /\ phase = "draft"

BundleApp ==
    /\ phase = "draft"
    /\ appBundleHasJSON' \in BOOLEAN
    /\ phase' = "bundled"
    /\ UNCHANGED <<goRuntimeCovered, darwinGoModulesCovered, sparkleCovered, cloudflaredCovered, appBundleHasText, dmgHasText, zipHasText, settingsDisplaysNotices>>

OpenSettingsNotices ==
    /\ phase \in {"bundled", "packaged"}
    /\ appBundleHasJSON
    /\ settingsDisplaysNotices' = TRUE
    /\ UNCHANGED <<goRuntimeCovered, darwinGoModulesCovered, sparkleCovered, cloudflaredCovered, appBundleHasJSON, appBundleHasText, dmgHasText, zipHasText, phase>>

PackageArtifacts ==
    /\ phase = "bundled"
    /\ appBundleHasJSON
    /\ goRuntimeCovered
    /\ darwinGoModulesCovered
    /\ sparkleCovered
    /\ cloudflaredCovered
    /\ appBundleHasText' = TRUE
    /\ zipHasText' = TRUE
    /\ dmgHasText' = TRUE
    /\ phase' = "packaged"
    /\ UNCHANGED <<goRuntimeCovered, darwinGoModulesCovered, sparkleCovered, cloudflaredCovered, appBundleHasJSON, settingsDisplaysNotices>>

RejectIncomplete ==
    /\ phase = "bundled"
    /\ ~CatalogComplete
    /\ phase' = "rejected"
    /\ UNCHANGED <<goRuntimeCovered, darwinGoModulesCovered, sparkleCovered, cloudflaredCovered, appBundleHasJSON, appBundleHasText, dmgHasText, zipHasText, settingsDisplaysNotices>>

Stutter == UNCHANGED vars

Next ==
    \/ BundleApp
    \/ OpenSettingsNotices
    \/ PackageArtifacts
    \/ RejectIncomplete
    \/ Stutter

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ goRuntimeCovered \in BOOLEAN
    /\ darwinGoModulesCovered \in BOOLEAN
    /\ sparkleCovered \in BOOLEAN
    /\ cloudflaredCovered \in BOOLEAN
    /\ appBundleHasJSON \in BOOLEAN
    /\ appBundleHasText \in BOOLEAN
    /\ dmgHasText \in BOOLEAN
    /\ zipHasText \in BOOLEAN
    /\ settingsDisplaysNotices \in BOOLEAN
    /\ phase \in {"draft", "bundled", "packaged", "rejected"}

PackagedArtifactsComplete ==
    phase = "packaged" =>
        /\ CatalogComplete
        /\ appBundleHasJSON
        /\ appBundleHasText
        /\ dmgHasText
        /\ zipHasText

SettingsReadsBundledJSON ==
    settingsDisplaysNotices => appBundleHasJSON

====
