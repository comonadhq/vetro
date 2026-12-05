import Foundation
import NetworkAdapters
import TransportCore

extension WorkspaceStore {
    func tailnetAccountChangeConfirmation(_ change: TailnetAccountChange) -> TailnetAccountChangeConfirmation {
        TailnetAccountChangeConfirmation(
            change: change,
            hostNames: pairedHosts.filter { $0.tailnetRoute != nil }.map(\.hostName)
        )
    }

    var tailnetExpiryHint: TailnetExpiryHint? {
        guard case let .running(node) = tailnetNodeState else {
            return nil
        }
        return TailnetExpiryHint(keyExpiry: node.keyExpiry, now: Date(timeIntervalSince1970: TimeInterval(clock())))
    }

    func renewTailnetSignIn() async {
        await tailnetPolicyTail?.value
        guard let clientTailnet else {
            return
        }
        await runTailnetSignIn(clientTailnet)
    }

    func renameTailnetDevice(to draft: String) async {
        let deviceName = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !deviceName.isEmpty, deviceName != clientDeviceName else {
            return
        }
        tailnetSettings.setDeviceName(deviceName)
        let nodeName = TailnetNodeName.vetroNode(deviceName: clientDeviceName)
        tailnetSettings.setNodeName(nodeName)
        await tailnetPolicyTail?.value
        guard let clientTailnet else {
            return
        }
        await runTailnetCommand { () throws(TailnetDriverError) in
            try await clientTailnet.rename(to: nodeName)
        }
    }

    func signOutOfTailnet() async {
        let previous = tailnetPolicyTail
        let signOut = Task { @MainActor [weak self] in
            await previous?.value
            await self?.runTailnetSignOut()
        }
        tailnetPolicyTail = signOut
        await signOut.value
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
        await receiveTailnetState(.signedOut(.notSignedIn))
        await followTailnetIfNeeded(clientTailnet)
    }
}
