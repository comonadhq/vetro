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
    isOwnCopy: (URL) -> Bool,
    isTaken: (URL) -> Bool
) -> HostAppPlace {
    let path = bundle.standardizedFileURL.path(percentEncoded: false)
    let isAtHome = folders.all.contains { path.hasPrefix($0.standardizedFileURL.path(percentEncoded: false)) }
    guard !isAtHome else {
        return .applications
    }
    let copies = folders.all.flatMap { folder in
        HostAppFolders.appNames.map { folder.appending(path: $0, directoryHint: .isDirectory) }
    }
    if let installed = copies.first(where: isOwnCopy) {
        return .elsewhere(.openInstalled(installed))
    }
    let preferred = canWriteShared ? folders.shared : folders.own
    let targets = [preferred, folders.own].map {
        $0.appending(path: bundle.lastPathComponent, directoryHint: .isDirectory)
    }
    return .elsewhere(.copy(to: targets.first { !isTaken($0) } ?? targets[0]))
}
