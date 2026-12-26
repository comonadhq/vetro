import AppKit
import Darwin
import Foundation

enum RunningProcesses {
    private static let spareIdentifiers = 256

    static func identifiers() -> [pid_t]? {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else {
            return nil
        }
        var ids = [pid_t](repeating: 0, count: Int(capacity) + spareIdentifiers)
        let count = Int(proc_listallpids(&ids, Int32(ids.count * MemoryLayout<pid_t>.stride)))
        return count > 0 && count < ids.count ? Array(ids.prefix(count)) : nil
    }

    static func programPaths() -> [String]? {
        identifiers().map { ids in
            ids.compactMap(path(of:)) + NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path }
        }
    }

    static func path(of processID: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(processID, &buffer, UInt32(buffer.count))
        guard length > 0 else {
            return nil
        }
        return String(bytes: buffer.prefix(Int(length)).map(UInt8.init(bitPattern:)), encoding: .utf8)
    }
}
