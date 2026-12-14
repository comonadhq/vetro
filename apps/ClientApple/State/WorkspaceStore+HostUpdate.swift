import CoreProtocol
import Foundation
import TransportCore

struct PendingHostUpdateReconnect: Equatable, Sendable {
    let hostPublicKeyHex: String
    let hostName: String
    let targetVersion: HostUpdateVersionInfo?
}

struct ClientHostUpdateState: Equatable, Sendable {
    var isSheetPresented = false
    var currentVersion: HostUpdateVersionInfo?
    var state: HostUpdateState = .idle
    var isAwaitingCheckResponse = false
    var isAwaitingInstallResponse = false
    var isAwaitingCancelResponse = false
    var relaunchingSessionToken: UUID?
    var relaunchingTarget: HostUpdateVersionInfo?
    var completionNotice: LocalizedStringResource?

    var isBusy: Bool {
        if isAwaitingCheckResponse || isAwaitingInstallResponse || isAwaitingCancelResponse {
            return true
        }
        switch state {
        case .checking, .downloading, .extracting, .readyToInstall, .installing, .relaunching:
            return true
        case .idle, .upToDate, .available, .unavailable, .failed:
            return false
        }
    }

    var isCancellable: Bool {
        switch state {
        case .checking, .available, .downloading, .extracting:
            !isAwaitingCancelResponse
        case .idle, .upToDate, .readyToInstall, .installing, .relaunching, .unavailable, .failed:
            false
        }
    }
}

enum ClientHostUpdateCopy {
    static func failureMessage(for reason: HostUpdateFailureReason) -> LocalizedStringResource {
        switch reason {
        case .requiresAdminAuth:
            """
            macOS requires administrator approval on this Mac to install updates. \
            Finish the update directly on your Mac.
            """
        case .unconfigured:
            "Automatic updates are not configured on this Mac."
        case .selfBuilt:
            "Automatic updates are unavailable for this installation of Vetro for Mac."
        case .signatureInvalid:
            "The update signature could not be verified. Nothing was installed."
        case .networkError:
            "This Mac could not reach the update service. Check its network connection and try again."
        case .busy:
            "An update check or installation is already in progress on this Mac."
        case .viewOnlyDenied:
            "Mac updates require full control and Accessibility permission on this Mac."
        case .versionMismatch:
            "The selected update version no longer matches the staged release. Check again."
        case .cancelled:
            "The update was cancelled."
        case .installFailed:
            "This Mac could not complete the update. Try again or update directly on your Mac."
        }
    }

    static func completionMessage(hostName: String, targetVersion: HostUpdateVersionInfo?) -> LocalizedStringResource {
        if let version = targetVersion?.version {
            "Updated \(hostName) to \(version) and reconnected."
        } else {
            "Reconnected after Mac update."
        }
    }

    static var reconnectExhaustedMessage: LocalizedStringResource {
        "Could not reconnect after the Mac update. Try connecting again."
    }

    static func versionDisplay(_ info: HostUpdateVersionInfo) -> String {
        "v\(info.version) (\(info.build))"
    }

    static func installButtonHint(canTrigger: Bool) -> LocalizedStringResource {
        canTrigger
            ? "Downloads, verifies, and restarts Vetro for Mac"
            : "Requires full control to install Mac updates"
    }
}

extension WorkspaceStore {
    var supportsHostRemoteUpdate: Bool {
        connectionState.isConnected
            && negotiatedProtocolFeatures?.contains(.hostRemoteUpdate) == true
    }

    var canTriggerHostUpdate: Bool {
        supportsHostRemoteUpdate && isEffectiveInputEnabled
    }

    var isHostUpdateSheetPresented: Bool {
        get { productivity.hostUpdate.isSheetPresented }
        set { productivity.hostUpdate.isSheetPresented = newValue }
    }

    var hostUpdateState: ClientHostUpdateState {
        productivity.hostUpdate
    }

    func openHostUpdateSheet() async {
        guard supportsHostRemoteUpdate else {
            return
        }
        productivity.hostUpdate.isSheetPresented = true
        productivity.hostUpdate.completionNotice = nil
        if canTriggerHostUpdate, shouldAutoCheckOnOpen(productivity.hostUpdate.state) {
            await requestHostUpdateCheck()
        }
    }

    func closeHostUpdateSheet() {
        productivity.hostUpdate.isSheetPresented = false
    }

    func dismissHostUpdateCompletionNotice() {
        productivity.hostUpdate.completionNotice = nil
    }

    func requestHostUpdateCheck() async {
        guard canTriggerHostUpdate, !productivity.hostUpdate.isBusy else {
            return
        }
        productivity.hostUpdate.isAwaitingCheckResponse = true
        productivity.hostUpdate.state = .checking
        let sent = await sendControlMessageChecked(.checkHostUpdate)
        if !sent {
            productivity.hostUpdate.isAwaitingCheckResponse = false
            productivity.hostUpdate.state = .idle
        }
    }

