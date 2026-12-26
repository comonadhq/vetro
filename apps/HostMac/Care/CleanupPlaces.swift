import CoreProtocol
import Foundation

struct CleanupPlace: Equatable, Sendable {
    enum Reach: Equatable, Sendable {
        case eachEntry
        case folderItself
        case restOfARemoval
    }

    let folder: [String]
    let reach: Reach

    func covers(_ relativeParts: [String]) -> Bool {
        switch reach {
        case .folderItself: relativeParts == folder
        case .eachEntry: isEntry(relativeParts)
        case .restOfARemoval: isEntry(relativeParts) && CleanupPlaces.isRestOfARemoval(relativeParts)
        }
    }

    private func isEntry(_ relativeParts: [String]) -> Bool {
        relativeParts.count == folder.count + 1 && relativeParts.dropLast() == folder[...]
    }
}

enum CleanupPlaces {
    static let caches = ["Library", "Caches"]
    static let simulatorDevices = ["Library", "Developer", "CoreSimulator", "Devices"]
    static let downloads = ["Downloads"]
    static let trash = [".Trash"]

    static let derivedData = xcode + ["DerivedData"]

    private static let xcode = ["Library", "Developer", "Xcode"]
    private static let sharedCacheNames = ["Google"]
    private static let deviceSupportNames = [
        "iOS DeviceSupport",
        "watchOS DeviceSupport",
        "tvOS DeviceSupport",
        "visionOS DeviceSupport",
        "XROS DeviceSupport"
    ]
    private static let leftoverFolders = [
        ["Library", "Application Support"],
        ["Library", "Saved Application State"],
        ["Library", "HTTPStorages"],
        ["Library", "WebKit"],
        ["Library", "Preferences"]
    ]

    static func places(for kind: CleanupGroupKind) -> [CleanupPlace] {
        switch kind {
        case .cachesAndLogs:
            eachCache + each(["Library", "Logs"])
        case .otherCaches:
            eachCache
        case .buildData:
            each(derivedData) + CleanupTool.buildCaches.map { folder($0.folder) }
        case .packageCaches:
            CleanupTool.packageCaches.map { folder($0.folder) } + restsOfPackageFolders
        case .deviceSupport:
            deviceSupportNames.flatMap { each(xcode + [$0]) }
        case .simulators:
            each(simulatorDevices)
        case .trash:
            each(trash)
        case .oldInstallers:
            each(downloads)
        case .appLeftovers:
            leftoverFolders.flatMap(each)
        case .largeFiles:
            []
        }
    }

    private static let eachCache = each(caches) + sharedCacheNames.flatMap { each(caches + [$0]) }

    private static let restsOfPackageFolders = Set(
        CleanupTool.packageCaches.filter { !isInCaches($0.folder) }.map { Array($0.folder.dropLast()) }
    ).map {
        CleanupPlace(folder: $0, reach: .restOfARemoval)
    }

    static func scannedFolders(of kinds: [CleanupGroupKind]) -> [String] {
        kinds.flatMap { kind in
            kind == .largeFiles ? ["~"] : places(for: kind).map { "~/" + $0.folder.joined(separator: "/") }
        }
    }

    static func isRestOfARemoval(_ relativeParts: [String]) -> Bool {
        relativeParts.last?.hasPrefix(CareFiles.stageNamePrefix) == true
    }

    static func isListedAsAnotherItem(_ relativeParts: [String]) -> Bool {
        let listed = toolFolders.filter(isInCaches) + sharedCacheNames.map { caches + [$0] }
        return listed.contains(relativeParts)
    }

    static func isInToolFolder(_ relativeParts: ArraySlice<String>) -> Bool {
        toolFolders.contains { relativeParts.starts(with: $0) }
    }

    private static let toolFolders = (CleanupTool.packageCaches + CleanupTool.buildCaches).map(\.folder)

    static func isInCaches(_ relativeParts: [String]) -> Bool {
        relativeParts.starts(with: caches)
    }

    private static func each(_ parts: [String]) -> [CleanupPlace] {
        [CleanupPlace(folder: parts, reach: .eachEntry)]
    }

    private static func folder(_ parts: [String]) -> CleanupPlace {
        CleanupPlace(folder: parts, reach: .folderItself)
    }
}
