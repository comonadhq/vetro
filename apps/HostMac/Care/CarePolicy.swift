import CoreProtocol
import Foundation

struct UninstallCandidate: Equatable, Sendable {
    let homeDirectoryPath: String
    let allowedApplicationRoots: [String]
    let bundlePath: String
    let resolvedPath: String
    let bundleID: String?
    let hostBundleID: String
    let hostBundlePath: String
    let isDirectory: Bool
    let isAppBundle: Bool
    let isSymlink: Bool
    let hasSymlinkAncestor: Bool
    let isRestricted: Bool
    let isRunning: Bool
    let isWritable: Bool

    init(
        homeDirectoryPath: String,
        allowedApplicationRoots: [String]? = nil,
        bundlePath: String,
        resolvedPath: String,
        bundleID: String?,
        hostBundleID: String,
        hostBundlePath: String,
        isDirectory: Bool,
        isAppBundle: Bool,
        isSymlink: Bool,
        hasSymlinkAncestor: Bool,
        isRestricted: Bool,
        isRunning: Bool,
        isWritable: Bool
    ) {
        self.homeDirectoryPath = homeDirectoryPath
        self.allowedApplicationRoots = allowedApplicationRoots ?? [
            "/Applications",
            CarePathNormalizer.join(homeDirectoryPath, "Applications")
        ]
        self.bundlePath = bundlePath
        self.resolvedPath = resolvedPath
        self.bundleID = bundleID
        self.hostBundleID = hostBundleID
        self.hostBundlePath = hostBundlePath
        self.isDirectory = isDirectory
        self.isAppBundle = isAppBundle
        self.isSymlink = isSymlink
        self.hasSymlinkAncestor = hasSymlinkAncestor
        self.isRestricted = isRestricted
        self.isRunning = isRunning
        self.isWritable = isWritable
    }
}

enum CareAllowedAction: Equatable, Sendable {
    case deleteCleanupItem
    case trashCleanupItem
    case trashAppBundle
}

enum CareVerdict: Equatable, Sendable {
    case allow(CareAllowedAction)
    case deny(CareDenialReason)
}

struct CareUninstallTargetItem: Equatable, Sendable {
    let appName: String
    let bundleID: String?
    let bundlePath: String
    let bundleIdentity: CareFileIdentity
    let rootPath: String
    let rootIdentity: CareFileIdentity
    let bundleSizeBytes: UInt64
}

enum CarePage: CaseIterable, Sendable {
    case freeUpSpace
    case removeApp
}

enum CarePreviewKind: Equatable, Sendable {
    case cleanup(scanID: UUID, [CleanupGroupKind: [CleanupTarget]])
    case uninstall(CareUninstallTargetItem)

    var page: CarePage {
        switch self {
        case .cleanup: .freeUpSpace
        case .uninstall: .removeApp
        }
    }
}

struct CarePreview: Equatable, Sendable {
    let previewID: UUID
    let sessionID: UUID
    let kind: CarePreviewKind
}

struct CarePreviewLedger: Equatable, Sendable {
    static let previewLifetime: Duration = .seconds(10 * 60)

    private struct Entry: Equatable {
        let preview: CarePreview
        let recordedAt: ContinuousClock.Instant
    }

    private var newest: [CarePage: Entry] = [:]

    func latestPreview(of page: CarePage) -> CarePreview? {
        newest[page]?.preview
    }

    mutating func record(_ preview: CarePreview, at now: ContinuousClock.Instant) {
        newest[preview.kind.page] = Entry(preview: preview, recordedAt: now)
    }

    mutating func clear(forSession sessionID: UUID? = nil) {
        newest = newest.filter { sessionID != nil && $0.value.preview.sessionID != sessionID }
    }

    mutating func remove(_ preview: CarePreview) {
        newest = newest.filter { $0.value.preview.previewID != preview.previewID }
    }

