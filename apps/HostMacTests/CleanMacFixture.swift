import CoreProtocol
import CryptoNoise
import Darwin
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

final class FakeCleanupSystem: CleanupSystemPort {
    struct State {
        var access = CleanupAccess.allFolders
        var cloudPaths: Set<String> = []
        var packages: Set<String> = []
        var openApps = [CleanupOpenApp(identifier: "org.sample.open")]
        var programs: [String]? = []
        var installedApps: Set<String> = ["com.example.tool", "org.sample.open"]
        var simulators: [CleanupSimulator] = []
        var deletedSimulators: [UUID] = []
        var disk = (available: UInt64(100_000_000), total: UInt64(500_000_000))
        var beforeSimulators: @Sendable () -> Void = {}
        var beforeDelete: @Sendable () -> Void = {}
        var keepsSimulators = false
    }

    private let homeDirectoryPath: String
    private let state = Mutex(State())

    init(homeDirectoryPath: String) {
        self.homeDirectoryPath = homeDirectoryPath
    }

    func change(_ body: (inout State) -> Void) {
        state.withLock { body(&$0) }
    }

    var deletedSimulators: [UUID] {
        state.withLock { $0.deletedSimulators }
    }

    func access(homeDirectoryPath _: String) -> CleanupAccess {
        state.withLock { $0.access }
    }

    func isInCloud(_ path: String) -> Bool {
        state.withLock { state in state.cloudPaths.contains { path == $0 || path.hasPrefix($0 + "/") } }
    }

    func isPackage(_ path: String) -> Bool {
        state.withLock { $0.packages.contains(path) }
    }

    func openApps() -> [CleanupOpenApp] {
        state.withLock { $0.openApps }
    }

    func programPaths() -> [String]? {
        state.withLock { $0.programs }
    }

    func installedAppIdentifiers() -> Set<String> {
        state.withLock { $0.installedApps }
    }

    func hasApp(withIdentifier identifier: String) -> Bool {
        state.withLock { $0.installedApps.contains(identifier) }
    }

    func simulators() -> [CleanupSimulator]? {
        state.withLock { $0.beforeSimulators }()
        return state.withLock { $0.simulators }
    }

    func deleteSimulator(_ id: UUID, inStep: CareStepGate) -> SimulatorDeletion {
        state.withLock { $0.beforeDelete }()
        guard inStep({
            state.withLock { state in
                state.deletedSimulators.append(id)
                state.simulators.removeAll { $0.id == id }
            }
        }) else {
            return .notAllowed
        }
        guard !state.withLock({ $0.keepsSimulators }) else {
            return .failed
        }
        let folder = homeDirectoryPath + "/Library/Developer/CoreSimulator/Devices/" + id.uuidString
        return (try? FileManager.default.removeItem(atPath: folder)) == nil ? .failed : .deleted
    }

    func diskSpace() -> CleanupDiskSpace? {
        let disk = state.withLock { $0.disk }
        return try? CleanupDiskSpace(availableBytes: disk.available, totalBytes: disk.total)
    }
}

final class SampleTrash: Sendable {
    private let folder: URL
    private let oldPathsByName = Mutex<[String: String]>([:])

    init(folder: URL) {
        self.folder = folder
    }

    var oldPaths: [String: String] {
        oldPathsByName.withLock { $0 }
    }

    func move(_ item: URL) throws -> URL {
        let old = item.lastPathComponent
        let isTaken = FileManager.default.fileExists(atPath: folder.appendingPathComponent(old).path)
        let name = isTaken ? "\(UUID().uuidString.prefix(8)) \(old)" : old
        let place = folder.appendingPathComponent(name)
        try FileManager.default.moveItem(at: item, to: place)
        oldPathsByName.withLock { $0[name] = item.path }
        return place
    }
}

