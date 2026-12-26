import CoreProtocol
import Foundation
import NetworkAdapters

struct HostOpenAppsState {
    let port: any OpenAppsPort
    let quitTimeLimit: Duration
    let lists = NewestWork()
    let refusedQuits = NewestWork()
    var closing: Set<pid_t> = []
    var offered: [pid_t: OpenAppProcess] = [:]
    var offeredTo: UUID?
}

private struct QuitRequest {
    let requestID: UUID
    let app: OpenAppProcess?
    let peer: CareSessionPeer

    func audit(_ outcome: CareAuditOutcome) -> CareAuditAttempt {
        CareAuditAttempt(
            deviceName: peer.deviceName,
            peerKeyFingerprint: peer.peerKeyFingerprint,
            sessionID: peer.sessionID,
            requestID: requestID,
            auditAction: .quitApp,
            paths: [app?.bundlePath ?? app?.name].compactMap(\.self),
            outcome: outcome
        )
    }
}

extension HostSessionController {
    func handleOpenApps(_ message: OpenAppsMessage, peer: CareSessionPeer) {
        switch message {
        case let .list(requestID):
            care.openApps.lists.run { [weak self] in await self?.sendOpenApps(requestID: requestID, peer: peer) }
        case let .quit(requestID, processID):
            guard care.openApps.offeredTo == peer.sessionID, care.openApps.offered[processID] != nil else {
                care.openApps.refusedQuits.run { [weak self] in
                    await self?.quitOpenApp(processID, requestID: requestID, peer: peer)
                }
                return
            }
            guard care.openApps.closing.insert(processID).inserted else {
                return
            }
            Task { @MainActor [weak self] in
                await self?.quitOpenApp(processID, requestID: requestID, peer: peer)
                self?.care.openApps.closing.remove(processID)
            }
        case .apps, .quitResult, .refused:
            break
        }
    }

    private func openAppsRefusal(for sessionID: UUID) async -> CareActionStatus? {
        switch await evaluateInteractiveAccess(forSession: sessionID, requireWelcomeSent: true) {
        case .allowed: careAuthorityRefusalStatus(for: sessionID)
            ?? (power.powerControlPort.isScreenLockedForInput() ? .refusedNotReady : nil)
        case .refusedViewOnly: .refusedViewOnly
        case .sessionUnavailable: .refusedNotReady
        }
    }

    private func sendOpenApps(requestID: UUID, peer: CareSessionPeer) async {
        if let refusal = await openAppsRefusal(for: peer.sessionID) {
            await sendCareMessage(.openApps(.refused(requestID: requestID, refusal)), peer: peer)
            return
        }
        let port = care.openApps.port
        let apps = port.openApps()
        let memory = await Task.detached(priority: .userInitiated) {
            OpenAppRules.memory(of: apps, processes: port.processes())
        }.value.prefix(OpenAppWireLimits.maxApps)
        let rows = memory.compactMap { row in
            try? OpenApp(
                processID: row.app.processID,
                name: row.app.name,
                bundleID: row.app.bundleID,
                memoryBytes: row.bytes,
                canQuit: OpenAppRules.canQuit(row.app)
            )
        }
        guard let list = try? OpenAppList(rows), activeSessionID == peer.sessionID else {
            return
        }
        care.openApps.offered = Dictionary(
            memory.map { ($0.app.processID, $0.app) },
            uniquingKeysWith: { first, _ in first }
        )
        care.openApps.offeredTo = peer.sessionID
        await sendCareMessage(
            .openApps(.apps(requestID: requestID, list)),
            orElse: .openApps(.refused(requestID: requestID, .refusedNotReady)),
            peer: peer,
            authorization: makeSendAuthorizationOnAnOpenMac()
        )
    }

    private func quitOpenApp(_ processID: pid_t, requestID: UUID, peer: CareSessionPeer) async {
        let offered = care.openApps.offeredTo == peer.sessionID ? care.openApps.offered[processID] : nil
        let request = QuitRequest(requestID: requestID, app: offered, peer: peer)
        if let refusal = await openAppsRefusal(for: peer.sessionID) {
            await recordQuit(request, result: refusal)
            await sendCareMessage(.openApps(.refused(requestID: requestID, refusal)), peer: peer)
            return
        }
        guard let app = offered, care.openApps.port.isRunning(app) else {
            await answerQuit(request, outcome: .notInTheList)
            return
        }
        guard OpenAppRules.canQuit(app) else {
            await answerQuit(request, outcome: .cannotQuit)
            return
        }
        guard let reservation = await care.auditWriter.reserveForConfirm(request.audit(.started)) else {
            reportAuditFailure()
            await sendCareMessage(.openApps(.refused(requestID: requestID, .failed)), peer: peer)
            return
        }
        if let refusal = await openAppsRefusal(for: peer.sessionID) {
            await completeQuit(request, result: refusal, reservation: reservation)
            await sendCareMessage(.openApps(.refused(requestID: requestID, refusal)), peer: peer)
            return
        }
        let outcome = await quit(app)
        await completeQuit(request, result: Self.auditStatus(of: outcome), reservation: reservation)
        await sendCareMessage(.openApps(.quitResult(requestID: requestID, outcome)), peer: peer)
    }

    private func quit(_ app: OpenAppProcess) async -> OpenAppQuitOutcome {
        guard care.openApps.port.quit(app) else {
            return .cannotQuit
        }
        let deadline = ContinuousClock.now + care.openApps.quitTimeLimit
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
            if !care.openApps.port.isRunning(app) {
                return .quit
            }
        }
        return .stillOpen
    }

    private static func auditStatus(of outcome: OpenAppQuitOutcome) -> CareActionStatus {
        switch outcome {
        case .quit: .done
        case .stillOpen: .partial
        case .notInTheList, .cannotQuit: .refusedRunningApp
        }
    }

    private func answerQuit(_ request: QuitRequest, outcome: OpenAppQuitOutcome) async {
        await recordQuit(request, result: Self.auditStatus(of: outcome))
        await sendCareMessage(.openApps(.quitResult(requestID: request.requestID, outcome)), peer: request.peer)
    }

    private func recordQuit(_ request: QuitRequest, result: CareActionStatus) async {
        if await !care.requestAuditWriter.record(request.audit(.status(result))) {
            reportAuditFailure()
        }
    }

    private func completeQuit(
        _ request: QuitRequest,
        result: CareActionStatus,
        reservation: CareAuditReservationToken
    ) async {
        let entry = request.audit(.status(result))
        if await !care.auditWriter.completeConfirm(entry, reservation: reservation) {
            reportAuditFailure()
        }
    }

    private func reportAuditFailure() {
        lastError = .careLogFailure
    }
}
