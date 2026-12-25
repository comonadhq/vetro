import Darwin
import Foundation
import Network
import NetworkAdapters
import Synchronization

struct SplitMix64Generator: Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

struct DeterministicBlockLossSchedule: Sendable {
    let blockSize: Int
    private var rng: SplitMix64Generator
    private var packetIndexInBlock = 0
    private var dropIndexInCurrentBlock: Int

    init(seed: UInt64, blockSize: Int = 50) {
        self.blockSize = max(1, blockSize)
        var generator = SplitMix64Generator(seed: seed)
        dropIndexInCurrentBlock = Int(generator.next() % UInt64(max(1, blockSize)))
        rng = generator
    }

    mutating func shouldDropPacket() -> Bool {
        let shouldDrop = packetIndexInBlock == dropIndexInCurrentBlock
        packetIndexInBlock += 1
        if packetIndexInBlock >= blockSize {
            packetIndexInBlock = 0
            dropIndexInCurrentBlock = Int(rng.next() % UInt64(blockSize))
        }
        return shouldDrop
    }
}

enum PacketFrameKind: UInt8 {
    case data = 0x01
    case ack = 0x02
    case close = 0x03
}

struct DatagramPacket {
    static let magic: UInt8 = 0x56
    static let headerSize = 10
    static let maxPayloadBytes = 1200

    let kind: PacketFrameKind
    let connID: UInt32
    let seq: UInt32
    let payload: Data

    func encode() -> Data {
        var out = Data(capacity: Self.headerSize + payload.count)
        out.append(Self.magic)
        out.append(kind.rawValue)
        appendUInt32(connID, to: &out)
        appendUInt32(seq, to: &out)
        out.append(payload)
        return out
    }

    static func decode(_ data: Data) -> Self? {
        guard data.count >= headerSize,
              data[data.startIndex] == magic,
              let kind = PacketFrameKind(rawValue: data[data.index(after: data.startIndex)])
        else {
            return nil
        }
        let connID = readUInt32(data, offset: 2)
        let seq = readUInt32(data, offset: 6)
        let payloadStart = data.index(data.startIndex, offsetBy: headerSize)
        return Self(kind: kind, connID: connID, seq: seq, payload: Data(data[payloadStart...]))
    }

    private func appendUInt32(_ value: UInt32, to data: inout Data) {
        var big = value.bigEndian
        withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
    }

    private static func readUInt32(_ data: Data, offset: Int) -> UInt32 {
        let idx = data.index(data.startIndex, offsetBy: offset)
        return (UInt32(data[idx]) << 24)
            | (UInt32(data[data.index(idx, offsetBy: 1)]) << 16)
            | (UInt32(data[data.index(idx, offsetBy: 2)]) << 8)
            | UInt32(data[data.index(idx, offsetBy: 3)])
    }
}

final class LoopbackUDPSocket: @unchecked Sendable {
    let fd: Int32
    let port: UInt16
    private var readSource: DispatchSourceRead?
    private var isClosed = false

    init(queue: DispatchQueue, onDatagram: @escaping @Sendable (Data, UInt16) -> Void) throws {
        let sock = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        guard sock >= 0 else {
            throw NetworkAdapterError.listenerFailed("Failed to open UDP socket")
        }
        var one: Int32 = 1
        _ = setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        let flags = fcntl(sock, F_GETFL, 0)
        _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            Darwin.close(sock)
            throw NetworkAdapterError.listenerFailed("Failed to bind UDP socket")
        }
        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(sock, $0, &boundLen)
            }
        }
        fd = sock
        port = UInt16(bigEndian: boundAddr.sin_port)

        let source = DispatchSource.makeReadSource(fileDescriptor: sock, queue: queue)
        source.setEventHandler {
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                var sender = sockaddr_in()
                var length = socklen_t(MemoryLayout<sockaddr_in>.size)
                let count = withUnsafeMutablePointer(to: &sender) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.recvfrom(sock, &buffer, buffer.count, 0, $0, &length)
                    }
                }
                if count <= 0 {
                    break
                }
                onDatagram(Data(buffer[0 ..< count]), UInt16(bigEndian: sender.sin_port))
            }
        }
        source.setCancelHandler {
            Darwin.close(sock)
        }
        readSource = source
        source.resume()
    }

    func send(_ data: Data, toPort destinationPort: UInt16) {
        guard !isClosed else {
            return
        }
        var dest = sockaddr_in()
        dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = destinationPort.bigEndian
        dest.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else {
                return
            }
            withUnsafePointer(to: &dest) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    _ = Darwin.sendto(fd, base, raw.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    func close() {
        guard !isClosed else {
            return
        }
        isClosed = true
        readSource?.cancel()
        readSource = nil
    }
}