final class CleanMacFixture: Sendable {
    static let shutDownSimulator = UUID(uuid: (1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1))
    static let openSimulator = UUID(uuid: (2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2))
    static let unknownSimulator = UUID(uuid: (3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3))
    static let project = "Library/Developer/Xcode/DerivedData/My-App-abcdefghijklmnopqrstuvwxyzab"
    static let devices = "Library/Developer/CoreSimulator/Devices/"
    static let deviceSupport = "Library/Developer/Xcode/iOS DeviceSupport/iPhone17,1 26.1 (23B85)"
    static let secret = "DO-NOT-LOG-THIS"

    static let offered: [CleanupGroupKind: Set<String>] = [
        .cachesAndLogs: ["Library/Caches/com.example.tool", "Library/Logs/ExampleApp"],
        .buildData: [project, "Library/Caches/go-build"],
        .packageCaches: ["Library/Caches/Homebrew", ".npm/_cacache"],
        .deviceSupport: [deviceSupport],
        .simulators: [devices + shutDownSimulator.uuidString],
        .trash: [".Trash/Old Report"],
        .oldInstallers: ["Downloads/Old Tool.dmg"],
        .appLeftovers: ["Library/Application Support/org.gone.app", "Library/Preferences/org.gone.app.plist"],
        .otherCaches: ["Library/Caches/Google/Chrome", "Library/Caches/cloud-drive"],
        .largeFiles: ["Documents/holiday.mov"]
    ]

    static let neverOffered = [
        "Library/Caches/org.sample.open/open.cache",
        "Library/Caches/JetBrains/Editor27/LocalHistory/changes",
        "Library/Caches/Google/AndroidStudio27/LocalHistory/changes",
        "Library/Caches/pypoetry/virtualenvs/tool/bin/python",
        "Library/Caches/rclone/vfs/drive/film.mov",
        "Library/Caches/deno/location_data/kv.sqlite3",
        "Library/Caches/antidote/plugin/plugin.zsh",
        "Library/Caches/antibody/plugin/plugin.zsh",
        "Library/Caches/GeoServices/map.tile",
        "Library/Logs/DiagnosticReports/App.ips",
        ".yarn/berry/cache/tool.zip",
        "Documents/Builds/App.xcarchive/dSYMs/large.dwarf",
        "Machines/system/large.vdi",
        "Library/Caches/com.apple.Safari/safari.db",
        "Library/Caches/uk.co.comonad.vetro.host/own.cache",
        "Library/Developer/Xcode/Archives/1.0/App.dSYM",
        "Library/Developer/Xcode/UserData/keys",
        "Library/Application Support/Notes/notes.db",
        "Library/Application Support/com.example.helper/data",
        "Library/Application Support/uk.co.comonad.vetro.host/care-audit/care-audit.jsonl",
        "Library/Containers/org.gone.app/Data/file",
        "Library/Mail/large.mbox",
        "Library/Mobile Documents/com~apple~CloudDocs/large.mov",
        "Pictures/Photos Library.photoslibrary/large.heic",
        "Documents/Synced/large.mov",
        "Documents/notes.txt",
        "Documents/.hidden/large.bin",
        "Downloads/report.pdf",
        "Desktop/plan.txt",
        ".npmrc",
        ".m2/repository/own.jar",
        devices + openSimulator.uuidString + "/data/file",
        devices + unknownSimulator.uuidString + "/data/file"
    ]

    let home: URL
    let system: FakeCleanupSystem
    let power = UnlockTestPowerPort(initialLocked: false)
    let trash: SampleTrash
    let auditDirectory: URL