    func requestHostUpdateInstall() async {
        guard canTriggerHostUpdate,
              case let .available(info) = productivity.hostUpdate.state,
              !productivity.hostUpdate.isAwaitingInstallResponse
        else {
            return
        }
        productivity.hostUpdate.isAwaitingInstallResponse = true
        let sent = await sendControlMessageChecked(
            .installHostUpdate(expectedVersion: info.available.version, expectedBuild: info.available.build)
        )
        if !sent {
            productivity.hostUpdate.isAwaitingInstallResponse = false
        }
    }

    func cancelHostUpdate() async {
        guard canTriggerHostUpdate, productivity.hostUpdate.isCancellable else {
            return
        }
        productivity.hostUpdate.isAwaitingCancelResponse = true
        let sent = await sendControlMessageChecked(.cancelHostUpdate)
        if !sent {
            productivity.hostUpdate.isAwaitingCancelResponse = false
        }
    }

    func handleIncomingHostUpdateStatus(_ payload: HostUpdateStatusPayload, token: UUID) {
        guard activeSessionToken == token else {
            return
        }
        productivity.hostUpdate.currentVersion = payload.current
        productivity.hostUpdate.state = payload.state
        productivity.hostUpdate.isAwaitingCheckResponse = false
        productivity.hostUpdate.isAwaitingCancelResponse = false
        switch payload.state {
        case .downloading, .extracting, .readyToInstall, .installing:
            productivity.hostUpdate.isAwaitingInstallResponse = false
        case let .relaunching(target):
            productivity.hostUpdate.isAwaitingInstallResponse = false
            productivity.hostUpdate.relaunchingSessionToken = token
            productivity.hostUpdate.relaunchingTarget = target
            productivity.hostUpdate.isSheetPresented = false
        case .idle, .checking, .upToDate, .available, .unavailable, .failed:
            productivity.hostUpdate.isAwaitingInstallResponse = false
            if productivity.hostUpdate.relaunchingSessionToken == token {
                productivity.hostUpdate.relaunchingSessionToken = nil
                productivity.hostUpdate.relaunchingTarget = nil
            }
        }
    }

    func clearHostUpdateAwaitingFlagsForViewOnly() {
        productivity.hostUpdate.isAwaitingCheckResponse = false
        productivity.hostUpdate.isAwaitingInstallResponse = false
        productivity.hostUpdate.isAwaitingCancelResponse = false
    }

    func clearHostUpdateStateForLockOrPolicy() {
        productivity.hostUpdate = ClientHostUpdateState()
    }

    func tearDownForHostUpdateRelaunch(targetVersion: HostUpdateVersionInfo?, token: UUID) async {
        guard activeSessionToken == token else {
            return
        }
        await tearDownDroppedSession(
            reason: RevokeSessionReason.hostUpdating.clientMessage,
            token: token,
            allowAutoFailover: true,
            preserveVirtualDisplayForFailover: true,
            isHostUpdateRelaunch: true,
            hostUpdateReconnectTarget: targetVersion
        )
    }

    var activeFailoverMaxCycles: Int {
        pendingHostUpdateReconnect != nil ? failoverConfig.hostUpdateMaxCycles : failoverConfig.maxCycles
    }

    func consumePostHostUpdateCompletion(resolvedHostName: String) {
        guard let completed = pendingHostUpdateReconnect else {
            return
        }
        pendingHostUpdateReconnect = nil
        productivity.hostUpdate.completionNotice = ClientHostUpdateCopy.completionMessage(
            hostName: resolvedHostName,
            targetVersion: completed.targetVersion
        )
    }

    func consumePostHostUpdateExhaustionDetail(defaultDetail: LocalizedStringResource) -> LocalizedStringResource {
        let hadHostUpdate = pendingHostUpdateReconnect != nil
        pendingHostUpdateReconnect = nil
        return hadHostUpdate ? ClientHostUpdateCopy.reconnectExhaustedMessage : defaultDetail
    }

    func beginPostHostUpdateReconnect(for record: PairedHostRecord, targetVersion: HostUpdateVersionInfo?) {
        guard !faceIDLockController.shouldBlockVideoFrames,
              pairedHosts.contains(where: { $0.publicKeyHex == record.publicKeyHex })
        else {
            cancelFailover()
            return
        }
        pendingHostUpdateReconnect = PendingHostUpdateReconnect(
            hostPublicKeyHex: record.publicKeyHex,
            hostName: record.hostName,
            targetVersion: targetVersion
        )
        beginAutomaticFailover(for: record, reason: nil)
    }

    func failoverStatusForCycle(
        hostName: String,
        activeRoute: TransportRoute?,
        cycle: Int,
        maxCycles: Int
    ) -> FailoverStatus {
        if let pendingUpdate = pendingHostUpdateReconnect {
            return .reconnectingAfterHostUpdate(
                hostName: hostName,
                targetVersion: pendingUpdate.targetVersion?.version,
                cycle: cycle,
                maxCycles: maxCycles
            )
        }
        return .reconnecting(hostName: hostName, activeRoute: activeRoute, cycle: cycle, maxCycles: maxCycles)
    }

    private func shouldAutoCheckOnOpen(_ state: HostUpdateState) -> Bool {
        switch state {
        case .idle, .upToDate, .failed, .unavailable:
            true
        case .checking, .available, .downloading, .extracting, .readyToInstall, .installing, .relaunching:
            false
        }
    }
}