    mutating func confirmUninstall(
        previewID: UUID,
        sessionID: UUID,
        at now: ContinuousClock.Instant
    ) -> CareUninstallTargetItem? {
        let isFresh = isFresh(.removeApp, at: now)
        guard let target = cancelUninstall(previewID: previewID, sessionID: sessionID), isFresh else {
            return nil
        }
        return target
    }

    mutating func cancelUninstall(previewID: UUID, sessionID: UUID) -> CareUninstallTargetItem? {
        guard let preview = latestPreview(of: .removeApp), preview.previewID == previewID,
              preview.sessionID == sessionID, case let .uninstall(target) = preview.kind
        else {
            return nil
        }
        remove(preview)
        return target
    }

    mutating func confirmCleanup(
        previewID: UUID,
        sessionID: UUID,
        at now: ContinuousClock.Instant
    ) -> [CleanupGroupKind: [CleanupTarget]]? {
        guard let preview = latestPreview(of: .freeUpSpace), preview.previewID == previewID,
              preview.sessionID == sessionID, case let .cleanup(_, targets) = preview.kind
        else {
            return nil
        }
        defer { remove(preview) }
        return isFresh(.freeUpSpace, at: now) ? targets : nil
    }

    mutating func cancelCleanup(scanID: UUID, sessionID: UUID) -> CarePreview? {
        guard let preview = latestPreview(of: .freeUpSpace), preview.sessionID == sessionID,
              case .cleanup(scanID, _) = preview.kind
        else {
            return nil
        }
        remove(preview)
        return preview
    }

    private func isFresh(_ page: CarePage, at now: ContinuousClock.Instant) -> Bool {
        newest[page].map { now - $0.recordedAt < Self.previewLifetime } ?? false
    }
}

enum CarePathNormalizer {
    private static let dataVolume = "/System/Volumes/Data"
    private static let linksToPrivate = ["/var/", "/tmp/", "/etc/"]

    static func withoutSystemLinks(_ path: String) -> String {
        let local = path.hasPrefix(dataVolume + "/") ? String(path.dropFirst(dataVolume.count)) : path
        return linksToPrivate.contains(where: local.hasPrefix) ? "/private" + local : local
    }

    static func join(_ base: String, _ component: String) -> String {
        let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
        return "\(trimmed)/\(component)"
    }

    static func components(of path: String) -> [String]? {
        let utf8 = path.utf8
        guard utf8.first == UInt8(ascii: "/"), !utf8.contains(0) else {
            return nil
        }
        var parts: [String] = []
        for rawSlice in utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: true) {
            guard let component = String(bytes: rawSlice, encoding: .utf8),
                  !component.utf8.contains(UInt8(ascii: "/"))
            else {
                return nil
            }
            if component == "." {
                continue
            }
            if component == ".." {
                return nil
            }
            parts.append(component)
        }
        return parts
    }

    static func normalizeAbsolutePath(_ path: String) -> String {
        guard let parts = components(of: path) else {
            return path
        }
        return "/" + parts.joined(separator: "/")
    }

    static func isExactStrictDescendant(_ child: [String], of ancestor: [String]) -> Bool {
        child.count > ancestor.count && zip(ancestor, child).allSatisfy { $0 == $1 }
    }

    static func isEqualOrExactDescendant(_ child: [String], of ancestor: [String]) -> Bool {
        child.count >= ancestor.count && zip(ancestor, child).allSatisfy { $0 == $1 }
    }

    static func isStrictDescendant(_ child: [String], of ancestor: [String]) -> Bool {
        child.count > ancestor.count && zip(ancestor, child).allSatisfy { $0.lowercased() == $1.lowercased() }
    }

    static func isEqualOrDescendant(_ child: [String], of ancestor: [String]) -> Bool {
        child.count >= ancestor.count && zip(ancestor, child).allSatisfy { $0.lowercased() == $1.lowercased() }
    }

    static func pathsEqual(_ lhs: [String], _ rhs: [String]) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { $0.lowercased() == $1.lowercased() }
    }

    static func displayPath(for absolutePath: String, homeDirectoryPath: String) -> String {
        guard let homeParts = components(of: homeDirectoryPath),
              let pathParts = components(of: absolutePath),
              isStrictDescendant(pathParts, of: homeParts)
        else {
            return absolutePath
        }
        let relative = pathParts.dropFirst(homeParts.count).joined(separator: "/")
        return "~/\(relative)"
    }
}

