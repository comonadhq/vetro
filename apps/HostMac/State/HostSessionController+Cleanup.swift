import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization

final class CareStopSignal: Sendable {
    enum Reason {
        case person
        case lostControl
    }

    private let firstReason = Mutex<Reason?>(nil)

    var reason: Reason? {
        firstReason.withLock { $0 }
    }

    var isRaised: Bool {
        reason != nil
    }

    func raise(_ reason: Reason) {
        firstReason.withLock { $0 = $0 ?? reason }
    }
}

struct CleanupRun {
    enum Work: Equatable {
        case scanning
        case cleaning
    }

    let work: Work
    let requestID: UUID
    let sessionID: UUID
    let stop: CareStopSignal
    let task: Task<Void, Never>
}

struct CleanupLane {
    let requestID: UUID
    let peer: CareSessionPeer
    let stop: CareStopSignal
}

private struct CleanupSending {
    let grant: CareConfirmGrant
    let expectedEpoch: UInt64
    let lane: CleanupLane
}

extension HostSessionController {
    func handleCleanup(_ message: CleanupMessage, peer: CareSessionPeer) async {
        switch message {
        case let .scan(requestID):
            guard isOpenForCleanup, care.cleanupRun?.work != .cleaning else {
                await refuseCleanup(.cleanupPreview, requestID: requestID, peer: peer)
                return
            }
            dropCleanupScan()
            startCleanupRun(.scanning, requestID: requestID, peer: peer) { controller, lane in
                await controller.scanForCleanup(lane)
            }
        case let .clean(requestID, previewID, selection):
            guard isOpenForCleanup, care.cleanupRun == nil else {
                await refuseCleanup(.cleanupConfirm, requestID: requestID, peer: peer)
                return
            }
            startCleanupRun(.cleaning, requestID: requestID, peer: peer) { controller, lane in
                await controller.clean(selection, of: previewID, lane: lane)
            }
        case let .stop(requestID):
            if care.cleanupRun?.requestID == requestID {
                care.cleanupRun?.stop.raise(.person)
            }
        case let .cancel(requestID):
            await cancelCleanup(requestID: requestID, peer: peer)
        case .scanEvent, .progress, .result, .refused:
            break
        }
    }

    private var isOpenForCleanup: Bool {
        !power.powerControlPort.isScreenLockedForInput()
    }

    private func refuseCleanup(_ action: CareActionKind, requestID: UUID, peer: CareSessionPeer) async {
        await refuseAndAuditCareAction(
            action: action,
            status: .refusedNotReady,
            requestID: requestID,
            previewID: nil,
            peer: peer
        )
    }

    private func dropCleanupScan() {
        care.cleanupRun?.stop.raise(.person)
        care.cleanupRun?.task.cancel()
        care.cleanupRun = nil
    }

