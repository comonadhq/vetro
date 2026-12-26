import CoreProtocol
import Foundation

struct HostUninstallPreviewOutcome: Equatable, Sendable {
    let payload: UninstallPreviewPayload
    let preview: CarePreview
}

struct HostUninstallRefusal: Error, Equatable, Sendable {
    let status: CareActionStatus
    let reason: CareDenialReason
    let path: String
}

struct HostUninstallConfirmOutcome: Equatable, Sendable {
    let result: CareActionResult
    let trashedURL: URL?
    let paths: [String]
    let denials: [CareAuditDenial]
}

struct ApprovedApplicationRoot: Equatable, Sendable {
    let path: String
    let identity: CareFileIdentity
}

struct HostUninstall: Sendable {
    static let defaultWalkTimeLimit: Duration = .seconds(5)

    let homeDirectoryPath: String
    let configuredApplicationRoots: [String]
    let approvedRootsAtInit: [String: CareFileIdentity]
    let hostBundleID: String
    let hostBundlePath: String
    let files: any CareFilePort
    let runningApps: any RunningApplicationsPort
    let walkTimeLimit: Duration
    let now: @Sendable () -> ContinuousClock.Instant

    init(
        homeDirectoryPath: String,
        allowedApplicationRoots: [String]? = nil,
        hostBundleID: String = Bundle.main.bundleIdentifier ?? "uk.co.comonad.vetro.host",
        hostBundlePath: String = Bundle.main.bundlePath,
        files: any CareFilePort,
        runningApps: any RunningApplicationsPort,
        walkTimeLimit: Duration = HostUninstall.defaultWalkTimeLimit,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        let rawHome = CarePathNormalizer.normalizeAbsolutePath(homeDirectoryPath)
        let normalizedHome = CareFiles.canonicalRealPath(rawHome)
        self.homeDirectoryPath = normalizedHome
        let rawRoots = (allowedApplicationRoots ?? [
            "/Applications",
            CarePathNormalizer.join(normalizedHome, "Applications")
        ]).map { root in
            Self.rewriteHomePrefix(
                CarePathNormalizer.normalizeAbsolutePath(root),
                rawHome: rawHome,
                canonicalHome: normalizedHome
            )
        }
        var verifiedRoots: [String] = []
        var rootIdentities: [String: CareFileIdentity] = [:]
        for root in rawRoots {
            if let identity = CareFiles.verifiedDirectoryIdentity(at: root) {
                verifiedRoots.append(root)
                rootIdentities[root] = identity
            } else if !FileManager.default.fileExists(atPath: root) {
                var statBuf = stat()
                if lstat(root, &statBuf) != 0 {
                    verifiedRoots.append(root)
                }
            }
        }
        configuredApplicationRoots = verifiedRoots
        approvedRootsAtInit = rootIdentities
        self.hostBundleID = hostBundleID
        self.hostBundlePath = CareFiles.canonicalRealPath(hostBundlePath)
        self.files = files
        self.runningApps = runningApps
        self.walkTimeLimit = walkTimeLimit
        self.now = now
    }

