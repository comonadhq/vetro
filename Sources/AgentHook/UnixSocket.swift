import Darwin
import Foundation

struct UnixSocket: Sendable {
    let descriptor: Int32

    static func make() -> Self? {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            return nil
        }
        return Self(quiet: descriptor)
    }

    init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    private init(quiet descriptor: Int32) {
        var isOn: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &isOn, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        self.init(descriptor: descriptor)
    }

    func accept() -> Self? {
        let connection = Darwin.accept(descriptor, nil, nil)
        return connection >= 0 ? Self(quiet: connection) : nil
    }

    func close() {
        Darwin.close(descriptor)
    }

    func connect(to path: String) -> Bool {
        withAddress(path) { Darwin.connect(descriptor, $0, $1) } == 0
    }

    func bind(to path: String) -> Bool {
        withAddress(path) { Darwin.bind(descriptor, $0, $1) } == 0
    }

    var isClosedByPeer: Bool {
        var byte: UInt8 = 0
        return recv(descriptor, &byte, 1, MSG_PEEK | MSG_DONTWAIT) == 0
    }

    var isFromSameUser: Bool {
        var user = uid_t.max
        var group = gid_t.max
        return getpeereid(descriptor, &user, &group) == 0 && user == geteuid()
    }

    func read(_ count: Int, within time: Duration) -> Data? {
        let end = ContinuousClock.now + time
        var bytes = Data()
        while bytes.count < count {
            guard Self.wait(for: [descriptor], until: end) == descriptor else {
                return nil
            }
            var buffer = [UInt8](repeating: 0, count: count - bytes.count)
            let size = Darwin.read(descriptor, &buffer, buffer.count)
            guard size > 0 else {
                return nil
            }
            bytes.append(contentsOf: buffer[..<size])
        }
        return bytes
    }

    func write(_ data: Data) -> Bool {
        var rest = Array(data)
        while !rest.isEmpty {
            let size = Darwin.write(descriptor, rest, rest.count)
            guard size > 0 else {
                return false
            }
            rest.removeFirst(size)
        }
        return true
    }

    static func wait(for descriptors: [Int32], until end: ContinuousClock.Instant) -> Int32? {
        var polls = descriptors.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
        while true {
            let left = end - .now
            guard left > .zero else {
                return nil
            }
            let milliseconds = Int32(clamping: Int64(left / .milliseconds(1)) + 1)
            let count = poll(&polls, nfds_t(polls.count), milliseconds)
            if count > 0 {
                return polls.first { $0.revents != 0 }?.fd
            }
            guard count == 0 || errno == EINTR else {
                return nil
            }
        }
    }

    private func withAddress(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            errno = ENAMETOOLONG
            return -1
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }
}
