import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization

struct HostCareServices: Sendable {
    let homeDirectoryPath: String?
    let allowedApplicationRoots: [String]?
    let hostBundleID: String?
    let hostBundlePath: String?
    let filePort: (any CareFilePort)?
    let runningAppsPort: (any RunningApplicationsPort)?
    let auditLog: (any CareAuditLogging)?
    let walkTimeLimit: Duration
    let clock: @Sendable () -> ContinuousClock.Instant

    init(
        homeDirectoryPath: String? = nil,
        allowedApplicationRoots: [String]? = nil,
        hostBundleID: String? = nil,
        hostBundlePath: String? = nil,
        filePort: (any CareFilePort)? = nil,
        runningAppsPort: (any RunningApplicationsPort)? = nil,
        auditLog: (any CareAuditLogging)? = nil,
        walkTimeLimit: Duration = HostCleanup.defaultWalkTimeLimit,
        clock: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.homeDirectoryPath = homeDirectoryPath
        self.allowedApplicationRoots = allowedApplicationRoots
        self.hostBundleID = hostBundleID
        self.hostBundlePath = hostBundlePath
        self.filePort = filePort
        self.runningAppsPort = runningAppsPort
        self.auditLog = auditLog
        self.walkTimeLimit = walkTimeLimit
        self.clock = clock
    }
}

struct CareConfirmGrant: Equatable, Sendable {
    let sessionID: UUID
    let generation: UInt64
}

final class HostCareAuthorityGate: Sendable {
    private struct State {
        var authorizedSessionID: UUID?
        var generation: UInt64 = 0
    }

    private let state = Mutex<State>(State())

    func arm(sessionID: UUID) {
        state.withLock { current in
            if current.authorizedSessionID != sessionID {
                current.generation &+= 1
                current.authorizedSessionID = sessionID
            }
        }
    }

    func disarm(ifMatching sessionID: UUID? = nil) {
        state.withLock { current in
            if let sessionID, current.authorizedSessionID != sessionID {
                return
            }
            if current.authorizedSessionID != nil {
                current.generation &+= 1
                current.authorizedSessionID = nil
            }
        }
    }

    func captureConfirmGrant(for sessionID: UUID) -> CareConfirmGrant? {
        state.withLock { current in
            guard current.authorizedSessionID == sessionID else {
                return nil
            }
            return CareConfirmGrant(sessionID: sessionID, generation: current.generation)
        }
    }

    func performAuthorizedMutation<T>(_ grant: CareConfirmGrant, _ mutation: () -> T) -> T? {
        state.withLock { current in
            guard current.authorizedSessionID == grant.sessionID,
                  current.generation == grant.generation
            else {
                return nil
            }
            return mutation()
        }
    }
}

struct HostCareState {
    let auditLog: any CareAuditLogging
    let cleanup: HostCleanup
    let uninstall: HostUninstall
    let authorityGate = HostCareAuthorityGate()
    var previewLedger = CarePreviewLedger()
    var previewEpoch: UInt64 = 0

    init(services: HostCareServices = HostCareServices(), enableBonjour: Bool = false) {
        let resolvedHome = services.homeDirectoryPath
            ?? FileManager.default.homeDirectoryForCurrentUser.path
        let resolvedAuditLog: any CareAuditLogging = services.auditLog ?? (
            enableBonjour
                ? HostAuditLog(
                    directoryURL: HostAuditLog.defaultApplicationSupportDirectory(
                        homeDirectoryURL: URL(fileURLWithPath: resolvedHome, isDirectory: true)
                    )
                )
                : InMemoryCareAuditLog()
        )
        let resolvedFilePort: any CareFilePort = services.filePort ?? (
            enableBonjour ? CareFiles() : InertCareFilePort()
        )
        let resolvedRunningApps: any RunningApplicationsPort = services.runningAppsPort ?? (
            enableBonjour ? WorkspaceRunningApplicationsPort() : StubRunningApplicationsPort()
        )
        auditLog = resolvedAuditLog
        cleanup = HostCleanup(
            homeDirectoryPath: resolvedHome,
            auditLogDirectoryPath: resolvedAuditLog.protectedDirectoryPath,
            files: resolvedFilePort,
            walkTimeLimit: services.walkTimeLimit,
            now: services.clock
        )
        uninstall = HostUninstall(
            homeDirectoryPath: resolvedHome,
            allowedApplicationRoots: services.allowedApplicationRoots,
            hostBundleID: services.hostBundleID ?? Bundle.main.bundleIdentifier ?? "uk.co.comonad.vetro.host",
            hostBundlePath: services.hostBundlePath ?? Bundle.main.bundlePath,
            files: resolvedFilePort,
            runningApps: resolvedRunningApps,
            walkTimeLimit: services.walkTimeLimit,
            now: services.clock
        )
    }
}

struct CareSessionPeer {
    let sessionID: UUID
    let host: HostSessionArbiter
    let deviceName: String
    let peerKeyFingerprint: String
}

