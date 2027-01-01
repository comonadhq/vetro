import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroHost

@MainActor
final class FilePhone {
    let client: ClientQuicTransport
    var cancelsAfterTheFirstPart = false
    private(set) var largestFootprint: UInt64 = 0
    let controller: HostSessionController
    let powerPort: UnlockTestPowerPort
    let pasteboard = FakeHostPasteboard()
    private let folder: URL
    private let sender = ClientFileDropSender()
    private var last = ClientFileTransferProgress.idle

    var parts: [String] {
        HostLargeFileTests.parts(in: folder)
    }

    init(
        features: ProtocolFeatureSet = .v1Baseline,
        availableBytes: UInt64? = nil,
        isMacLocked: Bool = false,
        showsPicture: Bool = true,
        clipboardPollInterval: Duration = .milliseconds(350),
        waits: HostWaits = HostWaits()
    ) async throws {
        powerPort = UnlockTestPowerPort(initialLocked: isMacLocked)
        folder = FileManager.default.temporaryDirectory.appending(path: "vetro-phone-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(initialPeers: [
                PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
            ]),
            captureSource: StubDisplayCaptureSource(displays: [
                DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
            ]),
            downloadsStaging: LocalDownloadsStaging(
                downloadsDirectory: folder,
                availableBytes: { _ in availableBytes }
            ),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            productivityServices: HostProductivityServices(
                pasteboard: pasteboard,
                clipboardPollInterval: clipboardPollInterval
            ),
            powerServices: HostPowerServices(powerControlPort: powerPort, sleepObserver: InertSystemSleepObserver())
        )
        controller.waits = waits
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let hello = ControlMessage.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features))
        try await client.sendFrame(WireFrame(channel: .control, payload: hello.encode()))
        while true {
            if case .welcome = try await Self.nextMessage(on: client) {
                break
            }
        }
        if showsPicture {
            try await showFirstPicture(on: controller)
        }
    }

    func saved(_ name: String) -> URL {
        folder.appending(path: name)
    }

    func send(_ url: URL) async -> ClientFileTransferProgress {
        let answers = Task { [sender, client] in
            while !Task.isCancelled {
                if case let .fileTransfer(status) = try await Self.nextMessage(on: client) {
                    await sender.receiveStatus(status)
                }
            }
        }
        defer { answers.cancel() }
        await sender.sendFile(
            at: url,
            over: .sample,
            sendBulk: { [client] frame throws(NetworkAdapterError) in
                try await Self.send(frame, on: client)
            },
            onProgress: { [weak self] progress in await self?.show(progress) }
        )
        return last
    }

    func send(_ message: ControlMessage) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }

    func nextStatus() async throws -> FileTransferStatus {
        try await next { if case let .fileTransfer(status) = $0 { status } else { nil } }
    }

    func next<Value>(_ find: (ControlMessage) -> Value?) async throws -> Value {
        while true {
            if let message = try await Self.nextMessage(on: client), let value = find(message) {
                return value
            }
        }
    }

    func end() async {
        await client.close()
        await controller.stopHosting()
        try? FileManager.default.removeItem(at: folder)
    }

    private func show(_ progress: ClientFileTransferProgress) async {
        last = progress
        largestFootprint = max(largestFootprint, ProcessMemory.footprintBytes)
        if cancelsAfterTheFirstPart, case let .sending(sending) = progress, sending.sentBytes > 0 {
            await sender.cancel(failure: .cancelledByClient) { [client] frame throws(NetworkAdapterError) in
                try await Self.send(frame, on: client)
            }
        }
    }

    nonisolated static func send(
        _ frame: BulkFrame,
        on client: ClientQuicTransport
    ) async throws(NetworkAdapterError) {
        guard let payload = try? frame.encode(), let wire = try? WireFrame(channel: .bulk, payload: payload) else {
            throw .connectionClosed
        }
        try await client.sendFrame(wire)
    }

    nonisolated static func nextMessage(on client: ClientQuicTransport) async throws -> ControlMessage? {
        let frame = try await client.receiveFrame()
        return frame.channel == .control ? try ControlMessage.decode(frame.payload) : nil
    }
}

extension FileConnection {
    static let sample = Self(name: "home", maximumBytes: FileByteCount.maximum, roundTrip: { nil })
}
