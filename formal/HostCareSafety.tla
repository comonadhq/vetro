---- MODULE HostCareSafety ----
EXTENDS Naturals, FiniteSets

Sessions == {1, 2}
PreviewIds == {1, 2}
AllowedEntries == {"e1", "e2"}
ProtectedEntries == {"p1"}
AllEntries == AllowedEntries \cup ProtectedEntries
MaxAudit == 4

VARIABLES
    activeSession,
    negotiated,
    inputEnabled,
    latestPreviewId,
    latestPreviewSession,
    latestPreviewEntries,
    olderPreviewEntries,
    policyValid,
    removed,
    lastOp,
    lastRemoved,
    lastConfirmAllowed,
    auditCount

vars == <<
    activeSession,
    negotiated,
    inputEnabled,
    latestPreviewId,
    latestPreviewSession,
    latestPreviewEntries,
    olderPreviewEntries,
    policyValid,
    removed,
    lastOp,
    lastRemoved,
    lastConfirmAllowed,
    auditCount
>>

Init ==
    /\ activeSession = 0
    /\ negotiated = FALSE
    /\ inputEnabled = TRUE
    /\ latestPreviewId = 0
    /\ latestPreviewSession = 0
    /\ latestPreviewEntries = {}
    /\ olderPreviewEntries = {}
    /\ policyValid = AllowedEntries
    /\ removed = {}
    /\ lastOp = "none"
    /\ lastRemoved = {}
    /\ lastConfirmAllowed = {}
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
    /\ lastOp' = "none"
    /\ lastRemoved' = {}
    /\ lastConfirmAllowed' = {}
    /\ UNCHANGED <<inputEnabled, policyValid, removed, auditCount>>

CompleteHello ==
    /\ activeSession # 0
    /\ ~negotiated
    /\ negotiated' = TRUE
    /\ lastOp' = "none"
    /\ lastRemoved' = {}
    /\ lastConfirmAllowed' = {}
    /\ UNCHANGED <<activeSession, inputEnabled, latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries, policyValid, removed, auditCount>>

EndSession ==
    /\ activeSession # 0
    /\ activeSession' = 0
    /\ negotiated' = FALSE
    /\ latestPreviewId' = 0
    /\ latestPreviewSession' = 0
    /\ latestPreviewEntries' = {}
    /\ olderPreviewEntries' = {}
    /\ lastOp' = "none"
    /\ lastRemoved' = {}
    /\ lastConfirmAllowed' = {}
    /\ UNCHANGED <<inputEnabled, policyValid, removed, auditCount>>

ToggleViewOnly ==
    /\ inputEnabled' = ~inputEnabled
    /\ lastOp' = "none"
    /\ lastRemoved' = {}
    /\ lastConfirmAllowed' = {}
    /\ UNCHANGED <<activeSession, negotiated, latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries, policyValid, removed, auditCount>>

FlipEntryPolicy(e) ==
    /\ e \in AllowedEntries
    /\ policyValid' = IF e \in policyValid THEN policyValid \ {e} ELSE policyValid \cup {e}
    /\ lastOp' = "none"
    /\ lastRemoved' = {}
    /\ lastConfirmAllowed' = {}
    /\ UNCHANGED <<activeSession, negotiated, inputEnabled, latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries, removed, auditCount>>

CreatePreview(pid, subset) ==
    /\ activeSession # 0
    /\ negotiated
    /\ inputEnabled
    /\ pid \in PreviewIds
    /\ pid > latestPreviewId
    /\ subset \in SUBSET AllowedEntries
    /\ subset # {}
    /\ auditCount < MaxAudit
    /\ olderPreviewEntries' = IF latestPreviewId # 0 THEN latestPreviewEntries ELSE olderPreviewEntries
    /\ latestPreviewId' = pid
    /\ latestPreviewSession' = activeSession
    /\ latestPreviewEntries' = subset
    /\ lastOp' = "preview"
    /\ lastRemoved' = {}
    /\ lastConfirmAllowed' = {}
    /\ auditCount' = auditCount + 1
    /\ UNCHANGED <<activeSession, negotiated, inputEnabled, policyValid, removed>>

ConfirmNewestPreview ==
    /\ activeSession # 0
    /\ negotiated
    /\ inputEnabled
    /\ latestPreviewId # 0
    /\ latestPreviewSession = activeSession
    /\ auditCount < MaxAudit
    /\ LET toRemove == latestPreviewEntries \cap policyValid IN
        /\ removed' = removed \cup toRemove
        /\ lastRemoved' = toRemove
        /\ lastConfirmAllowed' = toRemove
        /\ latestPreviewId' = 0
        /\ latestPreviewSession' = 0
        /\ latestPreviewEntries' = {}
        /\ lastOp' = "confirm_ok"
        /\ auditCount' = auditCount + 1
        /\ UNCHANGED <<activeSession, negotiated, inputEnabled, olderPreviewEntries, policyValid>>

