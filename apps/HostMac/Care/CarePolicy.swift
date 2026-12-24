import CoreProtocol
import Foundation

struct CleanupCandidate: Equatable, Sendable {
    let homeDirectoryPath: String
    let candidatePath: String
    let resolvedPath: String
    let auditLogDirectoryPath: String
    let isRegularFile: Bool
    let isSymlink: Bool
    let hasSymlinkAncestor: Bool
    let isRestricted: Bool
    let isReadableAndWritable: Bool
}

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

enum CareCandidate: Equatable, Sendable {
    case cleanup(CleanupCandidate)
    case uninstall(UninstallCandidate)
}

enum CareAllowedAction: Equatable, Sendable {
    case removeCleanupFile(category: CareCleanupCategory)
    case trashAppBundle
}

enum CareVerdict: Equatable, Sendable {
    case allow(CareAllowedAction)
    case deny(CareDenialReason)
}

struct CareCleanupTargetItem: Equatable, Sendable {
    let displayPath: String
    let canonicalPath: String
    let identity: CareFileIdentity
    let sizeBytes: UInt64
    let category: CareCleanupCategory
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

enum CarePreviewKind: Equatable, Sendable {
    case cleanup([CareCleanupTargetItem])
    case uninstall(CareUninstallTargetItem)
}

struct CarePreview: Equatable, Sendable {
    let previewID: UUID
    let sessionID: UUID
    let kind: CarePreviewKind

    var operationKind: CareOperationKind {
        switch kind {
        case .cleanup: .cleanup
        case .uninstall: .uninstall
        }
    }

    var actionForConfirm: CareActionKind {
        operationKind.confirmAction
    }

    var actionForCancel: CareActionKind {
        operationKind.cancelAction
    }
}

struct CarePreviewLedger: Equatable, Sendable {
    static let previewLifetime: Duration = .seconds(10 * 60)

    private(set) var latestPreview: CarePreview?
    private var recordedAt: ContinuousClock.Instant?

    mutating func record(_ preview: CarePreview, at now: ContinuousClock.Instant) {
        latestPreview = preview
        recordedAt = now
    }

    mutating func clear(forSession sessionID: UUID? = nil) {
        guard let current = latestPreview else {
            return
        }
        if sessionID == nil || current.sessionID == sessionID {
            latestPreview = nil
        }
    }

    mutating func confirmIfNewest(
        previewID: UUID,
        sessionID: UUID,
        expectedKind: CareOperationKind? = nil,
        at now: ContinuousClock.Instant
    ) -> CarePreview? {
        guard let preview = cancelIfNewest(previewID: previewID, sessionID: sessionID, expectedKind: expectedKind),
              let recordedAt, now - recordedAt < Self.previewLifetime
        else {
            return nil
        }
        return preview
    }

    mutating func cancelIfNewest(
        previewID: UUID,
        sessionID: UUID,
        expectedKind: CareOperationKind? = nil
    ) -> CarePreview? {
        guard let current = latestPreview,
              current.previewID == previewID,
              current.sessionID == sessionID,
              expectedKind == nil || current.operationKind == expectedKind
        else {
            return nil
        }
        latestPreview = nil
        return current
    }
}

enum CarePathNormalizer {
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
    private static let containerDirectoryNames: Set<String> = [
        "containers",
        "group containers",
        "daemon containers"
    ]

    static func careVerdict(_ candidate: CareCandidate) -> CareVerdict {
        switch candidate {
        case let .cleanup(cleanup):
            evaluateCleanup(cleanup)
        case let .uninstall(uninstall):
            evaluateUninstall(uninstall)
        }
    }

    static func isAppleOwnedRelativeComponent(_ component: String) -> Bool {
        let lower = component.lowercased()
        return lower == "com.apple"
            || lower.hasPrefix("com.apple.")
            || lower.hasPrefix("com.apple-")
    }

    private static func evaluateCleanup(_ candidate: CleanupCandidate) -> CareVerdict {
        guard !candidate.isSymlink, !candidate.hasSymlinkAncestor else {
            return .deny(.symlink)
        }
        guard let homeParts = CarePathNormalizer.components(of: candidate.homeDirectoryPath),
              let candidateParts = CarePathNormalizer.components(of: candidate.candidatePath),
              let resolvedParts = CarePathNormalizer.components(of: candidate.resolvedPath)
        else {
            return .deny(.outsideAllowlist)
        }
        if let auditParts = CarePathNormalizer.components(of: candidate.auditLogDirectoryPath),
           CarePathNormalizer.isEqualOrDescendant(candidateParts, of: auditParts)
           || CarePathNormalizer.isEqualOrDescendant(resolvedParts, of: auditParts) {
            return .deny(.auditLogProtected)
        }
        if isContainerPath(candidateParts, homeParts: homeParts)
            || isContainerPath(resolvedParts, homeParts: homeParts) {
            return .deny(.appContainer)
        }
        guard let candidateCategory = cleanupCategory(for: candidateParts, homeParts: homeParts) else {
            return .deny(.outsideAllowlist)
        }
        guard let resolvedCategory = cleanupCategory(for: resolvedParts, homeParts: homeParts),
              resolvedCategory == candidateCategory
        else {
            return .deny(.symlink)
        }
        let relativeParts = Array(resolvedParts.dropFirst(homeParts.count + 2))
        if relativeParts.contains(where: isAppleOwnedRelativeComponent) {
            return .deny(.appleOwnedPath)
        }
        guard !candidate.isRestricted else {
            return .deny(.systemProtected)
        }
        guard candidate.isRegularFile else {
            return .deny(.notRegularFile)
        }
        guard candidate.isReadableAndWritable else {
            return .deny(.permissionDenied)
        }
        return .allow(.removeCleanupFile(category: resolvedCategory))
    }

    private static func evaluateUninstall(_ candidate: UninstallCandidate) -> CareVerdict {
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

    private static func cleanupCategory(for parts: [String], homeParts: [String]) -> CareCleanupCategory? {
        let cachesRoot = homeParts + ["Library", "Caches"]
        if CarePathNormalizer.isExactStrictDescendant(parts, of: cachesRoot) {
            return .userCaches
        }
        let logsRoot = homeParts + ["Library", "Logs"]
        if CarePathNormalizer.isExactStrictDescendant(parts, of: logsRoot) {
            return .userLogs
        }
        return nil
    }

    private static func isContainerPath(_ parts: [String], homeParts: [String]) -> Bool {
        let libraryRoot = homeParts + ["Library"]
        guard CarePathNormalizer.isStrictDescendant(parts, of: libraryRoot) else {
            return false
        }
        let child = parts[libraryRoot.count].lowercased()
        return containerDirectoryNames.contains(child)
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

func careVerdict(_ candidate: CareCandidate) -> CareVerdict {
    CarePolicy.careVerdict(candidate)
}
