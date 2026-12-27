import Foundation
import NetworkAdapters
import TransportCore

enum RemoteAccessChange: Equatable, Sendable {
    case done
    case asksFirst(macName: String)
}

extension WorkspaceStore {
    static func clientDeviceName(in settings: ClientTailnetSettings) -> String {
        settings.deviceName ?? ClientTailnetSettings.deviceModelName()
    }

    func tailnetAccountChangeConfirmation(_ change: TailnetAccountChange) -> TailnetAccountChangeConfirmation {
        TailnetAccountChangeConfirmation(
            change: change,
            hostNames: pairedHosts.filter { $0.tailnetRoute != nil }.map(\.hostName)
        )
    }

    var tailnetSessionMacName: String? {
        guard case let .connected(hostName, _, _) = connectionState, case .tailnet = activeTransportRoute else {
            return nil
        }
        return hostName
    }

    func changeRemoteAccess(to isOn: Bool) async -> RemoteAccessChange {
        if !isOn, let macName = tailnetSessionMacName {
            return .asksFirst(macName: macName)
        }
        await setRemoteAccessOn(isOn)
        return .done
    }

    var isTailnetSignOutOffered: Bool {
        tailnetSettings.hasStoredSignIn || tailnetSignOutFailure != nil || tailnetSettings.isApprovalPending
    }

    var tailnetExpiryHint: TailnetExpiryHint? {
        guard case let .running(node) = tailnetNodeState else {
            return nil
        }
        return TailnetExpiryHint(keyExpiry: node.keyExpiry, now: Date(timeIntervalSince1970: TimeInterval(clock())))
    }

    func renewTailnetSignIn() async {
        guard let clientTailnet else {
            return
        }
        await enqueueTailnetStep { await $0.runTailnetSignIn(clientTailnet) }.value
    }

    func renameTailnetDevice(to draft: String) async {
        let deviceName = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !deviceName.isEmpty else {
            return
        }
        await enqueueTailnetStep { await $0.runTailnetRename(to: deviceName) }.value
    }

    private func runTailnetRename(to deviceName: String) async {
        guard deviceName != clientDeviceName, tailnetSessionMacName == nil else {
            return
        }
        setClientDeviceName(deviceName)
        let nodeName = TailnetNodeName.vetroNode(deviceName: clientDeviceName)
        tailnetSettings.setNodeName(nodeName)
        guard let clientTailnet else {
            return
        }
        await runTailnetCommand { () throws(TailnetDriverError) in
            try await clientTailnet.rename(to: nodeName)
        }
    }

    func signOutOfTailnet() async {
        await enqueueTailnetStep { await $0.runTailnetSignOut() }.value
    }

    private func runTailnetSignOut() async {
        guard let clientTailnet else {
            return
        }
        tailnetFollowTask?.cancel()
        tailnetFollowTask = nil
        do throws(TailnetSignOutError) {
            try await clientTailnet.signOut()
            tailnetSignOutFailure = nil
        } catch {
            tailnetSignOutFailure = error
        }
        tailnetSettings.setHasStoredSignIn(false)
        tailnetSettings.setApprovalPending(false)
        await receiveTailnetState(.signedOut(.notSignedIn))
        await followTailnetIfNeeded(clientTailnet)
    }
}

@MainActor
extension ClientTailnetSettings {
    var shownDeviceName: String {
        deviceName ?? Self.deviceModelName()
    }
}