    private func startCleanupRun(
        _ work: CleanupRun.Work,
        requestID: UUID,
        peer: CareSessionPeer,
        body: @escaping @MainActor (HostSessionController, CleanupLane) async -> Void
    ) {
        let lane = CleanupLane(requestID: requestID, peer: peer, stop: CareStopSignal())
        let task = Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            await body(self, lane)
            self.endCleanupRun(lane)
        }
        care.cleanupRun = CleanupRun(
            work: work,
            requestID: requestID,
            sessionID: peer.sessionID,
            stop: lane.stop,
            task: task
        )
    }

    func endCleanupRun(_ lane: CleanupLane) {
        if care.cleanupRun?.stop === lane.stop {
            care.cleanupRun = nil
        }
    }

    func readDiskSpace() async -> CleanupDiskSpace? {
        let system = care.cleanupScanner.system
        return await Task.detached(priority: .userInitiated) { system.diskSpace() }.value
    }

    private func cancelCleanup(requestID: UUID, peer: CareSessionPeer) async {
        if let run = care.cleanupRun, run.requestID == requestID {
            if run.work == .scanning {
                dropCleanupScan()
            } else {
                run.stop.raise(.person)
            }
            return
        }
        guard let preview = care.previewLedger.cancelCleanup(scanID: requestID, sessionID: peer.sessionID) else {
            return
        }
        await recordCareAudit(
            CareAuditSummary(
                requestID: requestID,
                previewID: preview.previewID,
                action: .cleanupCancel,
                result: .cancelled
            ),
            peer: peer
        )
    }

    private func scanForCleanup(_ lane: CleanupLane) async {
        guard let grant = await authorizeCareReadRequest(
            action: .cleanupPreview,
            requestID: lane.requestID,
            peer: lane.peer
        ) else {
            return
        }
        let epoch = care.authorityGate.bumpPreviewEpoch()
        let summary = scanSummary(lane, kinds: CleanupGroupKind.allCases)
        guard let reservation = await reserveCareAuditForOperation(summary, peer: lane.peer) else {
            return
        }
        let sending = CleanupSending(grant: grant, expectedEpoch: epoch, lane: lane)
        let (status, kinds) = await streamCleanupScan(sending)
        let outcome = status == .done
            ? scanSummary(lane, kinds: kinds)
            : makeCareRefusalSummary(from: summary, status: status)
        await completeConfirmCareAudit(outcome, reservation: reservation, peer: lane.peer)
        if status != .done, status != .cancelled {
            await sendCareRefusal(summary, status: status, peer: lane.peer)
        }
    }

    private func scanSummary(_ lane: CleanupLane, kinds: [CleanupGroupKind]) -> CareAuditSummary {
        CareAuditSummary(
            requestID: lane.requestID,
            action: .cleanupPreview,
            paths: CleanupPlaces.scannedFolders(of: kinds),
            result: .done
        )
    }

    private func streamCleanupScan(
        _ sending: CleanupSending
    ) async -> (status: CareActionStatus, scannedKinds: [CleanupGroupKind]) {
        let lane = sending.lane
        var targets: [CleanupGroupKind: [CleanupTarget]] = [:]
        var scannedKinds: [CleanupGroupKind] = []
        for await step in care.cleanupScanner.steps(stop: lane.stop) {
            let event: CleanupScanEvent
            switch step {
            case let .measuring(kind, foundBytes):
                event = .measuring(kind, foundBytes: foundBytes)
            case let .group(group, found):
                targets[group.kind] = found
                if group.content != .needsFullDiskAccess {
                    scannedKinds.append(group.kind)
                }
                event = .group(group)
            }
            if let refusal = await sendScanEvent(event, sending: sending) {
                lane.stop.raise(.lostControl)
                return (refusal, scannedKinds)
            }
        }
        guard !Task.isCancelled else {
            return (.cancelled, scannedKinds)
        }
        guard let disk = await readDiskSpace() else {
            return (.failed, scannedKinds)
        }
        if let refusal = await scanRefusal(sending) {
            return (refusal, scannedKinds)
        }
        let preview = CarePreview(
            previewID: UUID(),
            sessionID: lane.peer.sessionID,
            kind: .cleanup(scanID: lane.requestID, targets)
        )
        care.previewLedger.record(preview, at: care.now())
        endCleanupRun(lane)
        if let refusal = await sendScanEvent(.ready(previewID: preview.previewID, disk: disk), sending: sending) {
            clearRecordedPreviewIfMatching(preview, sessionID: lane.peer.sessionID)
            return (refusal, scannedKinds)
        }
        return (.done, scannedKinds)
    }

    private func scanRefusal(_ sending: CleanupSending) async -> CareActionStatus? {
        await careAuthorityRefusalAfterLiveCheck(
            for: sending.lane.peer.sessionID,
            grant: sending.grant,
            expectedEpoch: sending.expectedEpoch
        )
    }

    private func sendScanEvent(_ event: CleanupScanEvent, sending: CleanupSending) async -> CareActionStatus? {
        if let refusal = await scanRefusal(sending) {
            return refusal
        }
        let requestID = sending.lane.requestID
        let gate = care.authorityGate
        let refusal = Mutex<CareActionStatus?>(nil)
        let authorization = ControlSendAuthorization(
            isAuthorized: { gate.isValid(sending.grant, expectedEpoch: sending.expectedEpoch) },
            performAuthorizedSubmit: { submit in
                gate.performAuthorizedSend(sending.grant, expectedEpoch: sending.expectedEpoch, submit) == nil
            },
            performSelectedSubmit: { submit in
                gate.performSelectedSend(sending.grant, expectedEpoch: sending.expectedEpoch) { status in
                    refusal.withLock { $0 = status }
                    submit(status == nil)
                }
            }
        )
        let outcome = await sendCareMessage(
            .cleanup(.scanEvent(requestID: requestID, event)),
            orElse: .cleanup(.refused(requestID: requestID, .refusedViewOnly)),
            peer: sending.lane.peer,
            authorization: authorization
        )
        return switch outcome {
        case .sent: nil
        case .revoked: refusal.withLock { $0 } ?? .refusedViewOnly
        case .transportFailed: .failed
        }
    }
}
