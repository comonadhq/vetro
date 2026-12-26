import CoreProtocol
import Foundation

struct EvaluatedAppBundle {
    let bundlePath: String
    let bundleIdentity: CareFileIdentity
    let rootPath: String
    let rootIdentity: CareFileIdentity
    let metadata: CareAppBundleMetadata
}

extension HostUninstall {
    func scanApplicationsRoot(
        _ rootPath: String,
        running: RunningApps,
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
                let inspected = inspectAppDescriptor(
                    at: entryPath,
                    rootPath: rootPath,
                    running: running,
                    deadline: deadline
                )
                if let descriptor = inspected.descriptor {
                    descriptors.append(descriptor)
                }
                if inspected.didHitTimeLimit {
                    didHitTimeLimit = true
                }
            } else if scanSubfolder(
                entryPath,
                rootPath: rootPath,
                running: running,
                deadline: deadline,
                descriptors: &descriptors
            ) {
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
        running: RunningApps,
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
            let inspected = inspectAppDescriptor(
                at: bundlePath,
                rootPath: rootPath,
                running: running,
                deadline: deadline
            )
            if let descriptor = inspected.descriptor {
                descriptors.append(descriptor)
            }
            if inspected.didHitTimeLimit {
                didHitTimeLimit = true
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
        running: RunningApps,
        deadline: ContinuousClock.Instant
    ) -> (descriptor: InstalledAppDescriptor?, didHitTimeLimit: Bool) {
        let attrsResult = files.attributes(at: bundlePath, withinRoot: rootPath)
        let metadata = files.readAppBundleMetadata(at: bundlePath, deadline: deadline, now: now)
        if metadata.didHitTimeLimit {
            return (nil, true)
        }
        let denialReason: CareDenialReason?
        let sizeBytes: UInt64
        var didHitTimeLimit = false
        switch attrsResult {
        case let .failure(reason):
            denialReason = reason
            sizeBytes = 0
        case let .success(attrs):
            let candidate = makeUninstallCandidate(
                from: attrs,
                metadata: metadata,
                running: running,
                verifiedRootPaths: [rootPath]
            )
            switch CarePolicy.uninstallVerdict(candidate) {
            case .allow(.trashAppBundle):
                denialReason = nil
            case let .deny(reason):
                denialReason = reason
            case .allow(.deleteCleanupItem), .allow(.trashCleanupItem):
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
            return (nil, didHitTimeLimit)
        }
        return (descriptor, didHitTimeLimit)
    }

    func evaluateBundle(
        at rawBundlePath: String,
        deadline: ContinuousClock.Instant? = nil
    ) -> Result<EvaluatedAppBundle, HostUninstallRefusal> {
        let bundlePath = CarePathNormalizer.normalizeAbsolutePath(rawBundlePath)
        if let parts = CarePathNormalizer.components(of: bundlePath),
           parts.first?.lowercased() == "system" {
            return .failure(HostUninstallRefusal(
                status: .refusedProtected,
                reason: .systemProtected,
                path: bundlePath
            ))
        }
        let verifiedRoots = activeVerifiedRoots()
        guard let matchedRoot = matchingRoot(for: bundlePath, in: verifiedRoots) else {
            return .failure(HostUninstallRefusal(
                status: .refusedPolicy,
                reason: .outsideAllowlist,
                path: bundlePath
            ))
        }
        switch files.attributes(at: bundlePath, withinRoot: matchedRoot.path) {
        case let .failure(reason):
            return .failure(HostUninstallRefusal(status: Self.status(for: reason), reason: reason, path: bundlePath))
        case let .success(attrs):
            let metadata = files.readAppBundleMetadata(at: bundlePath, deadline: deadline, now: now)
            if metadata.didHitTimeLimit {
                return .failure(HostUninstallRefusal(
                    status: Self.status(for: .walkTimedOut),
                    reason: .walkTimedOut,
                    path: bundlePath
                ))
            }
            let candidate = makeUninstallCandidate(
                from: attrs,
                metadata: metadata,
                running: runningApps.runningApps(),
                verifiedRootPaths: verifiedRoots.map(\.path)
            )
            switch CarePolicy.uninstallVerdict(candidate) {
            case .allow(.trashAppBundle):
                return .success(EvaluatedAppBundle(
                    bundlePath: bundlePath,
                    bundleIdentity: attrs.identity,
                    rootPath: matchedRoot.path,
                    rootIdentity: matchedRoot.identity,
                    metadata: metadata
                ))
            case let .deny(reason):
                return .failure(HostUninstallRefusal(
                    status: Self.status(for: reason),
                    reason: reason,
                    path: bundlePath
                ))
            case .allow(.deleteCleanupItem), .allow(.trashCleanupItem):
                return .failure(HostUninstallRefusal(
                    status: .refusedPolicy,
                    reason: .outsideAllowlist,
                    path: bundlePath
                ))
            }
        }
    }

    static func rewriteHomePrefix(_ path: String, rawHome: String, canonicalHome: String) -> String {
        guard rawHome != canonicalHome,
              let pathParts = CarePathNormalizer.components(of: path),
              let rawHomeParts = CarePathNormalizer.components(of: rawHome),
              CarePathNormalizer.isExactStrictDescendant(pathParts, of: rawHomeParts)
        else {
            return path
        }
        let suffix = pathParts.dropFirst(rawHomeParts.count).joined(separator: "/")
        return CarePathNormalizer.join(canonicalHome, suffix)
    }

    func activeVerifiedRoots() -> [ApprovedApplicationRoot] {
        configuredApplicationRoots.compactMap { root in
            guard let liveIdentity = CareFiles.verifiedDirectoryIdentity(at: root) else {
                return nil
            }
            if let pinnedIdentity = approvedRootsAtInit[root], pinnedIdentity != liveIdentity {
                return nil
            }
            return ApprovedApplicationRoot(path: root, identity: liveIdentity)
        }
    }

    func makeUninstallCandidate(
        from attrs: CareFileAttributes,
        metadata: CareAppBundleMetadata,
        running: RunningApps,
        verifiedRootPaths: [String]
    ) -> UninstallCandidate {
        UninstallCandidate(
            homeDirectoryPath: homeDirectoryPath,
            allowedApplicationRoots: verifiedRootPaths,
            bundlePath: attrs.candidatePath,
            resolvedPath: attrs.resolvedPath,
            bundleID: metadata.bundleID,
            hostBundleID: hostBundleID,
            hostBundlePath: hostBundlePath,
            isDirectory: attrs.isDirectory,
            isAppBundle: attrs.candidatePath.lowercased().hasSuffix(".app") && metadata.isValidAppBundle,
            isSymlink: attrs.isSymlink,
            hasSymlinkAncestor: attrs.hasSymlinkAncestor,
            isRestricted: attrs.isRestricted,
            isRunning: running.use(bundleID: metadata.bundleID, at: [attrs.resolvedPath, attrs.candidatePath]),
            isWritable: attrs.isWritable
        )
    }

    func matchingRoot(for bundlePath: String, in roots: [ApprovedApplicationRoot]) -> ApprovedApplicationRoot? {
        guard let targetParts = CarePathNormalizer.components(of: bundlePath) else {
            return nil
        }
        return roots.first { root in
            guard let rootParts = CarePathNormalizer.components(of: root.path) else {
                return false
            }
            return CarePathNormalizer.isExactStrictDescendant(targetParts, of: rootParts)
        }
    }
}
