import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization

enum CareSendOutcome: Equatable, Sendable {
    case sent
    case revoked
    case transportFailed
}

struct CareConfirmGrant: Equatable, Sendable {
    let sessionID: UUID
    let generation: UInt64
}

struct CarePreviewEpoch: Equatable, Sendable {
    let page: CarePage
    let number: UInt64
}

final class HostCareAuthorityGate: Sendable {
    private struct State {
        var authorizedSessionID: UUID?
        var generation: UInt64 = 0
        var previewEpochs: [CarePage: UInt64] = [:]
        var revocationReasons: [UInt64: CareActionStatus] = [:]

        func refusal(of grant: CareConfirmGrant, expectedEpoch: CarePreviewEpoch?) -> CareActionStatus? {
            guard authorizedSessionID == grant.sessionID, generation == grant.generation else {
                return revocationReasons[grant.generation] ?? .refusedNotReady
            }
            if let expectedEpoch, !isCurrent(expectedEpoch) {
                return .refusedStalePreview
            }
            return nil
        }

        func isCurrent(_ epoch: CarePreviewEpoch) -> Bool {
            previewEpochs[epoch.page, default: 0] == epoch.number
        }
    }

    private let state = Mutex<State>(State())

    func arm(sessionID: UUID) {
        state.withLock { current in
            if current.authorizedSessionID != sessionID {
                if current.authorizedSessionID != nil {
                    recordRevocationReason(.refusedNotReady, for: current.generation, in: &current)
                }
                current.generation &+= 1
                current.authorizedSessionID = sessionID
            }
        }
    }

    func disarm(ifMatching sessionID: UUID? = nil, reason: CareActionStatus = .refusedViewOnly) {
        state.withLock { current in
            if let sessionID, current.authorizedSessionID != sessionID {
                return
            }
            for page in CarePage.allCases {
                current.previewEpochs[page, default: 0] &+= 1
            }
            if current.authorizedSessionID != nil {
                recordRevocationReason(reason, for: current.generation, in: &current)
                current.generation &+= 1
                current.authorizedSessionID = nil
            }
        }
    }

    @discardableResult
    func bumpPreviewEpoch(of page: CarePage) -> CarePreviewEpoch {
        state.withLock { current in
            let number = current.previewEpochs[page, default: 0] &+ 1
            current.previewEpochs[page] = number
            return CarePreviewEpoch(page: page, number: number)
        }
    }

    func isCurrent(_ epoch: CarePreviewEpoch) -> Bool {
        state.withLock { $0.isCurrent(epoch) }
    }

    func captureConfirmGrant(for sessionID: UUID) -> CareConfirmGrant? {
        state.withLock { current in
            guard current.authorizedSessionID == sessionID else {
                return nil
            }
            return CareConfirmGrant(sessionID: sessionID, generation: current.generation)
        }
    }

    func revocationStatus(for grant: CareConfirmGrant, expectedEpoch: CarePreviewEpoch? = nil) -> CareActionStatus? {
        state.withLock { $0.refusal(of: grant, expectedEpoch: expectedEpoch) }
    }

    func isValid(_ grant: CareConfirmGrant, expectedEpoch: CarePreviewEpoch? = nil) -> Bool {
        revocationStatus(for: grant, expectedEpoch: expectedEpoch) == nil
    }

    func performAuthorizedSend(
        _ grant: CareConfirmGrant,
        expectedEpoch: CarePreviewEpoch? = nil,
        _ submit: () -> Void
    ) -> CareActionStatus? {
        state.withLock { current in
            let refusal = current.refusal(of: grant, expectedEpoch: expectedEpoch)
            if refusal == nil {
                submit()
            }
            return refusal
        }
    }