struct CareAuditSummary {
    let requestID: UUID
    let previewID: UUID?
    let action: CareActionKind
    let paths: [String]
    let denials: [CareAuditDenial]
    let result: CareActionStatus
    let removedCount: UInt32
    let freedBytes: UInt64

    init(
        requestID: UUID,
        previewID: UUID? = nil,
        action: CareActionKind,
        paths: [String] = [],
        denials: [CareAuditDenial] = [],
        result: CareActionStatus,
        removedCount: UInt32 = 0,
        freedBytes: UInt64 = 0
    ) {
        self.requestID = requestID
        self.previewID = previewID
        self.action = action
        self.paths = paths
        self.denials = denials
        self.result = result
        self.removedCount = removedCount
        self.freedBytes = freedBytes
    }
}

extension HostSessionController {
    func refreshCareAuthorityGate() {
        guard isHosting,
              let sessionID = activeSessionID,
              activeSessionWelcomeSent,
              !isViewOnly,
              !isForcedViewOnly
        else {
            disarmAndClearCareState()
            return
        }
        care.authorityGate.arm(sessionID: sessionID)
    }

    func disarmAndClearCareState(forSession sessionID: UUID? = nil) {
        care.authorityGate.disarm(ifMatching: sessionID)
        care.previewEpoch &+= 1
        care.previewLedger.clear(forSession: sessionID)
    }

