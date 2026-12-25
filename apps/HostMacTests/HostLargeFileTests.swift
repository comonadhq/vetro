import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@Suite("Host Large Files", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostLargeFileTests {
    private static let largeBytes: UInt64 = 512 * 1024 * 1024

    @Test("A large file goes from the phone to Downloads, and the memory stays flat [control:large-file-memory]")
    func largeFileArrives() async throws {
        let file = try SparseFile(bytes: Self.largeBytes)
        defer { file.remove() }
        let phone = try await FilePhone()
        let before = ProcessMemory.footprintBytes
        #expect(await phone.send(file.url) == .saved(fileName: "holiday.mov"))
        let saved = try phone.saved("holiday.mov").resourceValues(forKeys: [.fileSizeKey]).fileSize
        #expect(saved == Int(Self.largeBytes))
        #expect(phone.largestFootprint < before + 96_000_000)
        #expect(phone.parts.isEmpty)
        await phone.end()
    }

    @Test("Cancel in the middle of a large file leaves no part on the Mac [control:large-file-cancel]")
    func cancelLeavesNothing() async throws {
        let file = try SparseFile(bytes: Self.largeBytes)
        defer { file.remove() }
        let phone = try await FilePhone()
        phone.cancelsAfterTheFirstPart = true
        #expect(await phone.send(file.url) == .failed(fileName: "holiday.mov", failure: .cancelledByClient))
        try await waitUntilMain(timeout: .seconds(20)) { phone.parts.isEmpty }
        #expect(!FileManager.default.fileExists(atPath: phone.saved("holiday.mov").path))
        await phone.end()
    }

    @Test("The Mac measures the disk behind a linked Downloads folder [control:host-file-space-disk]")
    func measuresTheRealDisk() async throws {
        let folder = try Self.folder()
        let link = FileManager.default.temporaryDirectory.appending(path: "vetro-link-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        defer {
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.removeItem(at: folder)
        }
        let measured = Mutex<[String]>([])
        let staging = LocalDownloadsStaging(downloadsDirectory: link, availableBytes: { place in
            measured.withLock { $0.append(place.path) }
            return nil
        })
        let part = try await staging.openStaging(for: Self.offer(bytes: 5), sessionID: UUID())
        #expect(measured.withLock(\.self) == [link.appending(path: ".vetro-staging").path])
        #expect(HostDiskSpace.availableBytes(at: folder) != nil)
        await staging.discard(staging: part)
    }

    @Test("The Mac keeps 500 MB free, and 5 GB after a file over 100 MB [control:host-file-space]", arguments: [
        SpaceCase(3_000_000, 503_000_000, nil),
        SpaceCase(3_000_000, 502_999_999, 1),
        SpaceCase(104_857_600, 604_857_600, nil),
        SpaceCase(104_857_601, 5_104_857_601, nil),
        SpaceCase(2_000_000_000, 3_800_000_000, 3_200_000_000)
    ])
    func keepsFreeSpace(row: SpaceCase) async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let staging = LocalDownloadsStaging(downloadsDirectory: folder, availableBytes: { _ in row.available })
        let offer = try Self.offer(bytes: row.size)
        if let missing = row.missing {
            await #expect(throws: DownloadsStagingError.notEnoughSpace(missingBytes: missing)) {
                try await staging.openStaging(for: offer, sessionID: UUID())
            }
            #expect(Self.parts(in: folder).isEmpty)
        } else {
            let part = try await staging.openStaging(for: offer, sessionID: UUID())
            await staging.discard(staging: part)
        }
    }

    @Test(
        "The phone gets the missing size, and an older phone gets the old answer [control:host-file-space-answer]",
        arguments: [true, false]
    )
    func missingSpaceAnswer(isOlder: Bool) async throws {
        let features = isOlder ? ProtocolFeatureSet.v1Baseline.subtracting(.largeFiles) : .v1Baseline
        let phone = try await FilePhone(features: features, availableBytes: 400_000_000)
        let offer = try Self.offer(bytes: 3_000_000)
        try await phone.client.sendFrame(WireFrame(channel: .bulk, payload: BulkFrame.offer(offer).encode()))
        let expected = isOlder
            ? FileTransferStatus.failed(offer.transferID, .storage)
            : .needsSpace(offer.transferID, missingBytes: 103_000_000)
        #expect(try await phone.nextStatus() == expected)
        #expect(phone.parts.isEmpty)
        await phone.end()
    }

    @Test("A part that a crash left goes away at the start, and no other file does [control:host-file-leftover]")
    func leftoversGoAway() async throws {
        let suiteName = "remote-setup-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { removePrivateTestDefaults(defaults, suiteName: suiteName) }
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let hidden = folder.appending(path: ".vetro-staging")
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        let old = "\(UUID().uuidString)-\(UUID().uuidString).part"
        let others = ["notes.part", "\(UUID().uuidString).part", "holiday.mov"]
        for name in [old] + others {
            try Data([1]).write(to: hidden.appending(path: name))
        }
        let mac = LocalDownloadsStaging(
            downloadsDirectory: folder,
            availableBytes: { _ in nil },
            openPart: OpenPartNote(defaults: defaults)
        )
        await mac.removeLeftoversOfACrash()
        #expect(Self.parts(in: folder).contains(old))

        defaults.set(true, forKey: OpenPartNote.key)
        await mac.removeLeftoversOfACrash()
        #expect(Set(Self.parts(in: folder)) == Set(others))
        #expect(!defaults.bool(forKey: OpenPartNote.key))

        let open = try await mac.openStaging(for: Self.offer(bytes: 5), sessionID: UUID())
        #expect(defaults.bool(forKey: OpenPartNote.key))
        await mac.removeLeftoversOfACrash()
        #expect(Self.parts(in: folder).contains(open.lastPathComponent))
        await mac.discard(staging: open)
        #expect(Set(Self.parts(in: folder)) == Set(others))
        #expect(!defaults.bool(forKey: OpenPartNote.key))
    }

    private static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vetro-large-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func parts(in folder: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: ".vetro-staging").path)) ?? []
    }

    private static func offer(bytes: UInt64) throws -> FileOffer {
        try FileOffer(
            transferID: FileTransferID(UUID()),
            name: TransferBasename("holiday.mov"),
            size: FileByteCount(bytes),
            digest: FileSHA256Digest(Data(repeating: 7, count: FileSHA256Digest.byteCount))
        )
    }
}

struct SpaceCase: Sendable {
    let size: UInt64
    let available: UInt64
    let missing: UInt64?

    init(_ size: UInt64, _ available: UInt64, _ missing: UInt64?) {
        self.size = size
        self.available = available
        self.missing = missing
    }
}

@MainActor
private final class FilePhone {
    let client: ClientQuicTransport
    var cancelsAfterTheFirstPart = false
    private(set) var largestFootprint: UInt64 = 0
    private let controller: HostSessionController
    private let folder: URL
    private let sender = ClientFileDropSender()
    private var last = ClientFileTransferProgress.idle
    private var frameCount = 0

    var parts: [String] {
        HostLargeFileTests.parts(in: folder)
    }

    init(features: ProtocolFeatureSet = .v1Baseline, availableBytes: UInt64? = nil) async throws {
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
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        let hello = ControlMessage.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features))
        try await client.sendFrame(WireFrame(channel: .control, payload: hello.encode()))
        while true {
            if case .welcome = try await Self.nextMessage(on: client) {
                return
            }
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

    func nextStatus() async throws -> FileTransferStatus {
        while true {
            if case let .fileTransfer(status) = try await Self.nextMessage(on: client) {
                return status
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
