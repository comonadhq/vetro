import Foundation

enum HostAppMove: Hashable, Sendable {
    case copy(to: URL)
    case openInstalled(URL)
}

enum HostAppPlace: Equatable, Sendable {
    case applications
    case elsewhere(HostAppMove)
}

struct HostAppFolders: Equatable, Sendable {
    static let appNames = ["Vetro for Mac.app", "VetroHost.app"]

    var shared = URL(filePath: "/Applications", directoryHint: .isDirectory)
    var own = URL.homeDirectory.appending(path: "Applications", directoryHint: .isDirectory)

    var all: [URL] {
        [shared, own]
    }
}

func hostAppPlace(
    of bundle: URL,
    folders: HostAppFolders,
    canWriteShared: Bool,
    isInstalled: (URL) -> Bool
) -> HostAppPlace {
    let path = bundle.standardizedFileURL.path(percentEncoded: false)
    let isAtHome = folders.all.contains { path.hasPrefix($0.standardizedFileURL.path(percentEncoded: false)) }
    guard !isAtHome else {
        return .applications
    }
    let copies = folders.all.flatMap { folder in
        HostAppFolders.appNames.map { folder.appending(path: $0, directoryHint: .isDirectory) }
    }
    if let installed = copies.first(where: isInstalled) {
        return .elsewhere(.openInstalled(installed))
    }
    let folder = canWriteShared ? folders.shared : folders.own
    return .elsewhere(.copy(to: folder.appending(path: bundle.lastPathComponent, directoryHint: .isDirectory)))
}
