import Foundation

extension WorkspaceStore {
    var shownMac: PairedHostRecord? {
        pairedHosts.first { $0.publicKeyHex == firstScreen.chosenMac } ?? lastUsedMac(inGroupID: nil)
    }

    func lastUsedMac(inGroupID groupID: String?) -> PairedHostRecord? {
        orderedMacs(inGroupID: groupID).max {
            ($0.lastConnectedAtUnixSeconds ?? 0) < ($1.lastConnectedAtUnixSeconds ?? 0)
        }
    }

    func showMac(_ mac: PairedHostRecord) {
        guard firstScreen.hasSidebar, !connectionState.isConnected else {
            openPage = .macDetails(mac)
            return
        }
        if shownMac?.publicKeyHex != mac.publicKeyHex, lastErrorMessage != nil {
            lastErrorMessage = nil
        }
        firstScreen.chosenMac = mac.publicKeyHex
    }

    func useSidebar(_ isOn: Bool) {
        firstScreen.hasSidebar = isOn
        if isOn, case let .macDetails(mac) = openPage {
            firstScreen.chosenMac = mac.publicKeyHex
        }
    }

    func takesReturn(isTyping: Bool, isAsking: Bool) -> Bool {
        !isTyping && !isAsking && !isModalPresented && openPage == nil
    }

    func icon(of mac: PairedHostRecord) -> MacDeviceKind {
        chosenIcon(of: mac) ?? .inferred(from: mac.hostName)
    }

    func chosenIcon(of mac: PairedHostRecord) -> MacDeviceKind? {
        firstScreen.icons[mac.publicKeyHex] ?? .saved(for: mac)
    }

    func changeIcon(of mac: PairedHostRecord, to kind: MacDeviceKind?) {
        if let kind {
            MacDeviceKind.save(kind, for: mac)
        } else {
            MacDeviceKind.forget(mac)
        }
        firstScreen.icons[mac.publicKeyHex] = kind
        Task { await syncWidgetSnapshotsSerialized() }
    }
}
