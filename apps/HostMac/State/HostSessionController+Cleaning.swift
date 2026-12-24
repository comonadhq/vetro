import CoreProtocol
import Foundation

private struct CleaningTally {
    var doneItems: UInt32 = 0
    var freedBytes: UInt64 = 0
    var groups: [CleanupGroupResult] = []
    var end: CleanupEnd?
}

private struct CleaningPlan {
    let lane: CleanupLane
    let previewID: UUID
    let grant: CareConfirmGrant
    let totalItems: UInt32
}

extension HostSessionController {
    func clean(_ selection: CleanupSelection, of previewID: UUID, lane: CleanupLane) async {
        guard await verifyCareActionAllowed(
            action: .cleanupConfirm,
            requestID: lane.requestID,
            previewID: previewID,
            peer: lane.peer
        ) else {
            return
        }
        guard let targets = care.previewLedger.confirmCleanup(
            previewID: previewID,
            sessionID: lane.peer.sessionID,
            at: care.now()
        ), let chosen = Self.chosenTargets(selection, from: targets) else {
            await refuseAndAuditCareAction(
                action: .cleanupConfirm,
                status: .refusedStalePreview,
                requestID: lane.requestID,
                previewID: previewID,
                peer: lane.peer
            )
            return
        }
        guard let grant = care.authorityGate.captureConfirmGrant(for: lane.peer.sessionID),
              let diskBefore = await readDiskSpace()
        else {
            await refuseAndAuditCareAction(
                action: .cleanupConfirm,
                status: .refusedNotReady,
                requestID: lane.requestID,
                previewID: previewID,
                peer: lane.peer
            )
            return
        }
        let plan = CleaningPlan(
            lane: lane,
            previewID: previewID,
            grant: grant,
            totalItems: UInt32(selection.itemCount)
        )
        var tally = CleaningTally()
        for group in chosen where tally.end == nil {
            await cleanGroup(group, plan: plan, tally: &tally)
        }
        let diskAfter = await readDiskSpace() ?? diskBefore
        let result = try? CleanupResult(
            previewID: previewID,
            end: tally.end ?? .finished,
            groups: tally.groups,
            diskBefore: diskBefore,
            diskAfter: diskAfter
        )
        endCleanupRun(lane)
        guard let result else {
            return
        }
        await sendCareMessage(.cleanup(.result(requestID: lane.requestID, result)), peer: lane.peer)
    }

    private static func chosenTargets(
        _ selection: CleanupSelection,
        from targets: [CleanupGroupKind: [CleanupTarget]]
    ) -> [CleanupChosenGroup]? {
        var groups: [CleanupChosenGroup] = []
        for choice in selection.choices.sorted(by: { $0.kind.rawValue < $1.kind.rawValue }) {
            guard let offered = targets[choice.kind],
                  choice.itemIndexes.allSatisfy({ offered.indices.contains(Int($0)) })
            else {
                return nil
            }
            groups.append(CleanupChosenGroup(
                kind: choice.kind,
                targets: choice.itemIndexes.map { offered[Int($0)] }
            ))
        }
        return groups
    }

    private func cleanGroup(_ group: CleanupChosenGroup, plan: CleaningPlan, tally: inout CleaningTally) async {
        let summary = CareAuditSummary(
            requestID: plan.lane.requestID,
            previewID: plan.previewID,
            action: .cleanupConfirm,
            paths: group.targets.map(\.displayPath),
            result: .done
        )
        guard let reservation = await reserveCareAudit(summary, peer: plan.lane.peer) else {
            tally.end = .auditFailed
            return
        }
        _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        var groupTally = CleanupGroupTally(group)
        let stop = plan.lane.stop
        let remover = CleanupRemover(scanner: care.cleanupScanner, shouldStop: { stop.isRaised })
        let steps = remover.steps(
            for: group,
            inStep: makeCleanupStepGate(plan: plan)
        )
        await sendProgress(of: groupTally, in: group.kind, plan: plan, tally: tally)
        for await step in steps {
            groupTally.note(step)
            await sendProgress(of: groupTally, in: group.kind, plan: plan, tally: tally)
        }
        _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        let didRecord = await completeConfirmCareAudit(
            groupTally.auditSummary(from: summary),
            reservation: reservation,
            peer: plan.lane.peer
        )
        tally.doneItems += groupTally.doneItems
        tally.freedBytes = tally.freedBytes.saturatingAdd(groupTally.freedBytes)
        if let result = groupTally.result() {
            tally.groups.append(result)
        }
        if groupTally.wasInterrupted {
            tally.end = plan.lane.stop.reason == .person ? .stoppedByPerson : .lostControl
        } else if !didRecord {
            tally.end = .auditFailed
        }
    }

    private func sendProgress(
        of groupTally: CleanupGroupTally,
        in kind: CleanupGroupKind,
        plan: CleaningPlan,
        tally: CleaningTally
    ) async {
        let progress = try? CleanupProgress(
            kind: kind,
            doneItems: tally.doneItems + groupTally.doneItems,
            totalItems: plan.totalItems,
            removedBytes: tally.freedBytes.saturatingAdd(groupTally.freedBytes)
        )
        if let progress {
            await sendCareMessage(.cleanup(.progress(requestID: plan.lane.requestID, progress)), peer: plan.lane.peer)
        }
    }

    private func makeCleanupStepGate(plan: CleaningPlan) -> @Sendable (() -> Void) -> Bool {
        let gate = care.authorityGate
        let checker = accessibilityChecker
        let grant = plan.grant
        let stop = plan.lane.stop
        return { step in
            guard !stop.isRaised else {
                return false
            }
            guard checker.isAccessibilityTrusted() else {
                gate.disarm(ifMatching: grant.sessionID, reason: .refusedViewOnly)
                return false
            }
            return gate.performAuthorizedMutation(grant, step) != nil
        }
    }
}