enum CarePolicy {
    static func isAppleOwnedRelativeComponent(_ component: String) -> Bool {
        let lower = component.lowercased()
        return lower == "com.apple"
            || lower.hasPrefix("com.apple.")
            || lower.hasPrefix("com.apple-")
    }

    static func uninstallVerdict(_ candidate: UninstallCandidate) -> CareVerdict {
        guard !candidate.isSymlink, !candidate.hasSymlinkAncestor else {
            return .deny(.symlink)
        }
        guard let candidateParts = CarePathNormalizer.components(of: candidate.bundlePath),
              let resolvedParts = CarePathNormalizer.components(of: candidate.resolvedPath)
        else {
            return .deny(.outsideAllowlist)
        }
        if isSystemPath(candidateParts) || isSystemPath(resolvedParts) {
            return .deny(.systemProtected)
        }
        guard !candidate.isRestricted else {
            return .deny(.restrictedBundle)
        }
        if let bundleID = candidate.bundleID, isAppleOwnedRelativeComponent(bundleID) {
            return .deny(.restrictedBundle)
        }
        if isVetroHost(candidate: candidate, candidateParts: candidateParts, resolvedParts: resolvedParts) {
            return .deny(.vetroHostProtected)
        }
        guard candidate.isDirectory,
              candidate.isAppBundle,
              let bundleID = candidate.bundleID,
              !bundleID.isEmpty,
              let lastName = resolvedParts.last,
              lastName.lowercased().hasSuffix(".app"),
              lastName.count > 4
        else {
            return .deny(.notAppBundle)
        }
        guard isUnderAllowedApplications(candidateParts, roots: candidate.allowedApplicationRoots),
              isUnderAllowedApplications(resolvedParts, roots: candidate.allowedApplicationRoots),
              !isNestedInsideAnotherAppBundle(resolvedParts)
        else {
            return .deny(.outsideAllowlist)
        }
        guard !candidate.isRunning else {
            return .deny(.runningApp)
        }
        guard candidate.isWritable else {
            return .deny(.permissionDenied)
        }
        return .allow(.trashAppBundle)
    }

    private static func isSystemPath(_ parts: [String]) -> Bool {
        guard let first = parts.first?.lowercased() else {
            return false
        }
        return first == "system"
    }

    private static func isVetroHost(
        candidate: UninstallCandidate,
        candidateParts: [String],
        resolvedParts: [String]
    ) -> Bool {
        if let bundleID = candidate.bundleID,
           !candidate.hostBundleID.isEmpty,
           bundleID.lowercased() == candidate.hostBundleID.lowercased() {
            return true
        }
        if let hostParts = CarePathNormalizer.components(of: candidate.hostBundlePath),
           CarePathNormalizer.pathsEqual(candidateParts, hostParts)
           || CarePathNormalizer.pathsEqual(resolvedParts, hostParts) {
            return true
        }
        return false
    }

    private static func isUnderAllowedApplications(_ parts: [String], roots: [String]) -> Bool {
        roots.contains { root in
            guard let rootParts = CarePathNormalizer.components(of: root) else {
                return false
            }
            return CarePathNormalizer.isExactStrictDescendant(parts, of: rootParts)
        }
    }

    private static func isNestedInsideAnotherAppBundle(_ parts: [String]) -> Bool {
        parts.dropLast().contains { $0.lowercased().hasSuffix(".app") }
    }
}
