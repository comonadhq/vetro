import AVFoundation
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroClient

@Suite("Client Productivity Hardening", .serialized)
@MainActor
struct ClientProductivityHardeningTests {
    @Test("S5: Failover records validated welcome so audioState and fileTransfer keep the Session alive")
    func failoverPreservesNegotiatedWelcomeForProductivityControls() async throws {
        let transport1 = ProductivityTransportDouble(hostInputEnabled: true)
        let transport2 = ProductivityTransportDouble(hostInputEnabled: true)
        let store = try await makeFailoverStore(transports: [transport1, transport2])
        defer { Task { await store.disconnect(reason: "done") } }

        await transport1.close()
        #expect(await waitCondition {
            let sentOnNewRoute = await !transport2.sentControls.isEmpty
            return store.connectionState.isConnected && store.failoverStatus == .idle && sentOnNewRoute
        })

        let expectedAudioState = AudioStreamState.streaming(codec: .opus, sampleRateHz: 48000, channelCount: 2)
        let audioStateFrame = try WireFrame(
            channel: .control,
            payload: ControlMessage.audioState(expectedAudioState).encode()
        )
        await transport2.deliverInbound(audioStateFrame)
        #expect(await waitCondition { store.hostAudioState == expectedAudioState })

        let temp = try makeUploadFile(name: "report.pdf", byteCount: 32 * 1024)
        defer { try? FileManager.default.removeItem(at: temp.directory) }
        await store.sendFile(at: temp.fileURL)
        #expect(store.fileTransferProgress == .saved(fileName: "report.pdf"))
        #expect(store.connectionState.isConnected)
    }

    private func makeFailoverStore(transports: [ProductivityTransportDouble]) async throws -> WorkspaceStore {
        let nextIndex = Mutex(0)
        let keychain = InMemoryClientKeychainBackend()
        let hostKey = NoisePrivateKey()
        let hostStore = PairedHostStore(backend: keychain)
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: hostKey.publicKey.hexString,
            endpoints: ["lan://127.0.0.1:7443"],
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            enableBonjour: false,
            transportFactory: { _ in
                let index = nextIndex.withLock { current in
                    let value = min(current, transports.count - 1)
                    current += 1
                    return value
                }
                return transports[index]
            },
            connectionCheckProber: { _, _, _, _ in 5 },
            failoverConfig: FailoverConfiguration(
                maxCycles: 2,
                baseBackoffSeconds: 0,
                maxBackoffSeconds: 0,
                staggerDelay: .milliseconds(1),
                sleeper: { _ in }
            )
        )
        await store.loadPairedHosts()
        try await store.connect(to: record)
        #expect(await waitCondition { store.connectionState.isConnected })
        return store
    }

    private func makeUploadFile(name: String, byteCount: Int) throws -> (directory: URL, fileURL: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vetro-s5-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent(name)
        try Data((0 ..< byteCount).map { UInt8($0 & 0xFF) }).write(to: fileURL)
        return (dir, fileURL)
    }

    private func waitCondition(
        timeout: Duration = .seconds(3),
        condition: @escaping @MainActor () async -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }
}