    /// With `only`, the home folder holds just these items of `offered`.
    init(only wanted: Set<String>? = nil) throws {
        let raw = FileManager.default.temporaryDirectory.appendingPathComponent("vetro-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        home = URL(fileURLWithPath: CareFiles.canonicalRealPath(raw.path), isDirectory: true)
        system = FakeCleanupSystem(homeDirectoryPath: home.path)
        trash = SampleTrash(folder: home.appendingPathComponent(".Trash"))
        auditDirectory = home
            .appendingPathComponent("Library/Application Support/uk.co.comonad.vetro.host/care-audit")
        for path in Self.neverOffered where wanted == nil {
            try write(path, bytes: path.contains("large") ? 200_000 : 4096)
        }
        for path in Self.offered.values.joined() where wanted?.contains(path) != false {
            let isFile = [".dmg", ".mov", ".plist"].contains(where: path.hasSuffix)
            try write(isFile ? path : path + "/deep/item.bin", bytes: path.hasSuffix(".mov") ? 200_000 : 8192)
        }
        let cloudPaths = [url("Documents/Synced").path]
        system.change { state in
            state.cloudPaths = Set(cloudPaths)
            state.simulators = [
                CleanupSimulator(id: Self.shutDownSimulator, name: "Phone, iOS 27.3", isShutDown: true, lastUse: nil),
                CleanupSimulator(id: Self.openSimulator, name: "Pad, iPadOS 27.3", isShutDown: false, lastUse: nil)
            ]
        }
    }

    func url(_ path: String) -> URL {
        home.appendingPathComponent(path)
    }

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: url(path).path)
    }

    func write(_ path: String, bytes: Int) throws {
        let file = url(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data(Self.secret.utf8)
        data.append(Data(repeating: 0x5A, count: max(0, bytes - data.count)))
        try data.write(to: file)
    }

    func fill(_ folder: String, count: Int, bytes: (Int) -> Int) throws {
        try FileManager.default.createDirectory(at: url(folder), withIntermediateDirectories: true)
        for index in 0 ..< count {
            try Data(count: bytes(index)).write(to: url(folder + "/file-\(index)"))
        }
    }

    func setChange(of path: String, to date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url(path).path)
    }

    static func later() -> Date {
        Date().addingTimeInterval(120 * 86400)
    }

    static let limits = CleanupScanLimits(largeFileBytes: 150_000)

    var files: CareFiles {
        CareFiles(homeDirectoryPath: home.path, moveToTrash: { [trash] in try trash.move($0) })
    }

    func scanner(
        files: (any CareFilePort)? = nil,
        hostBundlePath: String = "/Applications/VetroHost.app",
        limits: CleanupScanLimits = CleanMacFixture.limits,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) -> CleanupScanner {
        CleanupScanner(
            homeDirectoryPath: home.path,
            auditLogDirectoryPath: auditDirectory.path,
            hostBundlePath: hostBundlePath,
            files: files ?? self.files,
            system: system,
            limits: limits,
            now: now,
            today: Self.later
        )
    }

    @MainActor
    func controller(
        auditLog: any CareAuditLogging,
        requestAuditLog: (any CareAuditLogging)? = nil,
        accessibility: any AccessibilityPermissionChecking = StubAccessibilityChecker(trusted: true),
        openApps: (any OpenAppsPort)? = nil,
        clock: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) throws -> HostSessionController {
        let display = DisplayDescriptor(id: 1, name: "Main", width: 1920, height: 1080, scaleFactor: 2)
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: StubDisplayCaptureSource(displays: [display]),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: accessibility,
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            powerServices: HostPowerServices(powerControlPort: power, sleepObserver: InertSystemSleepObserver()),
            careServices: HostCareServices(
                homeDirectoryPath: home.path,
                filePort: files,
                runningAppsPort: StubRunningApplicationsPort(),
                auditLog: auditLog,
                requestAuditLog: requestAuditLog,
                cleanupSystem: system,
                cleanupLimits: Self.limits,
                openAppsPort: openApps,
                quitTimeLimit: .milliseconds(50),
                clock: clock,
                today: Self.later
            )
        )
        controller.waits.quitLook = .milliseconds(5)
        return controller
    }

    deinit {
        DispatchQueue.global(qos: .utility).async { [home] in
            let entries = FileManager.default.enumerator(at: home, includingPropertiesForKeys: nil)
            while let entry = entries?.nextObject() as? URL {
                _ = chflags(entry.path, 0)
            }
            try? FileManager.default.removeItem(at: home)
        }
    }
}
