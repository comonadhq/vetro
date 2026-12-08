---- MODULE HostCareSafety ----
EXTENDS Naturals, FiniteSets

Sessions == {1, 2}
PreviewIds == {1, 2}
AllowedEntries == {"e1", "e2"}
ProtectedEntries == {"p1"}
AllEntries == AllowedEntries \cup ProtectedEntries
MaxAudit == 4
MaxGen == 3

VARIABLES
    activeSession,
    negotiated,
    inputEnabled,
    confirmGeneration,
    latestPreviewId,
    latestPreviewSession,
    latestPreviewEntries,
    olderPreviewEntries,
    inFlightConfirm,
    inFlightSession,
    inFlightGeneration,
    inFlightEntries,
    inFlightRevoked,
    policyValid,
    removed,
    authorizedRemoved,
    prevRemoved,
    lastOp,
    auditCount

vars == <<
    activeSession,
    negotiated,
    inputEnabled,
    confirmGeneration,
    latestPreviewId,
    latestPreviewSession,
    latestPreviewEntries,
    olderPreviewEntries,
    inFlightConfirm,
    inFlightSession,
    inFlightGeneration,
    inFlightEntries,
    inFlightRevoked,
    policyValid,
    removed,
    authorizedRemoved,
    prevRemoved,
    lastOp,
    auditCount
>>

Init ==
    /\ activeSession = 0
    /\ negotiated = FALSE
    /\ inputEnabled = TRUE
    /\ confirmGeneration = 0
    /\ latestPreviewId = 0
    /\ latestPreviewSession = 0
    /\ latestPreviewEntries = {}
    /\ olderPreviewEntries = {}
    /\ inFlightConfirm = FALSE
    /\ inFlightSession = 0
    /\ inFlightGeneration = 0
    /\ inFlightEntries = {}
    /\ inFlightRevoked = FALSE
    /\ policyValid = AllowedEntries
    /\ removed = {}
    /\ authorizedRemoved = {}
    /\ prevRemoved = {}
    /\ lastOp = "none"
    /\ auditCount = 0

StartSession(s) ==
    /\ s \in Sessions
    /\ activeSession = 0
    /\ activeSession' = s
    /\ negotiated' = FALSE
    /\ latestPreviewId' = 0
    /\ latestPreviewSession' = 0
    /\ latestPreviewEntries' = {}
    /\ olderPreviewEntries' = {}
    /\ prevRemoved' = removed
    /\ lastOp' = "none"
    /\ UNCHANGED <<
        inputEnabled, confirmGeneration,
        inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries, inFlightRevoked,
        policyValid, removed, authorizedRemoved, auditCount
       >>

CompleteHello ==
    /\ activeSession # 0
    /\ ~negotiated
    /\ negotiated' = TRUE
    /\ prevRemoved' = removed
    /\ lastOp' = "none"
    /\ UNCHANGED <<
        activeSession, inputEnabled, confirmGeneration,
        latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries,
        inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries, inFlightRevoked,
        policyValid, removed, authorizedRemoved, auditCount
       >>

EndSession ==
    /\ activeSession # 0
    /\ confirmGeneration < MaxGen
    /\ activeSession' = 0
    /\ negotiated' = FALSE
    /\ confirmGeneration' = confirmGeneration + 1
    /\ olderPreviewEntries' = IF latestPreviewId # 0 THEN latestPreviewEntries ELSE olderPreviewEntries
    /\ latestPreviewId' = 0
    /\ latestPreviewSession' = 0
    /\ latestPreviewEntries' = {}
    /\ inFlightRevoked' = IF inFlightConfirm THEN TRUE ELSE inFlightRevoked
    /\ prevRemoved' = removed
    /\ lastOp' = "none"
    /\ UNCHANGED <<
        inputEnabled,
        inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries,
        policyValid, removed, authorizedRemoved, auditCount
       >>

ToggleViewOnly ==
    IF inputEnabled THEN
        /\ confirmGeneration < MaxGen
        /\ inputEnabled' = FALSE
        /\ confirmGeneration' = confirmGeneration + 1
        /\ olderPreviewEntries' = IF latestPreviewId # 0 THEN latestPreviewEntries ELSE olderPreviewEntries
        /\ latestPreviewId' = 0
        /\ latestPreviewSession' = 0
        /\ latestPreviewEntries' = {}
        /\ inFlightRevoked' = IF inFlightConfirm THEN TRUE ELSE inFlightRevoked
        /\ prevRemoved' = removed
        /\ lastOp' = "none"
        /\ UNCHANGED <<
            activeSession, negotiated,
            inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries,
            policyValid, removed, authorizedRemoved, auditCount
           >>
    ELSE
        /\ inputEnabled' = TRUE
        /\ prevRemoved' = removed
        /\ lastOp' = "none"
        /\ UNCHANGED <<
            activeSession, negotiated, confirmGeneration,
            latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries,
            inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries, inFlightRevoked,
            policyValid, removed, authorizedRemoved, auditCount
           >>

