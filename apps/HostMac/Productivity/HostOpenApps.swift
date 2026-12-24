import AppKit
import CoreProtocol
import Darwin
import Foundation

struct OpenAppProcess: Equatable, Sendable {
    let processID: pid_t
    let launchDate: Date?
    let name: String
    let bundleID: String?
    let bundlePath: String?
}

struct OpenAppMemory: Equatable, Sendable {
    let app: OpenAppProcess
    let bytes: UInt64
}

struct ProcessSample: Equatable, Sendable {
    let processID: pid_t
    let parentID: pid_t
    let path: String
    let memoryBytes: UInt64
}

@MainActor
protocol OpenAppsPort: Sendable {
    func openApps() -> [OpenAppProcess]
    func quit(_ app: OpenAppProcess) -> Bool
    func isRunning(_ app: OpenAppProcess) -> Bool
    nonisolated func processes() -> [ProcessSample]
}

enum OpenAppRules {
    private static let protectedIdentifiers: Set<String> = ["com.apple.finder"]
    private static let ownIdentifier = "uk.co.comonad.vetro"

    static func canQuit(_ app: OpenAppProcess) -> Bool {
        guard let identifier = app.bundleID?.lowercased() else {
            return true
        }
        return !protectedIdentifiers.contains(identifier) && !identifier.hasPrefix(ownIdentifier)
    }

    static func memory(of apps: [OpenAppProcess], processes: [ProcessSample]) -> [OpenAppMemory] {
        let parents = Dictionary(processes.map { ($0.processID, $0.parentID) }, uniquingKeysWith: { first, _ in first })
        let owners = Set(apps.map(\.processID))
        var bytes: [pid_t: UInt64] = [:]
        for process in processes {
            guard let owner = owner(of: process, apps: apps, owners: owners, parents: parents) else {
                continue
            }
            bytes[owner] = (bytes[owner] ?? 0).saturatingAdd(process.memoryBytes)
        }
        return apps
            .map { OpenAppMemory(app: $0, bytes: bytes[$0.processID] ?? 0) }
            .sorted { $0.bytes == $1.bytes ? $0.app.name < $1.app.name : $0.bytes > $1.bytes }
    }

    private static func owner(
        of process: ProcessSample,
        apps: [OpenAppProcess],
        owners: Set<pid_t>,
        parents: [pid_t: pid_t]
    ) -> pid_t? {
        var current = process.processID
        for _ in 0 ..< 32 where current > 1 {
            if owners.contains(current) {
                return current
            }
            current = parents[current] ?? 0
        }
        return apps
            .filter { app in app.bundlePath.map { process.path.hasPrefix($0 + "/") } ?? false }
            .max { ($0.bundlePath?.count ?? 0) < ($1.bundlePath?.count ?? 0) }?
            .processID
    }
}

struct SystemOpenAppsPort: OpenAppsPort {
    func openApps() -> [OpenAppProcess] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier > 0 }
            .map { app in
                OpenAppProcess(
                    processID: app.processIdentifier,
                    launchDate: app.launchDate,
                    name: app.localizedName ?? app.bundleIdentifier ?? "\(app.processIdentifier)",
                    bundleID: app.bundleIdentifier,
                    bundlePath: app.bundleURL?.path
                )
            }
    }

    func quit(_ app: OpenAppProcess) -> Bool {
        runningApplication(app)?.terminate() ?? false
    }

    func isRunning(_ app: OpenAppProcess) -> Bool {
        runningApplication(app)?.isTerminated == false
    }

    private func runningApplication(_ app: OpenAppProcess) -> NSRunningApplication? {
        guard let running = NSRunningApplication(processIdentifier: app.processID),
              running.bundleIdentifier == app.bundleID,
              running.launchDate == app.launchDate
        else {
            return nil
        }
        return running
    }

    nonisolated func processes() -> [ProcessSample] {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else {
            return []
        }
        var ids = [pid_t](repeating: 0, count: Int(capacity) + 64)
        let count = proc_listallpids(&ids, Int32(ids.count * MemoryLayout<pid_t>.stride))
        return ids.prefix(Int(max(0, count))).compactMap(sampleProcess)
    }
}

struct InertOpenAppsPort: OpenAppsPort {
    func openApps() -> [OpenAppProcess] {
        []
    }

    func quit(_: OpenAppProcess) -> Bool {
        false
    }

    func isRunning(_: OpenAppProcess) -> Bool {
        false
    }

    nonisolated func processes() -> [ProcessSample] {
        []
    }
}

private func sampleProcess(_ processID: pid_t) -> ProcessSample? {
    var usage = rusage_info_v4()
    let status = withUnsafeMutablePointer(to: &usage) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(processID, RUSAGE_INFO_V4, $0)
        }
    }
    guard status == 0 else {
        return nil
    }
    var info = proc_bsdshortinfo()
    let infoSize = Int32(MemoryLayout<proc_bsdshortinfo>.stride)
    guard proc_pidinfo(processID, PROC_PIDT_SHORTBSDINFO, 0, &info, infoSize) == infoSize else {
        return nil
    }
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
    let length = proc_pidpath(processID, &buffer, UInt32(buffer.count))
    let path = String(bytes: buffer.prefix(Int(max(0, length))).map(UInt8.init(bitPattern:)), encoding: .utf8)
    return ProcessSample(
        processID: processID,
        parentID: pid_t(info.pbsi_ppid),
        path: path ?? "",
        memoryBytes: usage.ri_phys_footprint
    )
}
