import CoreProtocol
import Foundation
import NetworkAdapters

enum HostApprovalTest: Equatable, Sendable {
    case notSent
    case waiting(deviceName: String)
    case sendingAlert
    case alerting
    case finished(ApprovalOutcome)

    var isWaiting: Bool {
        switch self {
        case .waiting, .sendingAlert, .alerting: true
        case .notSent, .finished: false
        }
    }
}

extension HostSessionController {
    var isApprovalAllowed: Bool {
        !isViewOnly
            && !isForcedViewOnly
            && !surfaceState.isCaptureSuppressedByUserStop
            && !isRemoteInputPausedForLocalConfirmation
    }

    func sendTestApproval() async {
        guard !approvalTest.isWaiting else {
            return
        }
        if let sessionID = activeSessionID, let peer = approvingPeer(sessionID: sessionID) {
            approvalTest = .waiting(deviceName: peer.deviceName)
        } else if alerts.canSend {
            approvalTest = .sendingAlert
        }
        approvalTest = await .finished(askPhoneAnywhere(.test) { _ in .done })
    }

    func askPhone(
        _ subject: ApprovalSubject,
        within time: Duration = .seconds(120),
        requestID: UUID = UUID(),
        onDeny: HostApprovalDesk.DenyAct? = nil,
        act: HostApprovalDesk.Act
    ) async -> ApprovalOutcome {
        guard let host = sessionArbiter,
              let sessionID = activeSessionID,
              let negotiated = await host.negotiatedFeatures(for: sessionID),
              let peer = approvingPeer(sessionID: sessionID)
        else {
            return .notAsked(.noDevice)
        }
        guard negotiated.contains(subject.features) else {
            return .notAsked(.olderDevice)
        }
        guard isApprovalAllowed else {
            return .notAsked(.viewOnly)
        }
        let phone = ApprovingPhone(
            peer: peer,
            auditWriter: care.approvalAuditWriter,
            isAllowed: { [weak self] in
                self?.approvingPeer(sessionID: sessionID) != nil && self?.isApprovalAllowed == true
            },
            isPaired: { [weak self] in
                await (try? self?.peerStore.containsPeer(publicKey: peer.peerPublicKey)) ?? false
            },
            send: { [weak self] message in
                await self?.sendApproval(message, to: peer, on: host)
            }
        )
        return await approvalDesk.ask(
            subject,
            on: phone,
            within: time,
            requestID: requestID,
            onDeny: onDeny,
            act: act
        )
    }

    private func sendApproval(_ message: ControlMessage, to peer: SessionPeer, on host: HostSessionArbiter) async {
        let sessionID = peer.sessionID
        history.recordApproval(message, of: peer.peerPublicKey.hexString)
        guard case let .approvalRequest(request) = message, case .askStep = request.subject else {
            await sendControl(message, sessionID: sessionID, on: host)
            return
        }
        let withdrawn = ControlMessage.approvalEnded(id: request.id, .withdrawn)
        if await !sendOnAnOpenMac(message, or: withdrawn, sessionID: sessionID, on: host) {
            approvalDesk.withdraw(forSession: sessionID)
        }
    }

    func handleApprovalControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        guard case let .approvalAnswer(answer) = message else {
            return false
        }
        if let peer = approvingPeer(sessionID: sessionID), let end = approvalDesk.receive(answer, from: peer) {
            await sendControl(.approvalEnded(id: answer.id, end), sessionID: sessionID, on: host)
        }
        return true
    }

    func stopApprovedWork(forSession sessionID: UUID? = nil) {
        if sessionID == nil { alerts.waiting = nil }
        approvalDesk.withdraw(forSession: sessionID)
        productivity.job?.answering?.set()
        ask.task?.stop.set()
    }

    func approvingPeer(sessionID: UUID) -> SessionPeer? {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              let publicKey = activePeerPublicKey,
              let pairing = pairedPeers.first(where: { $0.publicKeyHex == publicKey.hexString })
        else {
            return nil
        }
        return SessionPeer(sessionID: sessionID, peerPublicKey: publicKey, deviceName: pairing.name)
    }
}
