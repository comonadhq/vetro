import AgentHook
import Darwin
import Foundation

struct DesktopClientFile: Sendable {
    typealias Problem = DesktopClient.Problem
    let client: DesktopClient
    let location: String
    let home: URL
    let helper: String

    init?(client: DesktopClient, home: URL, helper: String) {
        guard case let .file(location) = client.setup(helper: helper) else { return nil }
        self.client = client
        self.location = location
        self.home = home
        self.helper = helper
    }

    struct Plan: Sendable {
        fileprivate let source: DesktopClientFile
        fileprivate let previous: Snapshot?
        fileprivate let next: DesktopClient.Edit
        var adding: Bool { next.adding }
        var preview: String { next.preview }
        var client: DesktopClient { source.client }
        var location: String { source.location }

        @concurrent
        func apply() async throws {
            guard let directory = try source.parent(create: true) else { throw Problem.changed }
            defer { close(directory) }
            guard try source.read(directory) == previous else { throw Problem.changed }
            let temp = ".vetro-\(UUID().uuidString)"
            let descriptor = openat(directory, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard descriptor >= 0 else { throw Problem.unsupported }
            defer {
                close(descriptor)
                unlinkat(directory, temp, 0)
            }
            let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
            try output.write(contentsOf: next.result)
            try output.synchronize()
            guard try source.read(directory) == previous else { throw Problem.changed }
            let flags = previous == nil ? UInt32(RENAME_EXCL) : 0
            guard renameatx_np(directory, temp, directory, source.name, flags) == 0 else { throw Problem.changed }
        }
    }

    fileprivate struct Snapshot: Equatable, Sendable {
        let data: Data
        let inode: ino_t
    }

    private var name: String { URL(filePath: location).lastPathComponent }

    @concurrent
    func preview() async throws -> Plan {
        let directory = try parent(create: false)
        defer { if let directory { close(directory) } }
        let snapshot = try directory.flatMap { try read($0) }
        let edit = try client.edit(data: snapshot?.data, helper: helper)
        return Plan(source: self, previous: snapshot, next: edit)
    }

    private func parent(create: Bool) throws -> Int32? {
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
        var folder = open(home.path, flags)
        guard folder >= 0 else { throw Problem.unsupported }
        for part in location.split(separator: "/").dropLast() {
            let component = String(part)
            var next = openat(folder, component, flags)
            if next < 0, errno == ENOENT {
                if !create {
                    close(folder)
                    return nil
                }
                if mkdirat(folder, component, 0o700) == 0 { next = openat(folder, component, flags) }
            }
            close(folder)
            guard next >= 0 else { throw Problem.unsupported }
            folder = next
        }
        return folder
    }

    private func read(_ directory: Int32) throws -> Snapshot? {
        let input = openat(directory, name, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        if input < 0, errno == ENOENT { return nil }
        guard input >= 0 else { throw Problem.unsupported }
        defer { close(input) }
        var info = stat()
        guard fstat(input, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_nlink == 1, info.st_size <= 4_194_304, info.st_mode & S_IWUSR != 0
        else { throw Problem.unsupported }
        let handle = FileHandle(fileDescriptor: input, closeOnDealloc: false)
        let data = try handle.read(upToCount: 4_194_305) ?? Data()
        guard data.count == info.st_size else { throw Problem.changed }
        return Snapshot(data: data, inode: info.st_ino)
    }
}
