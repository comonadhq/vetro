import Foundation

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
}
