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
        case .restOfARemoval: isEntry(relativeParts) && relativeParts.last?.hasPrefix(CareFiles.stageNamePrefix) == true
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

    private static let xcode = ["Library", "Developer", "Xcode"]
    private static let packageCacheNames = ["org.swift.swiftpm", "Homebrew", "Yarn", "pnpm", "pip", "CocoaPods"]
    private static let buildCacheNames = ["go-build"]
    private static let sharedCacheNames = ["Google"]
    private static let packageFolders = [
        [".npm", "_cacache"],
        [".bun", "install", "cache"],
        [".gradle", "caches"],
        [".gradle", "wrapper", "dists"],
        [".cargo", "registry", "cache"],
        [".cargo", "registry", "src"],
        [".cargo", "registry", "index"],
        [".cargo", "git", "db"],
        [".cargo", "git", "checkouts"],
        ["go", "pkg", "mod"]
    ]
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
            each(caches) + sharedCacheNames.flatMap { each(caches + [$0]) } + each(["Library", "Logs"])
        case .buildData:
            each(xcode + ["DerivedData"]) + buildCacheNames.map(cacheFolder)
        case .packageCaches:
            packageCacheNames.map(cacheFolder) + packageFolders.map(folder) + restsOfPackageFolders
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

    private static let restsOfPackageFolders = Set(packageFolders.map { Array($0.dropLast()) }).map {
        CleanupPlace(folder: $0, reach: .restOfARemoval)
    }

    static func scannedFolders(of kinds: [CleanupGroupKind]) -> [String] {
        kinds.flatMap { kind in
            kind == .largeFiles ? ["~"] : places(for: kind).map { "~/" + $0.folder.joined(separator: "/") }
        }
    }

    static func isListedAsAnotherItem(_ relativeParts: [String]) -> Bool {
        (packageCacheNames + buildCacheNames + sharedCacheNames).contains { relativeParts == caches + [$0] }
    }

    private static func each(_ parts: [String]) -> [CleanupPlace] {
        [CleanupPlace(folder: parts, reach: .eachEntry)]
    }

    private static func folder(_ parts: [String]) -> CleanupPlace {
        CleanupPlace(folder: parts, reach: .folderItself)
    }

    private static func cacheFolder(_ name: String) -> CleanupPlace {
        folder(caches + [name])
    }
}