    func handleCareControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        let peer = CareSessionPeer(
            sessionID: sessionID,
            host: host,
            deviceName: activePeerName ?? "Paired Client",
            peerKeyFingerprint: CareAuditFormatter.peerKeyFingerprint(for: activePeerPublicKey)
        )
        switch message {
        case let .listCareApps(requestID):
            await handleListCareApps(requestID: requestID, peer: peer)
            return true
        case let .requestCarePreview(requestID, target):
            switch target {
            case .cleanup:
                await handleRequestCleanupPreview(requestID: requestID, peer: peer)
            case let .uninstall(bundlePath):
                await handleRequestUninstallPreview(requestID: requestID, bundlePath: bundlePath, peer: peer)
            }
            return true
        case let .confirmCarePreview(requestID, previewID):
            await handleConfirmCarePreview(requestID: requestID, previewID: previewID, peer: peer)
            return true
        case let .cancelCarePreview(requestID, previewID):
            await handleCancelCarePreview(requestID: requestID, previewID: previewID, peer: peer)
            return true
        default:
            return false
        }
    }

    func verifyCareActionAllowed(
        action: CareActionKind,
        requestID: UUID,
        previewID: UUID?,
        peer: CareSessionPeer
    ) async -> Bool {
        guard isHosting, activeSessionID == peer.sessionID, activeSessionWelcomeSent else {
            await refuseAndAuditCareAction(
                action: action,
                status: .refusedNotReady,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return false
        }
        if isViewOnly || isForcedViewOnly {
            await refuseAndAuditCareAction(
                action: action,
                status: .refusedViewOnly,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return false
        }
        guard let phase = await peer.host.resolvedSessionPhase(for: peer.sessionID),
              isHosting,
              activeSessionID == peer.sessionID,
              activeSessionWelcomeSent
        else {
            await refuseAndAuditCareAction(
                action: action,
                status: .refusedNotReady,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return false
        }
        guard !isViewOnly, !isForcedViewOnly, case .active(_, inputEnabled: true, _) = phase else {
            await refuseAndAuditCareAction(
                action: action,
                status: .refusedViewOnly,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return false
        }
        care.authorityGate.arm(sessionID: peer.sessionID)
        return true
    }

    func handleConfirmCarePreview(
        requestID: UUID,
        previewID: UUID,
        peer: CareSessionPeer
    ) async {
        let pendingAction = care.previewLedger.latestPreview?.actionForConfirm ?? .cleanupConfirm
        guard await verifyCareActionAllowed(
            action: pendingAction,
            requestID: requestID,
            previewID: previewID,
            peer: peer
        ) else {
            return
        }
        guard let preview = care.previewLedger.consumeIfNewest(previewID: previewID, sessionID: peer.sessionID) else {
            await refuseAndAuditCareAction(
                action: pendingAction,
                status: .refusedStalePreview,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return
        }
        switch preview.kind {
        case let .cleanup(targets):
            await executeConfirmedCleanup(targets: targets, requestID: requestID, previewID: previewID, peer: peer)
        case let .uninstall(target):
            await executeConfirmedUninstall(target: target, requestID: requestID, previewID: previewID, peer: peer)
        }
    }

    func handleCancelCarePreview(
        requestID: UUID,
        previewID: UUID,
        peer: CareSessionPeer
    ) async {
        let pendingAction = care.previewLedger.latestPreview?.actionForCancel ?? .cleanupCancel
        guard await verifyCareActionAllowed(
            action: pendingAction,
            requestID: requestID,
            previewID: previewID,
            peer: peer
        ) else {
            return
        }
        guard let cancelled = care.previewLedger.cancelIfNewest(
            previewID: previewID,
            sessionID: peer.sessionID
        ) else {
            await refuseAndAuditCareAction(
                action: pendingAction,
                status: .refusedStalePreview,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return
        }
        let action = cancelled.actionForCancel
        let cancelledPaths: [String] = switch cancelled.kind {
        case let .cleanup(targets): targets.map(\.displayPath)
        case let .uninstall(target): [target.bundlePath]
        }
        recordCareAudit(
            CareAuditSummary(
                requestID: requestID,
                previewID: previewID,
                action: action,
                paths: cancelledPaths,
                result: .cancelled
            ),
            peer: peer
        )
        await sendCareResult(
            try? CareActionResult(requestID: requestID, previewID: previewID, action: action, status: .cancelled),
            peer: peer
        )
    }

    @discardableResult
    func recordCareAudit(_ summary: CareAuditSummary, peer: CareSessionPeer) -> Bool {
        let ok = care.auditLog.record(CareAuditAttempt(
            deviceName: peer.deviceName,
            peerKeyFingerprint: peer.peerKeyFingerprint,
            sessionID: peer.sessionID,
            requestID: summary.requestID,
            previewID: summary.previewID,
            action: summary.action,
            paths: summary.paths,
            denials: summary.denials,
            result: summary.result,
            removedCount: summary.removedCount,
            freedBytes: summary.freedBytes
        ))
        if !ok {
            lastError = HostErrorNotice(area: .session, message: "Could not write the care audit log.")
        }
        return ok
    }

    func verifyCareAuditWritable(
        action: CareActionKind,
        requestID: UUID,
        previewID: UUID?,
        peer: CareSessionPeer
    ) async -> Bool {
        let auditLog = care.auditLog
        let writable = await Task.detached(priority: .userInitiated) {
            auditLog.verifyWritable()
        }.value
        guard writable else {
            lastError = HostErrorNotice(area: .session, message: "Could not write the care audit log.")
            await sendCareResult(
                try? CareActionResult(requestID: requestID, previewID: previewID, action: action, status: .failed),
                peer: peer
            )
            return false
        }
        return true
    }

    func sendCareMessage(_ message: ControlMessage, peer: CareSessionPeer) async {
        guard let payload = try? message.encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        try? await peer.host.sendFrame(frame, forSession: peer.sessionID)
    }

    func sendCareResult(_ result: CareActionResult?, peer: CareSessionPeer) async {
        guard let result else {
            return
        }
        await sendCareMessage(.careActionResult(result), peer: peer)
    }

    func recordPreNegotiationCareRefusal(_ rejection: PreNegotiationCareRejection) {
        let summary: CareAuditSummary? = switch rejection.message {
        case let .listCareApps(requestID):
            CareAuditSummary(requestID: requestID, action: .listApps, result: .refusedNotReady)
        case let .requestCarePreview(requestID, .cleanup):
            CareAuditSummary(requestID: requestID, action: .cleanupPreview, result: .refusedNotReady)
        case let .requestCarePreview(requestID, .uninstall(bundlePath)):
            CareAuditSummary(
                requestID: requestID,
                action: .uninstallPreview,
                paths: [bundlePath],
                result: .refusedNotReady
            )
        case let .confirmCarePreview(requestID, previewID):
            CareAuditSummary(
                requestID: requestID,
                previewID: previewID,
                action: .cleanupConfirm,
                result: .refusedNotReady
            )
        case let .cancelCarePreview(requestID, previewID):
            CareAuditSummary(
                requestID: requestID,
                previewID: previewID,
                action: .cleanupCancel,
                result: .refusedNotReady
            )
        default:
            nil
        }
        guard let summary else {
            return
        }
        let deviceName = pairedPeers
            .first(where: { $0.publicKeyHex == rejection.peerPublicKey.hexString })?.name ?? "Paired Client"
        let fingerprint = CareAuditFormatter.peerKeyFingerprint(for: rejection.peerPublicKey)
        care.auditLog.record(CareAuditAttempt(
            deviceName: deviceName,
            peerKeyFingerprint: fingerprint,
            sessionID: rejection.sessionID,
            requestID: summary.requestID,
            previewID: summary.previewID,
            action: summary.action,
            paths: summary.paths,
            denials: [CareAuditDenial(path: summary.paths.first, reason: "refused_not_ready")],
            result: .refusedNotReady
        ))
    }

    func refuseAndAuditCareAction(
        action: CareActionKind,
        status: CareActionStatus,
        requestID: UUID,
        previewID: UUID?,
        peer: CareSessionPeer
    ) async {
        let reason = CareAuditFormatter.statusLabel(status)
        recordCareAudit(
            CareAuditSummary(
                requestID: requestID,
                previewID: previewID,
                action: action,
                denials: [CareAuditDenial(path: nil, reason: reason)],
                result: status
            ),
            peer: peer
        )
        await sendCareResult(
            try? CareActionResult(requestID: requestID, previewID: previewID, action: action, status: status),
            peer: peer
        )
    }
}
