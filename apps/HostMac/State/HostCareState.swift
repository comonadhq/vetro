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

final class HostCareAuthorityGate: Sendable {
    private struct State {
        var authorizedSessionID: UUID?
        var generation: UInt64 = 0
        var previewEpoch: UInt64 = 0
        var revocationReasons: [UInt64: CareActionStatus] = [:]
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
            current.previewEpoch &+= 1
            if current.authorizedSessionID != nil {
                recordRevocationReason(reason, for: current.generation, in: &current)
                current.generation &+= 1
                current.authorizedSessionID = nil
            }
        }
    }

    @discardableResult
    func bumpPreviewEpoch() -> UInt64 {
        state.withLock { current in
            current.previewEpoch &+= 1
            return current.previewEpoch
        }
    }

    func currentPreviewEpoch() -> UInt64 {
        state.withLock { $0.previewEpoch }
    }

    func captureConfirmGrant(for sessionID: UUID) -> CareConfirmGrant? {
        state.withLock { current in
            guard current.authorizedSessionID == sessionID else {
                return nil
            }
            return CareConfirmGrant(sessionID: sessionID, generation: current.generation)
        }
    }

    func revocationStatus(for grant: CareConfirmGrant, expectedEpoch: UInt64? = nil) -> CareActionStatus? {
        state.withLock { current in
            if current.authorizedSessionID == grant.sessionID,
               current.generation == grant.generation {
                if let expectedEpoch, current.previewEpoch != expectedEpoch {
                    return .refusedStalePreview
                }
                return nil
            }
            return current.revocationReasons[grant.generation] ?? .refusedNotReady
        }
    }

    func isValid(_ grant: CareConfirmGrant, expectedEpoch: UInt64? = nil) -> Bool {
        revocationStatus(for: grant, expectedEpoch: expectedEpoch) == nil
    }

    func performAuthorizedSend(
        _ grant: CareConfirmGrant,
        expectedEpoch: UInt64? = nil,
        _ submit: () -> Void
    ) -> CareActionStatus? {
        state.withLock { current in
            if current.authorizedSessionID == grant.sessionID,
               current.generation == grant.generation {
                if let expectedEpoch, current.previewEpoch != expectedEpoch {
                    return .refusedStalePreview
                }
                submit()
                return nil
            }
            return current.revocationReasons[grant.generation] ?? .refusedNotReady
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
    let unlockAuditLog: (any CareAuditLogging)?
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
        unlockAuditLog: (any CareAuditLogging)? = nil,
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
        self.unlockAuditLog = unlockAuditLog ?? auditLog
        self.walkTimeLimit = walkTimeLimit
        self.clock = clock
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
    var unlockAuditWriter: CareAuditWriter
    var approvalAuditWriter: CareAuditWriter
    let cleanup: HostCleanup
    let uninstall: HostUninstall
    let authorityGate = HostCareAuthorityGate()
    var previewLedger = CarePreviewLedger()

    init(services: HostCareServices = HostCareServices(), enableBonjour: Bool = false) {
        let resolvedHome = services.homeDirectoryPath
            ?? FileManager.default.homeDirectoryForCurrentUser.path
        let auditDirectory = HostAuditLog.defaultApplicationSupportDirectory(
            homeDirectoryURL: URL(fileURLWithPath: resolvedHome, isDirectory: true)
        )
        let resolvedAuditLog: any CareAuditLogging = services.auditLog ?? (
            enableBonjour ? HostAuditLog(directoryURL: auditDirectory) : InMemoryCareAuditLog()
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
        auditLog = resolvedAuditLog
        auditWriter = CareAuditWriter(auditLog: resolvedAuditLog)
        unlockAuditWriter = CareAuditWriter(auditLog: resolvedUnlockAuditLog)
        approvalAuditWriter = CareAuditWriter(auditLog: approvalAuditLog)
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
