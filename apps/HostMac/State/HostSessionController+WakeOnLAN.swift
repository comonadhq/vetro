import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func resolvedWakeMACAddresses() -> [MACAddress] {
        HostWakeInfo.firstUniqueAddresses(in: wakeMACResolver())
    }

    func sendHostWakeInfoIfNegotiated(sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              let negotiated = await host.negotiatedFeatures(for: sessionID),
              negotiated.contains(.wakeOnLAN)
        else {
            return
        }
        let addresses = resolvedWakeMACAddresses()
        guard let info = try? HostWakeInfo(macAddresses: addresses) else {
            return
        }
        await sendControl(.hostWakeInfo(info), sessionID: sessionID, on: host)
    }
}
