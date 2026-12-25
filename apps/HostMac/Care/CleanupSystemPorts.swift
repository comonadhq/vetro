import AppKit
import CoreProtocol
import Darwin
import Foundation

enum CleanupAccess: Equatable, Sendable {
    case ownFolders
    case trashToo
    case allFolders

    func permits(_ kind: CleanupGroupKind) -> Bool {
        switch kind {
        case .cachesAndLogs, .buildData, .packageCaches, .deviceSupport, .simulators: true
        case .trash, .otherCaches: self != .ownFolders
        case .oldInstallers, .appLeftovers, .largeFiles: self == .allFolders
        }
    }
}

protocol CleanupSystemPort: Sendable {
    func access(homeDirectoryPath: String) -> CleanupAccess
    func isInCloud(_ path: String) -> Bool
    func isPackage(_ path: String) -> Bool
    func openApps() -> [CleanupOpenApp]
    func programPaths() -> [String]?
    func installedAppIdentifiers() -> Set<String>
    func hasApp(withIdentifier identifier: String) -> Bool
    func simulators() -> [CleanupSimulator]?
    func deleteSimulator(_ id: UUID, inStep: CareStepGate) -> SimulatorDeletion
    func diskSpace() -> CleanupDiskSpace?
}

enum SimulatorDeletion: Equatable, Sendable {
    case deleted
    case notAllowed
    case failed
}

struct CleanupSimulator: Equatable, Sendable {
    let id: UUID
    let name: String
    let isShutDown: Bool
    let lastUse: Date?
}

struct SystemCleanupPort: CleanupSystemPort {
    var simulatorControl = SimulatorControl()

    func access(homeDirectoryPath: String) -> CleanupAccess {
        guard Self.canList(CarePathNormalizer.join(homeDirectoryPath, ".Trash")) else {
            return .ownFolders
        }
        return Self.canList(CarePathNormalizer.join(homeDirectoryPath, "Library/Safari")) ? .allFolders : .trashToo
    }

    func isInCloud(_ path: String) -> Bool {
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey])
        return values?.isUbiquitousItem ?? false
    }

    func isPackage(_ path: String) -> Bool {
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isPackageKey])
        return values?.isPackage ?? false
    }

    func openApps() -> [CleanupOpenApp] {
        NSWorkspace.shared.runningApplications.map { app in
            CleanupOpenApp(
                identifier: app.bundleIdentifier,
                names: [app.localizedName, app.bundleURL?.lastPathComponent].compactMap(\.self)
            )
        }
    }

    func programPaths() -> [String]? {
        RunningProcesses.identifiers().map { ids in
            ids.compactMap(RunningProcesses.path(of:))
                + NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path }
        }
    }

    func installedAppIdentifiers() -> Set<String> {
        let folders = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
        return Set(folders.flatMap(Self.appIdentifiers))
    }

    func hasApp(withIdentifier identifier: String) -> Bool {
        !NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier).isEmpty
    }

    func simulators() -> [CleanupSimulator]? {
        simulatorControl.list()
    }

    func deleteSimulator(_ id: UUID, inStep: CareStepGate) -> SimulatorDeletion {
        simulatorControl.delete(id, inStep: inStep)
    }

    func diskSpace() -> CleanupDiskSpace? {
        HostDiskSpace.read()
    }

    private static func canList(_ path: String) -> Bool {
        let folderFD = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY)
        guard folderFD >= 0 else {
            return false
        }
        guard let folder = fdopendir(folderFD) else {
            close(folderFD)
            return false
        }
        defer { closedir(folder) }
        errno = 0
        return readdir(folder) != nil || errno == 0
    }

    private static func appIdentifiers(in folder: String) -> [String] {
        let keys: [URLResourceKey] = [.isApplicationKey]
        let entries = FileManager.default.enumerator(
            at: URL(fileURLWithPath: folder, isDirectory: true),
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )
        return (entries?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension.lowercased() == "app" }
            .compactMap { Bundle(url: $0)?.bundleIdentifier?.lowercased() }
    }
}

struct InertCleanupPort: CleanupSystemPort {
    func access(homeDirectoryPath _: String) -> CleanupAccess {
        .ownFolders
    }

    func isInCloud(_: String) -> Bool {
        false
    }

    func isPackage(_: String) -> Bool {
        false
    }

    func openApps() -> [CleanupOpenApp] {
        []
    }

    func programPaths() -> [String]? {
        []
    }

    func installedAppIdentifiers() -> Set<String> {
        []
    }

    func hasApp(withIdentifier _: String) -> Bool {
        false
    }

    func simulators() -> [CleanupSimulator]? {
        nil
    }

    func deleteSimulator(_: UUID, inStep _: CareStepGate) -> SimulatorDeletion {
        .failed
    }

    func diskSpace() -> CleanupDiskSpace? {
        nil
    }
}
