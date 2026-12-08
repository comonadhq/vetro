import CoreProtocol
import Foundation
import NetworkAdapters

struct HostPowerState {
    let services: HostPowerServices
    let sessionHold: HostSessionHold
    var activeHoldSessionID: UUID?

    init(services: HostPowerServices = HostPowerServices(), enableBonjour: Bool = false) {
        self.services = services
        let assertionPort: any PowerAssertionPort = services.assertionPort
            ?? (enableBonjour ? IOKitPowerAssertionPort() : NoOpPowerAssertionPort())
        sessionHold = HostSessionHold(port: assertionPort)
    }
}

extension HostSessionController {
    var sessionHold: HostSessionHold {
        power.sessionHold
    }

    func acquireSessionHold(for sessionID: UUID) {
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        sessionHold.acquire(for: sessionID)
        power.activeHoldSessionID = sessionID
    }

    func releaseSessionDisplayHold(for sessionID: UUID) {
        sessionHold.releaseDisplayHold(for: sessionID)
    }

    func releaseSessionHold(for sessionID: UUID) {
        sessionHold.releaseAll(for: sessionID)
        if power.activeHoldSessionID == sessionID {
            power.activeHoldSessionID = nil
        }
    }

    func releaseAllSessionHolds() {
        sessionHold.releaseAllSessions()
        power.activeHoldSessionID = nil
    }

    func handlePowerAndResourceControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        switch message {
        case let .lockMac(requestID):
            await handleLockMac(requestID: requestID, sessionID: sessionID, on: host)
            return true
        case let .sleepMac(requestID):
            await handleSleepMac(requestID: requestID, sessionID: sessionID, on: host)
            return true
        case let .setResourceWatch(enabled):
            await handleSetResourceWatch(enabled: enabled, sessionID: sessionID, on: host)
            return true
        default:
            return false
        }
    }

    func handleLockMac(requestID: UUID, sessionID: UUID, on host: HostSessionArbiter) async {
        await sendControl(
            .powerActionResult(PowerActionResult(requestID: requestID, action: .lock, status: .refusedNotReady)),
            sessionID: sessionID,
            on: host
        )
    }

    func handleSleepMac(requestID: UUID, sessionID: UUID, on host: HostSessionArbiter) async {
        await sendControl(
            .powerActionResult(PowerActionResult(requestID: requestID, action: .sleep, status: .refusedNotReady)),
            sessionID: sessionID,
            on: host
        )
    }

    func handleSetResourceWatch(enabled _: Bool, sessionID _: UUID, on _: HostSessionArbiter) async {}
}
