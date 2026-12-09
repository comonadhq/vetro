import CoreProtocol
import Foundation
import NetworkAdapters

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

final class CareAuditWriter: Sendable {
    private let queue = DispatchQueue(label: "uk.co.comonad.vetro.host.care-audit-io", qos: .userInitiated)
    private let auditLog: any CareAuditLogging

    init(auditLog: any CareAuditLogging) {
        self.auditLog = auditLog
    }

    func reserveForRead(_ attempt: CareAuditAttempt) async -> CareAuditReservationToken? {
        await withCheckedContinuation { continuation in
            queue.async { [auditLog] in
                continuation.resume(returning: auditLog.reserveForRead(attempt))
            }
        }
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
    let cleanup: HostCleanup
    let uninstall: HostUninstall
    let authorityGate = HostCareAuthorityGate()
    var previewLedger = CarePreviewLedger()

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
        auditWriter = CareAuditWriter(auditLog: resolvedAuditLog)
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
