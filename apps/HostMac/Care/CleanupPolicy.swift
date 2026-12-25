import CoreProtocol
import Foundation

struct CleanupCandidate: Equatable, Sendable {
    let kind: CleanupGroupKind
    let homeDirectoryPath: String
    let candidatePath: String
    let resolvedPath: String
    let auditLogDirectoryPath: String
    let isRegularFile: Bool
    let isDirectory: Bool
    let isSymlink: Bool
    let hasSymlinkAncestor: Bool
    let isOnHomeDisk: Bool
    let isRestricted: Bool
    let isParentWritable: Bool
}

enum CleanupPolicy {
    static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "xip"]
    private static let ownIdentifier = "uk.co.comonad.vetro"
    private static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "fcpbundle", "imovielibrary", "logicx", "musiclibrary",
        "photoslibrary", "photolibrary", "aplibrary", "sparsebundle", "tvlibrary", "utm", "vmwarevm", "pvm",
        "band", "dsym", "lrdata", "lrlibrary", "screenflow", "trace", "xcarchive", "xcresult"
    ]
    private static let virtualDiskExtensions: Set<String> = [
        "hdd", "qcow", "qcow2", "sparseimage", "vdi", "vhd", "vhdx", "vmdk"
    ]
    private static let cachesWithWorkOrPrograms: Set<String> = ["cypress", "jetbrains", "ms-playwright", "pypoetry"]
    private static let appleFolders: Set<String> = [
        "animoji", "cloudkit", "crashreporter", "diagnosticreports", "familycircle", "gamekit", "geoservices",
        "homekit", "knowledge-agent", "metadata", "passkit", "siritts", "voicetrigger"
    ]

    static func verdict(_ candidate: CleanupCandidate) -> CareVerdict {
        guard !candidate.isSymlink, !candidate.hasSymlinkAncestor else {
            return .deny(.symlink)
        }
        guard let homeParts = CarePathNormalizer.components(of: candidate.homeDirectoryPath),
              let parts = CarePathNormalizer.components(of: candidate.candidatePath),
              let resolvedParts = CarePathNormalizer.components(of: candidate.resolvedPath),
              CarePathNormalizer.isExactStrictDescendant(parts, of: homeParts),
              candidate.isOnHomeDisk
        else {
            return .deny(.outsideAllowlist)
        }
        guard parts == resolvedParts else {
            return .deny(.symlink)
        }
        if let auditParts = CarePathNormalizer.components(of: candidate.auditLogDirectoryPath),
           CarePathNormalizer.isEqualOrDescendant(auditParts, of: parts)
           || CarePathNormalizer.isEqualOrDescendant(parts, of: auditParts) {
            return .deny(.auditLogProtected)
        }
        if let refusal = placeRefusal(for: Array(parts.dropFirst(homeParts.count)), kind: candidate.kind) {
            return .deny(refusal)
        }
        return stateVerdict(candidate)
    }

    static func placeRefusal(for relativeParts: [String], kind: CleanupGroupKind) -> CareDenialReason? {
        guard let name = relativeParts.last else {
            return .outsideAllowlist
        }
        if kind == .largeFiles {
            let isOrdinaryFile = !name.hasPrefix(".") && !virtualDiskExtensions.contains(fileExtension(of: name))
            return isOrdinaryFile && isOrdinaryFolderPath(relativeParts.dropLast()) ? nil : .outsideAllowlist
        }
        guard CleanupPlaces.places(for: kind).contains(where: { $0.covers(relativeParts) }) else {
            return .outsideAllowlist
        }
        return switch kind {
        case .cachesAndLogs: cacheNameRefusal(name, relativeParts: relativeParts)
        case .oldInstallers: installerExtensions.contains(fileExtension(of: name)) ? nil : .outsideAllowlist
        case .appLeftovers: leftoverIdentifier(from: name) == nil ? .outsideAllowlist : ownNameRefusal(name)
        case .simulators: UUID(uuidString: name) == nil ? .outsideAllowlist : nil
        case .buildData, .packageCaches, .deviceSupport, .trash, .largeFiles: nil
        }
    }

    static func isAppOpen(path: String, kind: CleanupGroupKind, openApps: [CleanupOpenApp]) -> Bool {
        guard kind == .cachesAndLogs || kind == .appLeftovers,
              let name = path.split(separator: "/").last?.lowercased()
        else {
            return false
        }
        return openApps.contains { app in
            app.names.contains(name) || app.identifier.map { isFolder(name, ofAppWithIdentifier: $0) } ?? false
        }
    }

    private static func isFolder(_ name: String, ofAppWithIdentifier identifier: String) -> Bool {
        let makerAndProduct = identifier.split(separator: ".").map(String.init).dropFirst()
        return name == identifier
            || name.hasPrefix(identifier + ".")
            || makerAndProduct.contains { $0.count >= 4 && name.hasPrefix($0) }
    }

    static func programRefusal(for path: String, kind: CleanupGroupKind, holdsProgram: Bool) -> CareDenialReason? {
        let isRest = CarePathNormalizer.components(of: path).map(CleanupPlaces.isRestOfARemoval) ?? false
        return kind == .cachesAndLogs && holdsProgram && !isRest ? .holdsPrograms : nil
    }

    static func isOrdinaryFolderPath(_ relativeParts: ArraySlice<String>) -> Bool {
        relativeParts.first.map { !["library", "applications"].contains($0.lowercased()) } ?? true
            && relativeParts.allSatisfy(isOrdinaryFolderName)
            && !CleanupPlaces.isInToolFolder(relativeParts)
    }

    static func isOrdinaryFolderName(_ name: String) -> Bool {
        !name.hasPrefix(".") && !packageExtensions.contains(fileExtension(of: name))
    }

    static func leftoverIdentifier(from name: String) -> String? {
        let lower = name.lowercased()
        let suffix = [".savedstate", ".plist"].first(where: lower.hasSuffix) ?? ""
        let identifier = String(lower.dropLast(suffix.count))
        let parts = identifier.split(separator: ".", omittingEmptySubsequences: false)
        let isWellFormed = parts.count >= 3 && parts.allSatisfy { part in
            !part.isEmpty && part.utf8.allSatisfy { byte in
                (0x30 ... 0x39).contains(byte) || (0x61 ... 0x7A).contains(byte) || byte == 0x2D || byte == 0x5F
            }
        }
        guard isWellFormed, !CarePolicy.isAppleOwnedRelativeComponent(identifier) else {
            return nil
        }
        return identifier
    }

    private static func cacheNameRefusal(_ name: String, relativeParts: [String]) -> CareDenialReason? {
        let lower = name.lowercased()
        let holdsWork = cachesWithWorkOrPrograms.contains(lower) || lower.hasPrefix("androidstudio")
        if holdsWork || CleanupPlaces.isListedAsAnotherItem(relativeParts) {
            return .outsideAllowlist
        }
        let isAppleFolder = appleFolders.contains(lower) || CarePolicy.isAppleOwnedRelativeComponent(name)
        return isAppleFolder ? .appleOwnedPath : ownNameRefusal(name)
    }

    private static func ownNameRefusal(_ name: String) -> CareDenialReason? {
        name.lowercased().hasPrefix(ownIdentifier) ? .vetroHostProtected : nil
    }

    private static func fileExtension(of name: String) -> String {
        (name as NSString).pathExtension.lowercased()
    }

    private static func stateVerdict(_ candidate: CleanupCandidate) -> CareVerdict {
        guard !candidate.isRestricted else {
            return .deny(.systemProtected)
        }
        let canBeFolder = ![.oldInstallers, .largeFiles].contains(candidate.kind)
        guard candidate.isRegularFile || (candidate.isDirectory && canBeFolder) else {
            return .deny(.notRegularFile)
        }
        guard candidate.isParentWritable else {
            return .deny(.permissionDenied)
        }
        return switch candidate.kind.ending {
        case .deleted: .allow(.deleteCleanupItem)
        case .movedToTrash: .allow(.trashCleanupItem)
        }
    }
}