FlipEntryPolicy(e) ==
    /\ e \in AllowedEntries
    /\ policyValid' = IF e \in policyValid THEN policyValid \ {e} ELSE policyValid \cup {e}
    /\ prevRemoved' = removed
    /\ lastOp' = "none"
    /\ UNCHANGED <<
        activeSession, negotiated, inputEnabled, confirmGeneration,
        latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries,
        inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries, inFlightRevoked,
        removed, authorizedRemoved, auditCount
       >>

CreatePreview(pid, subset) ==
    /\ activeSession # 0
    /\ negotiated
    /\ inputEnabled
    /\ ~inFlightConfirm
    /\ pid \in PreviewIds
    /\ pid > latestPreviewId
    /\ subset \in SUBSET AllowedEntries
    /\ subset # {}
    /\ auditCount < MaxAudit
    /\ olderPreviewEntries' = IF latestPreviewId # 0 THEN latestPreviewEntries ELSE olderPreviewEntries
    /\ latestPreviewId' = pid
    /\ latestPreviewSession' = activeSession
    /\ latestPreviewEntries' = subset
    /\ prevRemoved' = removed
    /\ lastOp' = "preview"
    /\ auditCount' = auditCount + 1
    /\ UNCHANGED <<
        activeSession, negotiated, inputEnabled, confirmGeneration,
        inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries, inFlightRevoked,
        policyValid, removed, authorizedRemoved
       >>

StartConfirmNewestPreview ==
    /\ activeSession # 0
    /\ negotiated
    /\ inputEnabled
    /\ ~inFlightConfirm
    /\ latestPreviewId # 0
    /\ latestPreviewSession = activeSession
    /\ auditCount < MaxAudit
    /\ inFlightConfirm' = TRUE
    /\ inFlightSession' = activeSession
    /\ inFlightGeneration' = confirmGeneration
    /\ inFlightEntries' = latestPreviewEntries
    /\ inFlightRevoked' = FALSE
    /\ latestPreviewId' = 0
    /\ latestPreviewSession' = 0
    /\ latestPreviewEntries' = {}
    /\ prevRemoved' = removed
    /\ lastOp' = "confirm_start"
    /\ UNCHANGED <<
        activeSession, negotiated, inputEnabled, confirmGeneration,
        olderPreviewEntries, policyValid, removed, authorizedRemoved, auditCount
       >>

CommitInFlightConfirm ==
    /\ inFlightConfirm
    /\ activeSession # 0
    /\ activeSession = inFlightSession
    /\ negotiated
    /\ inputEnabled
    /\ confirmGeneration = inFlightGeneration
    /\ ~inFlightRevoked
    /\ auditCount < MaxAudit
    /\ LET toRemove == inFlightEntries \cap policyValid IN
        /\ removed' = removed \cup toRemove
        /\ authorizedRemoved' = authorizedRemoved \cup toRemove
        /\ prevRemoved' = removed
        /\ inFlightConfirm' = FALSE
        /\ inFlightSession' = 0
        /\ inFlightGeneration' = 0
        /\ inFlightEntries' = {}
        /\ inFlightRevoked' = FALSE
        /\ lastOp' = "confirm_ok"
        /\ auditCount' = auditCount + 1
        /\ UNCHANGED <<
            activeSession, negotiated, inputEnabled, confirmGeneration,
            latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries,
            policyValid
           >>

