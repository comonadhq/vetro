import CoreProtocol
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

    @Test(
        "A large file goes from the phone to Downloads, and the memory stays flat [control:large-file-memory]",
        .enabled(if: FullRun.isOn)
    )
    func largeFileArrives() async throws {
        let file = try SparseFile(bytes: Self.largeBytes)
        defer { file.remove() }
        let phone = try await FilePhone()
        let before = ProcessMemory.footprintBytes
        #expect(await phone.send(file.url) == .saved(fileName: "holiday.mov"))
        let saved = try phone.saved("holiday.mov").resourceValues(forKeys: [.fileSizeKey]).fileSize
        #expect(saved == Int(Self.largeBytes))
        #expect(phone.largestFootprint < before + Self.largeBytes / 4)
        #expect(phone.parts.isEmpty)
        await phone.end()
    }

    @Test("The Mac keeps no part of a file in its memory while the file arrives [control:host-file-parts-memory]")
    func partsLeaveTheMemory() async throws {
        let offer = try Self.offer(bytes: 128 * 1024 * 1024)
        // Another test can take memory of the same process at the same time, so one low look is sufficient.
        var growth = offer.size.value
        for _ in 0 ..< 3 where growth >= offer.size.value / 2 {
            growth = try await memoryGrowth(whileReceiving: offer, in: Self.folder())
        }
        #expect(growth < offer.size.value / 2)
    }

    @Test("Cancel in the middle of a large file leaves no part on the Mac [control:large-file-cancel]")
    func cancelLeavesNothing() async throws {
        let file = try SparseFile(bytes: 32 * 1024 * 1024)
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

    @Test("The start of the Mac app removes a part that a crash left [control:host-file-leftover-start]")
    func startRemovesTheOldPart() async throws {
        let suiteName = "remote-setup-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { removePrivateTestDefaults(defaults, suiteName: suiteName) }
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let hidden = folder.appending(path: ".vetro-staging")
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        try Data([1]).write(to: hidden.appending(path: "\(UUID().uuidString)-\(UUID().uuidString).part"))
        defaults.set(true, forKey: OpenPartNote.key)
        let backend = StubIdentityKeychainBackend()
        _ = HostAppBootstrap.makeInitialController(
            environment: [:],
            liveDefaults: defaults,
            identityStore: HostIdentityStore(backend: backend),
            tailnetStateKeyStore: HostTailnetStateKeyStore(backend: backend),
            peerStore: InMemoryPeerStore(),
            revokeMarkStore: InMemoryRevokeMarkStore(),
            cloudflareConfigStore: HostCloudflareConfigStore(backend: backend),
            downloadsDirectory: folder
        )
        try await waitUntilMain(timeout: .seconds(20)) { Self.parts(in: folder).isEmpty }
    }

    @Test("The note about a part stays when the disk is away [control:host-file-leftover-disk]")
    func noteStaysWithoutTheDisk() async throws {
        let suiteName = "remote-setup-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { removePrivateTestDefaults(defaults, suiteName: suiteName) }
        let folder = try Self.folder()
        let staging = LocalDownloadsStaging(
            downloadsDirectory: folder,
            availableBytes: { _ in nil },
            openPart: OpenPartNote(defaults: defaults)
        )
        let part = try await staging.openStaging(for: Self.offer(bytes: 5), sessionID: UUID())
        let away = folder.deletingLastPathComponent().appending(path: "vetro-away-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: folder, to: away)
        await staging.discard(staging: part)
        await staging.removeLeftoversOfACrash()
        #expect(defaults.bool(forKey: OpenPartNote.key))
        try FileManager.default.moveItem(at: away, to: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        await staging.removeLeftoversOfACrash()
        #expect(Self.parts(in: folder).isEmpty)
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

@concurrent
private func memoryGrowth(
    whileReceiving offer: FileOffer,
    in folder: URL
) async throws -> UInt64 {
    defer { try? FileManager.default.removeItem(at: folder) }
    let staging = LocalDownloadsStaging(downloadsDirectory: folder, availableBytes: { _ in nil })
    let receiver = HostFileReceiver(staging: staging) { _, _ in }
    let session = UUID()
    let before = heapBytes()
    await receiver.receive(.offer(offer), sessionID: session, authority: .interactive(sessionID: session))
    for offset in stride(from: 0, to: offer.size.value, by: FileChunk.maxBytes) {
        let bytes = Data(repeating: 7, count: FileChunk.maxBytes)
        let part = try FileChunk(transferID: offer.transferID, offset: offset, bytes: bytes)
        await receiver.receive(.chunk(part), sessionID: session, authority: .interactive(sessionID: session))
    }
    let after = heapBytes()
    let name = "\(session.uuidString)-\(offer.transferID.rawValue.uuidString).part"
    let onDisk = try FileManager.default.attributesOfItem(atPath: folder.path + "/.vetro-staging/" + name)[.size]
    #expect(onDisk as? UInt64 == offer.size.value)
    await receiver.cancelTransfer(sessionID: session, failure: .cancelledByClient, notifyClient: false)
    return max(after, before) - before
}

private func heapBytes() -> UInt64 {
    var statistics = malloc_statistics_t()
    malloc_zone_statistics(nil, &statistics)
    return UInt64(statistics.size_in_use)
}
