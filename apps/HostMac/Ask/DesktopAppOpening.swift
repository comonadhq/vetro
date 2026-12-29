import AppKit
import CoreProtocol
import Security
import Synchronization

struct InstalledMacApp: Equatable, Sendable {
    let name: String
    let url: URL
    let bundleID: String
    private let package: Stamp
    private let executable: Stamp

    private struct Stamp: Equatable, Sendable {
        let device: dev_t
        let file: ino_t
        let seconds: Int
        let nanos: Int

        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { return nil }
            device = info.st_dev
            file = info.st_ino
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }
    }

    private static let folders = ["/System/Applications", "/Applications", "/System/Applications/Utilities"]

    @concurrent
    static func names() async -> [String] {
        let entries = folders.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
        let names = entries.filter { $0.hasSuffix(".app") && !$0.hasPrefix(".") }.map { String($0.dropLast(4)) }
        return (names + ["Finder", "Safari"]).sorted()
    }

    @concurrent
    static func catalog(allowed: @Sendable (String) -> Bool) async -> [Self] {
        var names: Set<String> = []
        for directory in folders {
            guard !Task.isCancelled else { return [] }
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: directory) else { continue }
            for entry in entries where entry.hasSuffix(".app") && !entry.hasPrefix(".") {
                names.insert(String(entry.dropLast(4)))
            }
        }
        var result: [Self] = []
        for name in names.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            guard !Task.isCancelled else { return [] }
            let matches = lookup(name)
            guard matches.count == 1, let app = matches.first, app.name == name,
                  !ProtectedApps.isNeverAsked(app.bundleID), allowed(app.bundleID) else { continue }
            result.append(app)
        }
        return result
    }

    static func lookup(_ name: String) -> [Self] {
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":") else { return [] }
        return folders.compactMap { directory in
            let folder = URL(filePath: directory, directoryHint: .isDirectory)
            let url = folder.appending(component: name + ".app", directoryHint: .isDirectory)
            guard let actual = try? url.resourceValues(forKeys: [.nameKey]).name,
                  actual.localizedCaseInsensitiveCompare(name + ".app") == .orderedSame else { return nil }
            let candidate = folder.appending(component: actual, directoryHint: .isDirectory)
            if let app = Self(url: candidate) { return app }
            guard candidate.path == "/Applications/Safari.app" else { return nil }
            let system = URL(filePath: "/System/Cryptexes/App/System/Applications/Safari.app")
            let resolved = candidate.resolvingSymlinksInPath()
            guard resolved.path == system.resolvingSymlinksInPath().path,
                  let app = Self(url: resolved), app.bundleID == "com.apple.Safari" else { return nil }
            return app
        }
    }

    init?(url: URL) {
        guard let package = Stamp(url), let bundle = Bundle(url: url),
              let id = bundle.bundleIdentifier, !id.isEmpty,
              id.wholeMatch(of: /[a-zA-Z0-9\-\.]+/) != nil,
              let binary = bundle.executableURL, let executable = Stamp(binary),
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
              bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool != true,
              bundle.object(forInfoDictionaryKey: "LSUIElement") as? Bool != true else { return nil }
        name = url.deletingPathExtension().lastPathComponent
        self.url = url
        bundleID = id
        self.package = package
        self.executable = executable
    }

    func verified() -> Bool {
        let rule = "anchor apple generic and identifier \"\(bundleID)\""
        var requirement: SecRequirement?
        var code: SecStaticCode?
        guard !ProtectedApps.isNeverAsked(bundleID),
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess && Self(url: url) == self
    }
}

struct AppOpening: Sendable {
    let lookup: @Sendable (String) -> [InstalledMacApp]
    let unchanged: @Sendable (InstalledMacApp) -> Bool
    let open: @Sendable (InstalledMacApp, @escaping @Sendable (Int32?) -> Void) -> Void

    static let unavailable = Self(lookup: { _ in [] }, unchanged: { _ in false }, open: { _, done in done(nil) })
    static let live = Self(lookup: InstalledMacApp.lookup, unchanged: { $0.verified() }, open: launch)

    private static func launch(_ app: InstalledMacApp, done: @escaping @Sendable (Int32?) -> Void) {
        NSWorkspace.shared.openApplication(at: app.url, configuration: .init()) { process, error in
            guard error == nil, let process, process.bundleIdentifier == app.bundleID,
                  process.bundleURL?.path == app.url.path, !process.isTerminated else { return done(nil) }
            done(process.processIdentifier)
        }
    }
}

enum DesktopAppTarget: Equatable, Sendable {
    case running(OpenAppProcess)
    case installed(InstalledMacApp)

    var name: String {
        switch self {
        case let .running(app): app.name
        case let .installed(app): app.name
        }
    }

    var path: String {
        switch self {
        case let .running(app): app.bundlePath ?? ""
        case let .installed(app): app.url.path
        }
    }

    var identifier: String? {
        switch self {
        case let .running(app): app.bundleID
        case let .installed(app): app.bundleID
        }
    }

    var needsLaunch: Bool {
        if case .installed = self { return true }
        return false
    }

    func matches(_ current: OpenAppProcess) -> Bool {
        switch self {
        case let .running(app): app == current
        case .installed: current.bundlePath == path && current.bundleID == identifier && current.launchDate != nil
        }
    }
}

final class DesktopArrival: Sendable {
    enum State: Equatable { case waiting, failed, opened(Int32) }
    private let result = Mutex(State.waiting)
    var state: State { result.withLock { $0 } }

    func finish(_ process: Int32?) {
        result.withLock { $0 = process.map(State.opened) ?? .failed }
    }
}
