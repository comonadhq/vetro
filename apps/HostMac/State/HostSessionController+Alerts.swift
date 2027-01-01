import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters

extension HostSessionController {
    private static let connectLookInterval = Duration.milliseconds(250)

    func turnAlerts(_ isOn: Bool) {
        if !isOn {
            alerts.waiting = nil
            alerts.activePasswordPromptAlert = nil
        }
        alerts.services.settings.turn(isOn)
        alerts.isOn = isOn
    }

    func askPhoneAnywhere(
        _ subject: ApprovalSubject,
        onDeny: HostApprovalDesk.DenyAct? = nil,
        act: HostApprovalDesk.Act
    ) async -> ApprovalOutcome {
        guard !activeSessionWelcomeSent, alerts.canSend else {
            return await askPhone(subject, onDeny: onDeny, act: act)
        }
        let start = approvalDesk.monotonicNow()
        if let reason = reasonForNoAlert(at: start) {
            return .notAsked(reason)
        }
        guard !Task.isCancelled else { return .notAsked(.noDevice) }
        let round = AlertRound(isTest: subject == .test)
        alerts.waiting = round
        let end = start + HostAlertState.timeToConnect
        let sending = Task { await sendAlerts(round, until: end) }
        let hasPhone = await waitForPhone(until: end, round)
        if alerts.waiting === round { alerts.waiting = nil }
        let sender = alerts.services.sender
        Task {
            await sending.value
            for recordID in round.recordIDs {
                await sender.remove(recordID: recordID)
            }
        }
        guard hasPhone, !Task.isCancelled else {
            return .notAsked(round.reasonForNoPhone(isOver: approvalDesk.monotonicNow() >= end))
        }
        let left = start + HostAlertState.timeForAll - approvalDesk.monotonicNow()
        return await askPhone(subject, within: left, requestID: round.alertID, onDeny: onDeny, act: act)
    }

    @discardableResult
    func alertPhoneForMacPrompt(window: Int) async -> Bool {
        guard !activeSessionWelcomeSent, alerts.canSend else {
            return false
        }
        let start = approvalDesk.monotonicNow()
        guard reasonForNoAlert(at: start) == nil, !Task.isCancelled else {
            return false
        }
        let round = AlertRound()
        alerts.waiting = round
        alerts.activePasswordPromptAlert = ActivePasswordPromptAlert(window: window, alertID: round.alertID)
        let end = start + HostAlertState.timeToConnect
        let sending = Task { await sendAlerts(round, until: end) }
        let hasPhone = await waitForPhone(until: end, round, whileStillOpen: { [weak self] in
            guard let self, !self.power.powerControlPort.isScreenLockedForInput() else {
                return false
            }
            return self.macPromptFinder.openPrompt()?.window == window
        })
        if alerts.waiting === round { alerts.waiting = nil }
        if !hasPhone, alerts.activePasswordPromptAlert?.alertID == round.alertID {
            alerts.activePasswordPromptAlert = nil
        }
        let sender = alerts.services.sender
        Task {
            await sending.value
            for recordID in round.recordIDs {
                await sender.remove(recordID: recordID)
            }
        }
        if hasPhone {
            await broadcastCurrentPasswordFillState()
        }
        return round.hasArrived || hasPhone
    }

    private func reasonForNoAlert(at now: ContinuousClock.Instant) -> ApprovalNotAsked? {
        if !isHosting {
            .noDevice
        } else if !isApprovalAllowed {
            .viewOnly
        } else if alerts.isWaiting {
            .refused(.busy)
        } else {
            alerts.recent.placesLeft(at: now) == 0 ? .tooManyAlerts : nil
        }
    }

    private func sendAlerts(_ round: AlertRound, until end: ContinuousClock.Instant) async {
        guard alerts.waiting === round, isHosting, alerts.canSend, isApprovalAllowed,
              approvalDesk.monotonicNow() < end else { return }
        let endsAt = UInt64(clamping: clock()) + UInt64(HostAlertState.timeToConnect.components.seconds)
        let alert = ApprovalAlert(id: round.alertID, endsAtUnixSeconds: endsAt)
        let sealed = pairedPeers.compactMap { peer in
            (try? NoisePublicKey(hexString: peer.publicKeyHex)).flatMap(makeAlertSeal)?.seal(alert)
        }
        round.recordIDs = sealed.map(\.recordID)
        let sender = alerts.services.sender
        await withTaskGroup(of: Bool.self) { group in
            for one in sealed {
                group.addTask { await sender.send(one) }
            }
            for await isSent in group where isSent && !round.hasArrived {
                history.record(.alert, of: nil, reference: alert.id)
                round.hasArrived = true
                alerts.recent.use(at: approvalDesk.monotonicNow())
                if round.isTest, approvalTest == .sendingAlert {
                    approvalTest = .alerting
                }
            }
        }
        round.isSent = true
    }

    private func waitForPhone(
        until end: ContinuousClock.Instant,
        _ round: AlertRound,
        whileStillOpen: (@MainActor () -> Bool)? = nil
    ) async -> Bool {
        while !Task.isCancelled, alerts.waiting === round, alerts.canSend, isHosting,
              isApprovalAllowed, approvalDesk.monotonicNow() < end {
            if activeSessionWelcomeSent {
                return true
            }
            if let whileStillOpen, !whileStillOpen() {
                return false
            }
            guard round.canBringAPhone else { return false }
            try? await Task.sleep(for: Self.connectLookInterval)
        }
        return false
    }
}