AbortRevokedInFlightConfirm ==
    /\ inFlightConfirm
    /\ ~(activeSession # 0 /\ activeSession = inFlightSession /\ negotiated /\ inputEnabled /\ confirmGeneration = inFlightGeneration /\ ~inFlightRevoked)
    /\ auditCount < MaxAudit
    /\ prevRemoved' = removed
    /\ inFlightConfirm' = FALSE
    /\ inFlightSession' = 0
    /\ inFlightGeneration' = 0
    /\ inFlightEntries' = {}
    /\ inFlightRevoked' = FALSE
    /\ lastOp' = "confirm_aborted"
    /\ auditCount' = auditCount + 1
    /\ UNCHANGED <<
        activeSession, negotiated, inputEnabled, confirmGeneration,
        latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries,
        policyValid, removed, authorizedRemoved
       >>

ConfirmStalePreview(pid) ==
    /\ activeSession # 0
    /\ negotiated
    /\ inputEnabled
    /\ pid \in PreviewIds
    /\ (latestPreviewId = 0 \/ pid # latestPreviewId \/ latestPreviewSession # activeSession)
    /\ auditCount < MaxAudit
    /\ prevRemoved' = removed
    /\ lastOp' = "confirm_stale"
    /\ auditCount' = auditCount + 1
    /\ UNCHANGED <<
        activeSession, negotiated, inputEnabled, confirmGeneration,
        latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries,
        inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries, inFlightRevoked,
        policyValid, removed, authorizedRemoved
       >>

CancelPreview(pid) ==
    /\ activeSession # 0
    /\ negotiated
    /\ inputEnabled
    /\ pid \in PreviewIds
    /\ auditCount < MaxAudit
    /\ olderPreviewEntries' = IF pid = latestPreviewId /\ latestPreviewSession = activeSession THEN latestPreviewEntries ELSE olderPreviewEntries
    /\ latestPreviewId' = IF pid = latestPreviewId /\ latestPreviewSession = activeSession THEN 0 ELSE latestPreviewId
    /\ latestPreviewSession' = IF pid = latestPreviewId /\ latestPreviewSession = activeSession THEN 0 ELSE latestPreviewSession
    /\ latestPreviewEntries' = IF pid = latestPreviewId /\ latestPreviewSession = activeSession THEN {} ELSE latestPreviewEntries
    /\ prevRemoved' = removed
    /\ lastOp' = "cancel"
    /\ auditCount' = auditCount + 1
    /\ UNCHANGED <<
        activeSession, negotiated, inputEnabled, confirmGeneration,
        inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries, inFlightRevoked,
        policyValid, removed, authorizedRemoved
       >>

RefuseViewOnlyCare ==
    /\ activeSession # 0
    /\ negotiated
    /\ ~inputEnabled
    /\ auditCount < MaxAudit
    /\ prevRemoved' = removed
    /\ lastOp' = "refused_view_only"
    /\ auditCount' = auditCount + 1
    /\ UNCHANGED <<
        activeSession, negotiated, inputEnabled, confirmGeneration,
        latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries,
        inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries, inFlightRevoked,
        policyValid, removed, authorizedRemoved
       >>

RefusePreHandshakeCare ==
    /\ activeSession # 0
    /\ ~negotiated
    /\ auditCount < MaxAudit
    /\ prevRemoved' = removed
    /\ lastOp' = "refused_pre_handshake"
    /\ auditCount' = auditCount + 1
    /\ UNCHANGED <<
        activeSession, negotiated, inputEnabled, confirmGeneration,
        latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries,
        inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries, inFlightRevoked,
        policyValid, removed, authorizedRemoved
       >>

RefuseProtectedCare ==
    /\ activeSession # 0
    /\ negotiated
    /\ inputEnabled
    /\ auditCount < MaxAudit
    /\ prevRemoved' = removed
    /\ lastOp' = "refused_protected"
    /\ auditCount' = auditCount + 1
    /\ UNCHANGED <<
        activeSession, negotiated, inputEnabled, confirmGeneration,
        latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries,
        inFlightConfirm, inFlightSession, inFlightGeneration, inFlightEntries, inFlightRevoked,
        policyValid, removed, authorizedRemoved
       >>

Next ==
    \/ \E s \in Sessions : StartSession(s)
    \/ CompleteHello
    \/ EndSession
    \/ ToggleViewOnly
    \/ \E e \in AllowedEntries : FlipEntryPolicy(e)
    \/ \E pid \in PreviewIds, subset \in SUBSET AllowedEntries : CreatePreview(pid, subset)
    \/ StartConfirmNewestPreview
    \/ CommitInFlightConfirm
    \/ AbortRevokedInFlightConfirm
    \/ \E pid \in PreviewIds : ConfirmStalePreview(pid)
    \/ \E pid \in PreviewIds : CancelPreview(pid)
    \/ RefuseViewOnlyCare
    \/ RefusePreHandshakeCare
    \/ RefuseProtectedCare

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ activeSession \in (Sessions \cup {0})
    /\ negotiated \in BOOLEAN
    /\ inputEnabled \in BOOLEAN
    /\ confirmGeneration \in 0..MaxGen
    /\ latestPreviewId \in (PreviewIds \cup {0})
    /\ latestPreviewSession \in (Sessions \cup {0})
    /\ latestPreviewEntries \subseteq AllowedEntries
    /\ olderPreviewEntries \subseteq AllowedEntries
    /\ inFlightConfirm \in BOOLEAN
    /\ inFlightSession \in (Sessions \cup {0})
    /\ inFlightGeneration \in 0..MaxGen
    /\ inFlightEntries \subseteq AllowedEntries
    /\ inFlightRevoked \in BOOLEAN
    /\ policyValid \subseteq AllowedEntries
    /\ removed \subseteq AllEntries
    /\ authorizedRemoved \subseteq AllowedEntries
    /\ prevRemoved \subseteq AllEntries
    /\ lastOp \in {
        "none",
        "preview",
        "confirm_start",
        "confirm_ok",
        "confirm_aborted",
        "confirm_stale",
        "cancel",
        "refused_view_only",
        "refused_pre_handshake",
        "refused_protected"
       }
    /\ auditCount \in 0..MaxAudit

ConfirmRemovesOnlyNewestPreview ==
    /\ (removed \subseteq authorizedRemoved)
    /\ (removed \cap ProtectedEntries = {})
    /\ (latestPreviewId # 0 => (latestPreviewSession = activeSession /\ negotiated /\ inputEnabled))

RefusalRemovesNothing ==
    (lastOp \in {
        "preview",
        "confirm_start",
        "confirm_aborted",
        "confirm_stale",
        "cancel",
        "refused_view_only",
        "refused_pre_handshake",
        "refused_protected"
    }) => (removed = prevRemoved)

====
