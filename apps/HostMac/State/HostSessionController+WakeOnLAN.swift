import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func resolvedWakeMACAddresses() -> [MACAddress] {
        var unique: [MACAddress] = []
        var seen: Set<MACAddress> = []
        for mac in wakeMACResolver() {
            guard seen.insert(mac).inserted else {
                continue
            }
            unique.append(mac)
            if unique.count == HostWakeInfo.maxMACAddresses {
                break
            }
        }
        return unique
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