    func listInstalledApps(requestID: UUID) -> CareAppList {
        let deadline = now() + walkTimeLimit
        let running = runningApps.runningApps()
        var descriptors: [InstalledAppDescriptor] = []
        var didHitTimeLimit = false

        for root in activeVerifiedRoots() {
            if now() >= deadline {
                didHitTimeLimit = true
                break
            }
            if scanApplicationsRoot(root.path, running: running, deadline: deadline, descriptors: &descriptors) {
                didHitTimeLimit = true
                break
            }
        }

        descriptors.sort { lhs, rhs in
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return packAppList(requestID: requestID, descriptors: descriptors, didHitTimeLimit: didHitTimeLimit)
    }

    func buildPreview(
        requestID: UUID,
        sessionID: UUID,
        bundlePath: String
    ) -> Result<HostUninstallPreviewOutcome, HostUninstallRefusal> {
        let deadline = now() + walkTimeLimit
        guard now() < deadline else {
            return .failure(HostUninstallRefusal(
                status: .refusedPolicy,
                reason: .walkTimedOut,
                path: bundlePath
            ))
        }
        switch evaluateBundle(at: bundlePath, deadline: deadline) {
        case let .failure(refusal):
            return .failure(refusal)
        case let .success(info):
            let sizeResult = files.size(at: info.bundlePath, deadline: deadline, now: now)
            let previewID = UUID()
            guard let payload = try? UninstallPreviewPayload(
                requestID: requestID,
                previewID: previewID,
                appName: info.metadata.name,
                bundleID: info.metadata.bundleID,
                bundlePath: info.bundlePath,
                bundleSizeBytes: sizeResult.bytes,
                partialSizeReason: sizeResult.partialReason,
                preservedData: [.documents, .containers, .caches]
            ) else {
                return .failure(HostUninstallRefusal(
                    status: .refusedPolicy,
                    reason: .outsideAllowlist,
                    path: bundlePath
                ))
            }
            let target = CareUninstallTargetItem(
                appName: info.metadata.name,
                bundleID: info.metadata.bundleID,
                bundlePath: info.bundlePath,
                bundleIdentity: info.bundleIdentity,
                rootPath: info.rootPath,
                rootIdentity: info.rootIdentity,
                bundleSizeBytes: sizeResult.bytes
            )
            let preview = CarePreview(previewID: previewID, sessionID: sessionID, kind: .uninstall(target))
            return .success(HostUninstallPreviewOutcome(payload: payload, preview: preview))
        }
    }

    func confirm(
        target: CareUninstallTargetItem,
        requestID: UUID,
        previewID: UUID,
        authorizeMutation: @Sendable (() -> Result<URL, CareFileMutationError>)
            -> Result<URL, CareFileMutationError>? = { $0() }
    ) -> HostUninstallConfirmOutcome {
        switch evaluateBundle(at: target.bundlePath) {
        case let .failure(refusal):
            return makeRefusalConfirm(requestID: requestID, previewID: previewID, refusal: refusal)
        case let .success(info):
            guard info.bundleIdentity == target.bundleIdentity,
                  info.rootPath == target.rootPath,
                  info.rootIdentity == target.rootIdentity,
                  info.metadata.bundleID == target.bundleID
            else {
                return makeRefusalConfirm(
                    requestID: requestID,
                    previewID: previewID,
                    refusal: HostUninstallRefusal(
                        status: .refusedPolicy,
                        reason: .disappeared,
                        path: target.bundlePath
                    )
                )
            }
            guard let trashResult = authorizeMutation({
                files.trash(
                    at: target.bundlePath,
                    expectedIdentity: target.bundleIdentity,
                    withinRoot: target.rootPath,
                    expectedRootIdentity: target.rootIdentity,
                    item: .appBundle(bundleID: target.bundleID)
                )
            }) else {
                let refusal = HostUninstallRefusal(
                    status: .refusedViewOnly,
                    reason: .permissionDenied,
                    path: target.bundlePath
                )
                return makeRefusalConfirm(requestID: requestID, previewID: previewID, refusal: refusal)
            }
            switch trashResult {
            case let .success(trashedURL):
                let result = makeSuccessResult(requestID: requestID, previewID: previewID, freedBytes: 0)
                return HostUninstallConfirmOutcome(
                    result: result,
                    trashedURL: trashedURL,
                    paths: [target.bundlePath],
                    denials: []
                )
            case let .failure(error):
                let status: CareActionStatus = error.reason == .permissionDenied ? .refusedPolicy : .failed
                let refusal = HostUninstallRefusal(status: status, reason: error.reason, path: target.bundlePath)
                return makeRefusalConfirm(
                    requestID: requestID,
                    previewID: previewID,
                    refusal: refusal,
                    recoveryPath: error.recoveryPath
                )
            }
        }
    }

    static func status(for denial: CareDenialReason) -> CareActionStatus {
        switch denial {
        case .vetroHostProtected: .refusedVetroHost
        case .runningApp: .refusedRunningApp
        case .systemProtected, .restrictedBundle: .refusedProtected
        case .outsideAllowlist, .appContainer, .appleOwnedPath, .symlink,
             .notRegularFile, .auditLogProtected, .permissionDenied,
             .notAppBundle, .disappeared, .walkTimedOut, .removalFailed,
             .inUse, .inCloud, .interrupted, .holdsPrograms:
            .refusedPolicy
        }
    }
}

private extension HostUninstall {
    func packAppList(
        requestID: UUID,
        descriptors: [InstalledAppDescriptor],
        didHitTimeLimit: Bool
    ) -> CareAppList {
        var usedBytes = 48
        var included: [InstalledAppDescriptor] = []
        var omittedCount: UInt32 = 0

        for app in descriptors {
            let bundleIDBytes = app.bundleID.map { 2 + $0.utf8.count } ?? 0
            let denialBytes = app.denialReason == nil ? 0 : 1
            let entryBytes = (2 + app.name.utf8.count)
                + 1 + bundleIDBytes
                + (2 + app.bundlePath.utf8.count)
                + 8 + 1 + denialBytes
            if included.count >= CareWireLimits.maxAppDescriptors
                || usedBytes + entryBytes > CareWireLimits.maxPayloadBytes {
                omittedCount &+= 1
                continue
            }
            usedBytes += entryBytes
            included.append(app)
        }

        do {
            return try CareAppList(
                requestID: requestID,
                apps: included,
                omittedAppCount: omittedCount,
                didHitTimeLimit: didHitTimeLimit
            )
        } catch {
            preconditionFailure("Bounded CareAppList failed validation: \(error)")
        }
    }

    func makeRefusalConfirm(
        requestID: UUID,
        previewID: UUID,
        refusal: HostUninstallRefusal,
        recoveryPath: String? = nil
    ) -> HostUninstallConfirmOutcome {
        let skipped = (try? CareSkippedEntry(path: refusal.path, reason: refusal.reason)).map { [$0] } ?? []
        let result: CareActionResult
        do {
            result = try CareActionResult(
                requestID: requestID,
                previewID: previewID,
                action: .uninstallConfirm,
                status: refusal.status,
                skippedEntries: skipped
            )
        } catch {
            preconditionFailure("Uninstall refusal CareActionResult failed validation: \(error)")
        }
        var denials = [CareAuditDenial(
            path: refusal.path,
            reason: CareAuditFormatter.denialReasonLabel(refusal.reason)
        )]
        if let recoveryPath {
            denials.append(CareAuditDenial(path: recoveryPath, reason: "rollback_recovered"))
        }
        return HostUninstallConfirmOutcome(
            result: result,
            trashedURL: nil,
            paths: [refusal.path],
            denials: denials
        )
    }

    func makeSuccessResult(
        requestID: UUID,
        previewID: UUID,
        freedBytes: UInt64
    ) -> CareActionResult {
        do {
            return try CareActionResult(
                requestID: requestID,
                previewID: previewID,
                action: .uninstallConfirm,
                status: .done,
                removedCount: 1,
                freedBytes: freedBytes
            )
        } catch {
            preconditionFailure("Uninstall success CareActionResult failed validation: \(error)")
        }
    }
}