ConfirmStalePreview(pid) ==
    /\ activeSession # 0
    /\ negotiated
    /\ inputEnabled
    /\ pid \in PreviewIds
    /\ (latestPreviewId = 0 \/ pid # latestPreviewId \/ latestPreviewSession # activeSession)
    /\ auditCount < MaxAudit
    /\ lastOp' = "confirm_stale"
    /\ lastRemoved' = {}
    /\ lastConfirmAllowed' = latestPreviewEntries \cap policyValid
    /\ auditCount' = auditCount + 1
    /\ UNCHANGED <<activeSession, negotiated, inputEnabled, latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries, policyValid, removed>>

CancelPreview(pid) ==
    /\ activeSession # 0
    /\ negotiated
    /\ inputEnabled
    /\ pid \in PreviewIds
    /\ auditCount < MaxAudit
    /\ latestPreviewId' = IF pid = latestPreviewId /\ latestPreviewSession = activeSession THEN 0 ELSE latestPreviewId
    /\ latestPreviewSession' = IF pid = latestPreviewId /\ latestPreviewSession = activeSession THEN 0 ELSE latestPreviewSession
    /\ latestPreviewEntries' = IF pid = latestPreviewId /\ latestPreviewSession = activeSession THEN {} ELSE latestPreviewEntries
    /\ lastOp' = "cancel"
    /\ lastRemoved' = {}
    /\ lastConfirmAllowed' = {}
    /\ auditCount' = auditCount + 1
    /\ UNCHANGED <<activeSession, negotiated, inputEnabled, olderPreviewEntries, policyValid, removed>>

RefuseViewOnlyCare ==
    /\ activeSession # 0
    /\ negotiated
    /\ ~inputEnabled
    /\ auditCount < MaxAudit
    /\ lastOp' = "refused_view_only"
    /\ lastRemoved' = {}
    /\ lastConfirmAllowed' = {}
    /\ auditCount' = auditCount + 1
    /\ UNCHANGED <<activeSession, negotiated, inputEnabled, latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries, policyValid, removed>>

RefusePreHandshakeCare ==
    /\ activeSession # 0
    /\ ~negotiated
    /\ auditCount < MaxAudit
    /\ lastOp' = "refused_pre_handshake"
    /\ lastRemoved' = {}
    /\ lastConfirmAllowed' = {}
    /\ auditCount' = auditCount + 1
    /\ UNCHANGED <<activeSession, negotiated, inputEnabled, latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries, policyValid, removed>>

RefuseProtectedCare ==
    /\ activeSession # 0
    /\ negotiated
    /\ inputEnabled
    /\ auditCount < MaxAudit
    /\ lastOp' = "refused_protected"
    /\ lastRemoved' = {}
    /\ lastConfirmAllowed' = {}
    /\ auditCount' = auditCount + 1
    /\ UNCHANGED <<activeSession, negotiated, inputEnabled, latestPreviewId, latestPreviewSession, latestPreviewEntries, olderPreviewEntries, policyValid, removed>>

Next ==
    \/ \E s \in Sessions : StartSession(s)
    \/ CompleteHello
    \/ EndSession
    \/ ToggleViewOnly
    \/ \E e \in AllowedEntries : FlipEntryPolicy(e)
    \/ \E pid \in PreviewIds, subset \in SUBSET AllowedEntries : CreatePreview(pid, subset)
    \/ ConfirmNewestPreview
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
    /\ latestPreviewId \in (PreviewIds \cup {0})
    /\ latestPreviewSession \in (Sessions \cup {0})
    /\ latestPreviewEntries \subseteq AllowedEntries
    /\ olderPreviewEntries \subseteq AllowedEntries
    /\ policyValid \subseteq AllowedEntries
    /\ removed \subseteq AllEntries
    /\ lastOp \in {
        "none",
        "preview",
        "confirm_ok",
        "confirm_stale",
        "cancel",
        "refused_view_only",
        "refused_pre_handshake",
        "refused_protected"
       }
    /\ lastRemoved \subseteq AllEntries
    /\ lastConfirmAllowed \subseteq AllowedEntries
    /\ auditCount \in 0..MaxAudit

ConfirmRemovesOnlyNewestPreview ==
    /\ (lastOp = "confirm_ok" => lastRemoved \subseteq lastConfirmAllowed)
    /\ (removed \cap ProtectedEntries = {})

RefusalRemovesNothing ==
    (lastOp \in {"preview", "confirm_stale", "cancel", "refused_view_only", "refused_pre_handshake", "refused_protected"})
        => (lastRemoved = {})

====
