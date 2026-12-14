---- MODULE ClientLegalLinks ----
VARIABLES
    termsURLValid,
    privacyURLValid,
    upgradeHasTerms,
    upgradeHasPrivacy,
    securityHasPrivacy,
    planHasTerms,
    planHasPrivacy,
    catalogLocalized,
    privacyPagePresent,
    sitemapHasPrivacy,
    ownerLegalApproved,
    phase

vars == <<termsURLValid, privacyURLValid, upgradeHasTerms, upgradeHasPrivacy, securityHasPrivacy, planHasTerms, planHasPrivacy, catalogLocalized, privacyPagePresent, sitemapHasPrivacy, ownerLegalApproved, phase>>

Init ==
    /\ termsURLValid \in BOOLEAN
    /\ privacyURLValid \in BOOLEAN
    /\ catalogLocalized \in BOOLEAN
    /\ privacyPagePresent \in BOOLEAN
    /\ sitemapHasPrivacy \in BOOLEAN
    /\ upgradeHasTerms = FALSE
    /\ upgradeHasPrivacy = FALSE
    /\ securityHasPrivacy = FALSE
    /\ planHasTerms = FALSE
    /\ planHasPrivacy = FALSE
    /\ ownerLegalApproved = FALSE
    /\ phase = "draft"

RenderUpgradeSheet ==
    /\ phase = "draft"
    /\ termsURLValid
    /\ privacyURLValid
    /\ upgradeHasTerms' = TRUE
    /\ upgradeHasPrivacy' = TRUE
    /\ phase' = "upgrade_checked"
    /\ UNCHANGED <<termsURLValid, privacyURLValid, securityHasPrivacy, planHasTerms, planHasPrivacy, catalogLocalized, privacyPagePresent, sitemapHasPrivacy, ownerLegalApproved>>

RenderSettingsLegalSections ==
    /\ phase = "upgrade_checked"
    /\ termsURLValid
    /\ privacyURLValid
    /\ securityHasPrivacy' = TRUE
    /\ planHasTerms' = TRUE
    /\ planHasPrivacy' = TRUE
    /\ phase' = "settings_checked"
    /\ UNCHANGED <<termsURLValid, privacyURLValid, upgradeHasTerms, upgradeHasPrivacy, catalogLocalized, privacyPagePresent, sitemapHasPrivacy, ownerLegalApproved>>

VerifyDraftPrivacyPage ==
    /\ phase = "settings_checked"
    /\ privacyPagePresent
    /\ sitemapHasPrivacy
    /\ catalogLocalized
    /\ phase' = "awaiting_owner_approval"
    /\ UNCHANGED <<termsURLValid, privacyURLValid, upgradeHasTerms, upgradeHasPrivacy, securityHasPrivacy, planHasTerms, planHasPrivacy, catalogLocalized, privacyPagePresent, sitemapHasPrivacy, ownerLegalApproved>>

ApproveLegalText ==
    /\ phase = "awaiting_owner_approval"
    /\ ~ownerLegalApproved
    /\ ownerLegalApproved' = TRUE
    /\ UNCHANGED <<termsURLValid, privacyURLValid, upgradeHasTerms, upgradeHasPrivacy, securityHasPrivacy, planHasTerms, planHasPrivacy, catalogLocalized, privacyPagePresent, sitemapHasPrivacy, phase>>

MergeRelease ==
    /\ phase = "awaiting_owner_approval"
    /\ ownerLegalApproved
    /\ phase' = "merged"
    /\ UNCHANGED <<termsURLValid, privacyURLValid, upgradeHasTerms, upgradeHasPrivacy, securityHasPrivacy, planHasTerms, planHasPrivacy, catalogLocalized, privacyPagePresent, sitemapHasPrivacy, ownerLegalApproved>>

Stutter == UNCHANGED vars

Next ==
    \/ RenderUpgradeSheet
    \/ RenderSettingsLegalSections
    \/ VerifyDraftPrivacyPage
    \/ ApproveLegalText
    \/ MergeRelease
    \/ Stutter

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ termsURLValid \in BOOLEAN
    /\ privacyURLValid \in BOOLEAN
    /\ upgradeHasTerms \in BOOLEAN
    /\ upgradeHasPrivacy \in BOOLEAN
    /\ securityHasPrivacy \in BOOLEAN
    /\ planHasTerms \in BOOLEAN
    /\ planHasPrivacy \in BOOLEAN
    /\ catalogLocalized \in BOOLEAN
    /\ privacyPagePresent \in BOOLEAN
    /\ sitemapHasPrivacy \in BOOLEAN
    /\ ownerLegalApproved \in BOOLEAN
    /\ phase \in {"draft", "upgrade_checked", "settings_checked", "awaiting_owner_approval", "merged"}

UpgradeSheetLegalComplete ==
    phase \in {"upgrade_checked", "settings_checked", "awaiting_owner_approval", "merged"} =>
        /\ upgradeHasTerms
        /\ upgradeHasPrivacy
        /\ termsURLValid
        /\ privacyURLValid

SettingsLegalComplete ==
    phase \in {"settings_checked", "awaiting_owner_approval", "merged"} =>
        /\ securityHasPrivacy
        /\ planHasTerms
        /\ planHasPrivacy
        /\ termsURLValid
        /\ privacyURLValid

MergeRequiresApprovalAndSite ==
    phase = "merged" =>
        /\ ownerLegalApproved
        /\ privacyPagePresent
        /\ sitemapHasPrivacy
        /\ catalogLocalized
        /\ upgradeHasTerms
        /\ upgradeHasPrivacy
        /\ securityHasPrivacy
        /\ planHasTerms
        /\ planHasPrivacy
        /\ termsURLValid
        /\ privacyURLValid

====
