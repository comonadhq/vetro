---- MODULE AppIntentsMetadataCompliance ----
EXTENDS FiniteSets

Targets == {"client", "widgets"}
Locales == {"enGB", "ja", "zhHans"}
Surfaces == {"intentMeta", "appShortcuts", "intentLocalizations", "ssuTraining"}
TermStates == {"unset", "cleanHost", "forbiddenMac", "forbiddenPlaceholder", "missingKey"}

VARIABLES
    phase,
    metadataTerm,
    auditResult,
    uploadResult

vars == <<phase, metadataTerm, auditResult, uploadResult>>

SurfaceApplies(t, s) ==
    \/ t = "client"
    \/ (t = "widgets" /\ s \in {"intentMeta", "intentLocalizations"})

AllApplicableClean ==
    \A t \in Targets, s \in Surfaces, l \in Locales :
        SurfaceApplies(t, s) => metadataTerm[<<t, s, l>>] = "cleanHost"

HasViolation ==
    \E t \in Targets, s \in Surfaces, l \in Locales :
        /\ SurfaceApplies(t, s)
        /\ metadataTerm[<<t, s, l>>] \in {"forbiddenMac", "forbiddenPlaceholder", "missingKey"}

TypeOK ==
    /\ phase \in {"init", "extracted", "audited", "uploaded"}
    /\ metadataTerm \in [(Targets \X Surfaces \X Locales) -> TermStates]
    /\ auditResult \in {"pending", "passed", "rejected"}
    /\ uploadResult \in {"pending", "accepted", "blocked"}

Init ==
    /\ phase = "init"
    /\ metadataTerm = [k \in (Targets \X Surfaces \X Locales) |-> "unset"]
    /\ auditResult = "pending"
    /\ uploadResult = "pending"

ExtractCleanMetadata ==
    /\ phase = "init"
    /\ phase' = "extracted"
    /\ metadataTerm' = [k \in (Targets \X Surfaces \X Locales) |->
        IF SurfaceApplies(k[1], k[2]) THEN "cleanHost" ELSE "unset"]
    /\ UNCHANGED <<auditResult, uploadResult>>

ExtractDefectiveCandidate ==
    /\ phase = "init"
    /\ \E bt \in Targets, bs \in Surfaces, bl \in Locales, defect \in {"forbiddenMac", "forbiddenPlaceholder", "missingKey"} :
        /\ SurfaceApplies(bt, bs)
        /\ phase' = "extracted"
        /\ metadataTerm' = [k \in (Targets \X Surfaces \X Locales) |->
            IF k = <<bt, bs, bl>> THEN defect
            ELSE IF SurfaceApplies(k[1], k[2]) THEN "cleanHost"
            ELSE "unset"]
        /\ UNCHANGED <<auditResult, uploadResult>>

RunReleaseAudit ==
    /\ phase = "extracted"
    /\ phase' = "audited"
    /\ auditResult' = IF AllApplicableClean THEN "passed" ELSE "rejected"
    /\ UNCHANGED <<metadataTerm, uploadResult>>

SubmitToAppStore ==
    /\ phase = "audited"
    /\ phase' = "uploaded"
    /\ uploadResult' = IF auditResult = "passed" THEN "accepted" ELSE "blocked"
    /\ UNCHANGED <<metadataTerm, auditResult>>

Stutter ==
    /\ phase = "uploaded"
    /\ UNCHANGED vars

Next ==
    \/ ExtractCleanMetadata
    \/ ExtractDefectiveCandidate
    \/ RunReleaseAudit
    \/ SubmitToAppStore
    \/ Stutter

Spec == Init /\ [][Next]_vars

NoForbiddenTermAccepted ==
    uploadResult = "accepted" => AllApplicableClean

AuditRejectsEveryViolation ==
    (phase \in {"audited", "uploaded"} /\ HasViolation) =>
        /\ auditResult = "rejected"
        /\ uploadResult /= "accepted"

====
