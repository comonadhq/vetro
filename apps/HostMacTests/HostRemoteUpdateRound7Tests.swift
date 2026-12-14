import CoreProtocol
import CryptoNoise
import Darwin
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

@MainActor
@Suite("Host Remote Update Round 7 Hardening", .serialized)
struct HostRemoteUpdateRound7Tests {
    @Test(
        "Loopback archive server stop immediately cancels active stalled connections",
        .timeLimit(.minutes(1))
    )
    func loopbackServerStopCancelsActiveStalledConnectionImmediately() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-r7-s22-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let archiveURL = tempRoot.appendingPathComponent("update.zip")
        try Data("signed-archive-payload".utf8).write(to: archiveURL)
        let server = try #require(HostUpdateLoopbackArchiveServer.start(archiveFileURL: archiveURL))
        defer { server.stop() }
        let port = try #require(server.downloadURL.port)

        let clientFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        try #require(clientFD >= 0)
        defer { Darwin.close(clientFD) }
        var recvTimeout = timeval(tv_sec: 1, tv_usec: 0)
        _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &recvTimeout, socklen_t(MemoryLayout<timeval>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr = in_addr(s_addr: in_addr_t(INADDR_LOOPBACK).bigEndian)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(clientFD, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        #expect(connected == 0)

        try await Task.sleep(for: .milliseconds(100))
        server.stop()

        let readResult: Int = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var byte: UInt8 = 0
                let count = Darwin.read(clientFD, &byte, 1)
                continuation.resume(returning: count)
            }
        }
        #expect(readResult == 0)
    }
}
