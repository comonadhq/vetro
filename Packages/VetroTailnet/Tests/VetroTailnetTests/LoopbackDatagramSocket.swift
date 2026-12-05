import Darwin

struct Datagram: Equatable {
    let bytes: [UInt8]
    let sourcePort: UInt16
}

final class LoopbackDatagramSocket {
    let port: UInt16
    private let descriptor: Int32

    init() throws {
        let socketDescriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socketDescriptor >= 0 else {
            throw TestControlFailure(description: "socket failed with errno \(errno)")
        }
        var timeout = timeval(tv_sec: 0, tv_usec: 500_000)
        var address = Self.loopback(port: 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let timeoutLength = socklen_t(MemoryLayout<timeval>.size)
        guard setsockopt(socketDescriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, timeoutLength) == 0,
              Self.withSocketAddress(&address, { bind(socketDescriptor, $0, length) }) == 0,
              Self.withSocketAddress(&address, { getsockname(socketDescriptor, $0, &length) }) == 0
        else {
            close(socketDescriptor)
            throw TestControlFailure(description: "the loopback socket setup failed with errno \(errno)")
        }
        descriptor = socketDescriptor
        port = UInt16(bigEndian: address.sin_port)
    }

    deinit {
        close(descriptor)
    }

    func send(_ bytes: [UInt8], toPort port: UInt16) {
        var address = Self.loopback(port: port)
        _ = bytes.withUnsafeBytes { buffer in
            Self.withSocketAddress(&address) {
                sendto(descriptor, buffer.baseAddress, buffer.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    func receive() -> Datagram? {
        var buffer = [UInt8](repeating: 0, count: 2048)
        var source = Self.loopback(port: 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let count = buffer.withUnsafeMutableBytes { raw in
            Self.withSocketAddress(&source) { recvfrom(descriptor, raw.baseAddress, raw.count, 0, $0, &length) }
        }
        guard count > 0 else {
            return nil
        }
        return Datagram(bytes: Array(buffer.prefix(count)), sourcePort: UInt16(bigEndian: source.sin_port))
    }

    private static func loopback(port: UInt16) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: INADDR_LOOPBACK.bigEndian)
        return address
    }

    private static func withSocketAddress<Result>(
        _ address: inout sockaddr_in,
        _ body: (UnsafeMutablePointer<sockaddr>) -> Result
    ) -> Result {
        withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1, body)
        }
    }
}
