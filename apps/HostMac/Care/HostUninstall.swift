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

struct HostUninstall: Sendable {
    static let defaultWalkTimeLimit: Duration = .seconds(5)

    let homeDirectoryPath: String
    let allowedApplicationRoots: [String]
    let rawToCanonicalRootMap: [(raw: String, canonical: String)]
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
        let normalizedHome = CareFiles.canonicalRealPath(homeDirectoryPath)
        self.homeDirectoryPath = normalizedHome
        let rawRoots = (allowedApplicationRoots ?? [
            "/Applications",
            CarePathNormalizer.join(normalizedHome, "Applications")
        ]).map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        let canonicalRoots = rawRoots.map(CareFiles.canonicalRealPath)
        self.allowedApplicationRoots = canonicalRoots
        rawToCanonicalRootMap = Array(zip(rawRoots, canonicalRoots))
        self.hostBundleID = hostBundleID
        self.hostBundlePath = CareFiles.canonicalRealPath(hostBundlePath)
        self.files = files
        self.runningApps = runningApps
        self.walkTimeLimit = walkTimeLimit
        self.now = now
    }

    func listInstalledApps(requestID: UUID) -> CareAppList {
        let deadline = now() + walkTimeLimit
        var descriptors: [InstalledAppDescriptor] = []
        var didHitTimeLimit = false

        for root in allowedApplicationRoots {
            if now() >= deadline {
                didHitTimeLimit = true
                break
            }
            if scanApplicationsRoot(root, deadline: deadline, descriptors: &descriptors) {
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
        switch evaluateBundle(at: bundlePath) {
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
        isAuthorized: @Sendable () -> Bool = { true }
    ) -> HostUninstallConfirmOutcome {
        guard isAuthorized() else {
            return makeRefusalConfirm(
                requestID: requestID,
                previewID: previewID,
                refusal: HostUninstallRefusal(
                    status: .refusedViewOnly,
                    reason: .permissionDenied,
                    path: target.bundlePath
                )
            )
        }
        switch evaluateBundle(at: target.bundlePath) {
        case let .failure(refusal):
            return makeRefusalConfirm(requestID: requestID, previewID: previewID, refusal: refusal)
        case .success:
            switch files.trash(
                at: target.bundlePath,
                expectedIdentity: nil,
                withinRoot: nil,
                expectedRootIdentity: nil
            ) {
            case let .success(trashedURL):
                let result = makeSuccessResult(
                    requestID: requestID,
                    previewID: previewID,
                    freedBytes: target.bundleSizeBytes
                )
                return HostUninstallConfirmOutcome(
                    result: result,
                    trashedURL: trashedURL,
                    paths: [target.bundlePath],
                    denials: []
                )
            case let .failure(reason):
                let status: CareActionStatus = reason == .permissionDenied ? .refusedPolicy : .failed
                return makeRefusalConfirm(
                    requestID: requestID,
                    previewID: previewID,
                    refusal: HostUninstallRefusal(status: status, reason: reason, path: target.bundlePath)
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
             .notAppBundle, .disappeared, .walkTimedOut, .removalFailed:
            .refusedPolicy
        }
    }
}

private struct EvaluatedAppBundle {
    let bundlePath: String
    let metadata: CareAppBundleMetadata
}

private extension HostUninstall {
    func scanApplicationsRoot(
        _ rootPath: String,
        deadline: ContinuousClock.Instant,
        descriptors: inout [InstalledAppDescriptor]
    ) -> Bool {
        var didHitTimeLimit = false
        let result = files.forEachDirectoryEntry(at: rootPath, deadline: deadline, now: now) { name in
            if didHitTimeLimit || now() >= deadline {
                didHitTimeLimit = true
                return
            }
            let entryPath = CarePathNormalizer.join(rootPath, name)
            if name.lowercased().hasSuffix(".app") {
                if let inspected = inspectAppDescriptor(at: entryPath, rootPath: rootPath, deadline: deadline) {
                    descriptors.append(inspected.descriptor)
                    if inspected.didHitTimeLimit {
                        didHitTimeLimit = true
                    }
                }
            } else if scanSubfolder(entryPath, rootPath: rootPath, deadline: deadline, descriptors: &descriptors) {
                didHitTimeLimit = true
            }
        }
        if case .success(true) = result {
            return true
        }
        return didHitTimeLimit
    }

    func scanSubfolder(
        _ folderPath: String,
        rootPath: String,
        deadline: ContinuousClock.Instant,
        descriptors: inout [InstalledAppDescriptor]
    ) -> Bool {
        guard case let .success(attrs) = files.attributes(at: folderPath, withinRoot: rootPath),
              attrs.isDirectory,
              !attrs.isSymlink,
              !attrs.hasSymlinkAncestor
        else {
            return false
        }
        var didHitTimeLimit = false
        let result = files.forEachDirectoryEntry(at: folderPath, deadline: deadline, now: now) { name in
            guard name.lowercased().hasSuffix(".app") else {
                return
            }
            if didHitTimeLimit || now() >= deadline {
                didHitTimeLimit = true
                return
            }
            let bundlePath = CarePathNormalizer.join(folderPath, name)
            if let inspected = inspectAppDescriptor(at: bundlePath, rootPath: rootPath, deadline: deadline) {
                descriptors.append(inspected.descriptor)
                if inspected.didHitTimeLimit {
                    didHitTimeLimit = true
                }
            }
        }
        if case .success(true) = result {
            return true
        }
        return didHitTimeLimit
    }

    func inspectAppDescriptor(
        at bundlePath: String,
        rootPath: String,
        deadline: ContinuousClock.Instant
    ) -> (descriptor: InstalledAppDescriptor, didHitTimeLimit: Bool)? {
        let attrsResult = files.attributes(at: bundlePath, withinRoot: rootPath)
        let metadata = files.readAppBundleMetadata(at: bundlePath)
        let denialReason: CareDenialReason?
        let sizeBytes: UInt64
        var didHitTimeLimit = false
        switch attrsResult {
        case let .failure(reason):
            denialReason = reason
            sizeBytes = 0
        case let .success(attrs):
            let candidate = makeUninstallCandidate(from: attrs, metadata: metadata)
            switch careVerdict(.uninstall(candidate)) {
            case .allow(.trashAppBundle):
                denialReason = nil
            case let .deny(reason):
                denialReason = reason
            case .allow(.removeCleanupFile):
                denialReason = .outsideAllowlist
            }
            let sizeResult = files.size(at: bundlePath, deadline: deadline, now: now)
            sizeBytes = sizeResult.bytes
            didHitTimeLimit = sizeResult.didHitTimeLimit
        }
        guard let descriptor = try? InstalledAppDescriptor(
            name: metadata.name,
            bundleID: metadata.bundleID,
            bundlePath: bundlePath,
            sizeBytes: sizeBytes,
            denialReason: denialReason
        ) else {
            return nil
        }
        return (descriptor, didHitTimeLimit)
    }

    func evaluateBundle(at rawBundlePath: String) -> Result<EvaluatedAppBundle, HostUninstallRefusal> {
        let bundlePath = canonicalizeRootPrefix(of: rawBundlePath)
        if let parts = CarePathNormalizer.components(of: bundlePath),
           parts.first?.lowercased() == "system" {
            return .failure(HostUninstallRefusal(
                status: .refusedProtected,
                reason: .systemProtected,
                path: bundlePath
            ))
        }
        let matchedRoot = matchingRoot(for: bundlePath)
        switch files.attributes(at: bundlePath, withinRoot: matchedRoot) {
        case let .failure(reason):
            return .failure(HostUninstallRefusal(status: Self.status(for: reason), reason: reason, path: bundlePath))
        case let .success(attrs):
            let metadata = files.readAppBundleMetadata(at: bundlePath)
            let candidate = makeUninstallCandidate(from: attrs, metadata: metadata)
            switch careVerdict(.uninstall(candidate)) {
            case .allow(.trashAppBundle):
                return .success(EvaluatedAppBundle(bundlePath: bundlePath, metadata: metadata))
            case let .deny(reason):
                return .failure(HostUninstallRefusal(
                    status: Self.status(for: reason),
                    reason: reason,
                    path: bundlePath
                ))
            case .allow(.removeCleanupFile):
                return .failure(HostUninstallRefusal(
                    status: .refusedPolicy,
                    reason: .outsideAllowlist,
                    path: bundlePath
                ))
            }
        }
    }

    func canonicalizeRootPrefix(of path: String) -> String {
        guard let pathParts = CarePathNormalizer.components(of: path) else {
            return path
        }
        for pair in rawToCanonicalRootMap where pair.raw != pair.canonical {
            guard let rawParts = CarePathNormalizer.components(of: pair.raw),
                  CarePathNormalizer.isStrictDescendant(pathParts, of: rawParts)
            else {
                continue
            }
            let suffix = pathParts.dropFirst(rawParts.count).joined(separator: "/")
            return CarePathNormalizer.join(pair.canonical, suffix)
        }
        return path
    }

    func makeUninstallCandidate(
        from attrs: CareFileAttributes,
        metadata: CareAppBundleMetadata
    ) -> UninstallCandidate {
        let isRunning = runningApps.isBundleRunning(bundleID: metadata.bundleID, bundlePath: attrs.resolvedPath)
            || runningApps.isBundleRunning(bundleID: metadata.bundleID, bundlePath: attrs.candidatePath)
        return UninstallCandidate(
            homeDirectoryPath: homeDirectoryPath,
            allowedApplicationRoots: allowedApplicationRoots,
            bundlePath: attrs.candidatePath,
            resolvedPath: attrs.resolvedPath,
            bundleID: metadata.bundleID,
            hostBundleID: hostBundleID,
            hostBundlePath: hostBundlePath,
            isDirectory: attrs.isDirectory,
            isAppBundle: attrs.candidatePath.lowercased().hasSuffix(".app"),
            isSymlink: attrs.isSymlink,
            hasSymlinkAncestor: attrs.hasSymlinkAncestor,
            isRestricted: attrs.isRestricted,
            isRunning: isRunning,
            isWritable: attrs.isWritable
        )
    }

    func matchingRoot(for bundlePath: String) -> String? {
        guard let targetParts = CarePathNormalizer.components(of: bundlePath) else {
            return nil
        }
        return allowedApplicationRoots.first { root in
            guard let rootParts = CarePathNormalizer.components(of: root) else {
                return false
            }
            return CarePathNormalizer.isStrictDescendant(targetParts, of: rootParts)
        }
    }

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
        refusal: HostUninstallRefusal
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
        let denial = CareAuditDenial(
            path: refusal.path,
            reason: CareAuditFormatter.denialReasonLabel(refusal.reason)
        )
        return HostUninstallConfirmOutcome(
            result: result,
            trashedURL: nil,
            paths: [refusal.path],
            denials: [denial]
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