    func performSelectedSend(
        _ grant: CareConfirmGrant,
        expectedEpoch: CarePreviewEpoch?,
        _ submit: (CareActionStatus?) -> Void
    ) {
        state.withLock { submit($0.refusal(of: grant, expectedEpoch: expectedEpoch)) }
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

    private func recordRevocationReason(_ reason: CareActionStatus, for generation: UInt64, in state: inout State) {
        state.revocationReasons[generation] = reason
        if state.revocationReasons.count > 16, let oldest = state.revocationReasons.keys.min() {
            state.revocationReasons.removeValue(forKey: oldest)
        }
    }
}

struct HostCareServices: Sendable {
    let homeDirectoryPath: String?
    let allowedApplicationRoots: [String]?
    let hostBundleID: String?
    let hostBundlePath: String?
    let filePort: (any CareFilePort)?
    let runningAppsPort: (any RunningApplicationsPort)?
    let auditLog: (any CareAuditLogging)?
    let requestAuditLog: (any CareAuditLogging)?
    let unlockAuditLog: (any CareAuditLogging)?
    let cleanupSystem: (any CleanupSystemPort)?
    let cleanupLimits: CleanupScanLimits
    let openAppsPort: (any OpenAppsPort)?
    let quitTimeLimit: Duration
    let walkTimeLimit: Duration
    let clock: @Sendable () -> ContinuousClock.Instant
    let today: @Sendable () -> Date

    init(
        homeDirectoryPath: String? = nil,
        allowedApplicationRoots: [String]? = nil,
        hostBundleID: String? = nil,
        hostBundlePath: String? = nil,
        filePort: (any CareFilePort)? = nil,
        runningAppsPort: (any RunningApplicationsPort)? = nil,
        auditLog: (any CareAuditLogging)? = nil,
        requestAuditLog: (any CareAuditLogging)? = nil,
        unlockAuditLog: (any CareAuditLogging)? = nil,
        cleanupSystem: (any CleanupSystemPort)? = nil,
        cleanupLimits: CleanupScanLimits = CleanupScanLimits(),
        openAppsPort: (any OpenAppsPort)? = nil,
        quitTimeLimit: Duration = .seconds(8),
        walkTimeLimit: Duration = HostUninstall.defaultWalkTimeLimit,
        clock: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
        today: @escaping @Sendable () -> Date = Date.init
    ) {
        self.homeDirectoryPath = homeDirectoryPath
        self.allowedApplicationRoots = allowedApplicationRoots
        self.hostBundleID = hostBundleID
        self.hostBundlePath = hostBundlePath
        self.filePort = filePort
        self.runningAppsPort = runningAppsPort
        self.auditLog = auditLog
        self.requestAuditLog = requestAuditLog ?? auditLog
        self.unlockAuditLog = unlockAuditLog ?? auditLog
        self.cleanupSystem = cleanupSystem
        self.cleanupLimits = cleanupLimits
        self.openAppsPort = openAppsPort
        self.quitTimeLimit = quitTimeLimit
        self.walkTimeLimit = walkTimeLimit
        self.clock = clock
        self.today = today
    }
}

final class CareAuditWriter: Sendable {
    private let queue = DispatchQueue(label: "uk.co.comonad.vetro.host.care-audit-io", qos: .userInitiated)
    private let auditLog: any CareAuditLogging

    init(auditLog: any CareAuditLogging) {
        self.auditLog = auditLog
    }

    func reserveForConfirm(_ attempt: CareAuditAttempt) async -> CareAuditReservationToken? {
        await withCheckedContinuation { continuation in
            queue.async { [auditLog] in
                continuation.resume(returning: auditLog.reserveForConfirm(attempt))
            }
        }
    }

    func completeConfirm(_ attempt: CareAuditAttempt, reservation: CareAuditReservationToken) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [auditLog] in
                continuation.resume(returning: auditLog.completeConfirm(attempt, reservation: reservation))
            }
        }
    }

    func record(_ attempt: CareAuditAttempt) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [auditLog] in
                continuation.resume(returning: auditLog.record(attempt))
            }
        }
    }
}

struct HostCareState {
    let auditLog: any CareAuditLogging
    let auditWriter: CareAuditWriter
    let requestAuditWriter: CareAuditWriter
    var unlockAuditWriter: CareAuditWriter
    var approvalAuditWriter: CareAuditWriter
    let cleanupScanner: CleanupScanner
    let uninstall: HostUninstall
    let authorityGate = HostCareAuthorityGate()
    let now: @Sendable () -> ContinuousClock.Instant
    var previewLedger = CarePreviewLedger()
    let cleanupWork = NewestWork()
    let uninstallReads = NewestWork()
    var cleanupRun: CleanupRun?
    var openApps: HostOpenAppsState

