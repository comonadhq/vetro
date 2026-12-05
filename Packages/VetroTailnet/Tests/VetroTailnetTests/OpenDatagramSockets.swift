import Darwin

struct OpenDatagramSocket: Hashable {
    let descriptor: Int32
    let localPort: UInt16
}

func openIPDatagramSockets() -> Set<OpenDatagramSocket> {
    Set((0 ..< getdtablesize()).compactMap(openIPDatagramSocket(descriptor:)))
}

private func openIPDatagramSocket(descriptor: Int32) -> OpenDatagramSocket? {
    var type: Int32 = 0
    var typeLength = socklen_t(MemoryLayout<Int32>.size)
    guard getsockopt(descriptor, SOL_SOCKET, SO_TYPE, &type, &typeLength) == 0, type == SOCK_DGRAM else {
        return nil
    }
    var address = sockaddr_storage()
    var addressLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
    let named = withUnsafeMutablePointer(to: &address) { storage in
        storage.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &addressLength) }
    }
    guard named == 0, let port = ipPort(of: address) else {
        return nil
    }
    return OpenDatagramSocket(descriptor: descriptor, localPort: port)
}

private func ipPort(of address: sockaddr_storage) -> UInt16? {
    withUnsafePointer(to: address) { storage in
        switch Int32(address.ss_family) {
        case AF_INET:
            storage.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin_port) }
        case AF_INET6:
            storage.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin6_port) }
        default:
            nil
        }
    }
}