    init(services: HostCareServices = HostCareServices(), enableBonjour: Bool = false) {
        let resolvedHome = services.homeDirectoryPath
            ?? FileManager.default.homeDirectoryForCurrentUser.path
        let auditDirectory = HostAuditLog.defaultApplicationSupportDirectory(
            homeDirectoryURL: URL(fileURLWithPath: resolvedHome, isDirectory: true)
        )
        let resolvedAuditLog: any CareAuditLogging = services.auditLog ?? (
            enableBonjour ? HostAuditLog(directoryURL: auditDirectory) : InMemoryCareAuditLog()
        )
        let requestAuditLog: any CareAuditLogging = services.requestAuditLog ?? (
            enableBonjour
                ? HostAuditLog(directoryURL: auditDirectory.appendingPathComponent("requests", isDirectory: true))
                : resolvedAuditLog
        )
        let resolvedUnlockAuditLog: any CareAuditLogging = services.unlockAuditLog ?? (
            enableBonjour
                ? HostAuditLog(directoryURL: auditDirectory.appendingPathComponent("unlock", isDirectory: true))
                : resolvedAuditLog
        )
        let approvalAuditLog: any CareAuditLogging = services.auditLog ?? (
            enableBonjour
                ? HostAuditLog(directoryURL: auditDirectory.appendingPathComponent("approvals", isDirectory: true))
                : resolvedAuditLog
        )
        let resolvedFilePort: any CareFilePort = services.filePort ?? (
            enableBonjour ? CareFiles() : InertCareFilePort()
        )
        let resolvedRunningApps: any RunningApplicationsPort = services.runningAppsPort ?? (
            enableBonjour ? WorkspaceRunningApplicationsPort() : StubRunningApplicationsPort()
        )
        let hostBundlePath = CareFiles.canonicalRealPath(services.hostBundlePath ?? Bundle.main.bundlePath)
        now = services.clock
        openApps = HostOpenAppsState(
            port: services.openAppsPort ?? (enableBonjour ? SystemOpenAppsPort() : InertOpenAppsPort()),
            quitTimeLimit: services.quitTimeLimit
        )
        auditLog = resolvedAuditLog
        auditWriter = CareAuditWriter(auditLog: resolvedAuditLog)
        requestAuditWriter = CareAuditWriter(auditLog: requestAuditLog)
        unlockAuditWriter = CareAuditWriter(auditLog: resolvedUnlockAuditLog)
        approvalAuditWriter = CareAuditWriter(auditLog: approvalAuditLog)
        cleanupScanner = CleanupScanner(
            homeDirectoryPath: CareFiles.canonicalRealPath(resolvedHome),
            auditLogDirectoryPath: CareFiles.canonicalRealPath(resolvedAuditLog.protectedDirectoryPath),
            hostBundlePath: hostBundlePath,
            files: resolvedFilePort,
            system: services.cleanupSystem ?? (enableBonjour ? SystemCleanupPort() : InertCleanupPort()),
            limits: services.cleanupLimits,
            now: services.clock,
            today: services.today
        )
        uninstall = HostUninstall(
            homeDirectoryPath: resolvedHome,
            allowedApplicationRoots: services.allowedApplicationRoots,
            hostBundleID: services.hostBundleID ?? Bundle.main.bundleIdentifier ?? "uk.co.comonad.vetro.host",
            hostBundlePath: hostBundlePath,
            files: resolvedFilePort,
            runningApps: resolvedRunningApps,
            walkTimeLimit: services.walkTimeLimit,
            now: services.clock
        )
    }
}

extension HostCareState {
    func auditWriter(for action: CareActionKind) -> CareAuditWriter {
        switch action {
        case .cleanupConfirm, .uninstallConfirm: auditWriter
        case .listApps, .cleanupPreview, .cleanupCancel, .uninstallPreview, .uninstallCancel: requestAuditWriter
        }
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
    let moves: [CareAuditMove]
    let result: CareActionStatus
    let removedCount: UInt32
    let freedBytes: UInt64

    init(
        requestID: UUID,
        previewID: UUID? = nil,
        action: CareActionKind,
        paths: [String] = [],
        denials: [CareAuditDenial] = [],
        moves: [CareAuditMove] = [],
        result: CareActionStatus,
        removedCount: UInt32 = 0,
        freedBytes: UInt64 = 0
    ) {
        self.requestID = requestID
        self.previewID = previewID
        self.action = action
        self.paths = paths
        self.denials = denials
        self.moves = moves
        self.result = result
        self.removedCount = removedCount
        self.freedBytes = freedBytes
    }
}
