import CoreProtocol
import CryptoKit
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

@MainActor
final class MacMarks {
    var value = FileTransferID(UUID())
    var sleeps = 0
}

@MainActor
struct ClipboardMac {
    let harness: BiometricUnlockTestHarness
    let pasteboard: FakeHostPasteboard
    let clock: HostManualClock
    let marks = MacMarks()

    static func start(
        syncs: Bool = false,
        convertPicture: @escaping ClipboardPictureConversion = ClipboardPicture.convert
    ) async throws -> Self {
        let pasteboard = FakeHostPasteboard()
        let clock = HostManualClock()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            productivityServices: HostProductivityServices(
                pasteboard: pasteboard,
                clipboardPollInterval: .seconds(1),
                clipboardClock: clock,
                convertPicture: convertPicture
            )
        )
        _ = try await harness.awaitNextSurfaceOutcome()
        try await showFirstPicture(on: harness.controller)
        let mac = Self(harness: harness, pasteboard: pasteboard, clock: clock)
        if syncs {
            try await harness.send(.clientActivity(.foreground))
            try await mac.startSync(generation: 5)
        }
        return mac
    }

    func startSync(generation: UInt64) async throws {
        marks.sleeps += 1
        try await harness.send(.setClipboardSync(enabled: true, generation: generation))
        await clock.waitForSleeps(marks.sleeps)
    }

    func poll() async {
        marks.sleeps += 1
        clock.advance(by: .seconds(1))
        await clock.waitForSleeps(marks.sleeps)
    }

    func copy(_ item: [ClipboardRepresentation]) async {
        pasteboard.simulateLocalCopy(item)
        await poll()
    }

    func copyText(_ text: String) async {
        await copy([ClipboardRepresentation(type: ClipboardTypes.text, data: Data(text.utf8))])
    }

    func firstCopy() async throws -> String {
        try await harness.awaitMessage { message in
            switch message {
            case let .clipboardFromHost(_, _, text): text
            case .clipboard(.notice): "a notice"
            default: nil
            }
        }
    }

    func push(_ data: Data, type: ClipboardImageType, width: UInt32 = 40) async throws -> FileTransferStatus {
        let id = FileTransferID(UUID())
        marks.value = id
        try await send(.imageOffer(ClipboardImageOffer(
            transferID: id,
            copy: nil,
            type: type,
            width: width,
            height: 30,
            size: FileByteCount(UInt64(data.count)),
            digest: FileSHA256Digest(Data(SHA256.hash(data: data)))
        )))
        let first = try await nextStatus()
        guard case .credit(id, _) = first else {
            return first
        }
        try await send(.chunk(FileChunk(transferID: id, offset: 0, bytes: data)))
        try await send(.complete(id))
        return try await nextStatus()
    }

    func receiveImage() async throws -> (offer: ClipboardImageOffer, data: Data) {
        let offer = try await nextOffer()
        var data = Data()
        while true {
            try await harness.send(.clipboard(.imageStatus(.credit(
                offer.transferID,
                creditLimit: min(offer.size.value, UInt64(data.count + FileChunk.maxBytes))
            ))))
            switch try await nextBulk() {
            case let .chunk(chunk): data.append(chunk.bytes)
            case .complete: return (offer, data)
            default: throw ProtocolError.truncatedFrame
            }
            if data.count == Int(offer.size.value) {
                #expect(try await nextBulk() == .complete(offer.transferID))
                return (offer, data)
            }
        }
    }

    func nextOffer() async throws -> ClipboardImageOffer {
        guard case let .imageOffer(offer) = try await nextBulk() else {
            throw ProtocolError.truncatedFrame
        }
        return offer
    }

    func nextBulk() async throws -> BulkFrame {
        while true {
            let frame = try await harness.client.receiveFrame()
            if frame.channel == .bulk {
                return try BulkFrame.decode(frame.payload)
            }
        }
    }

    func nextNotice() async throws -> ClipboardNotice {
        try await harness.awaitMessage { message in
            if case let .clipboard(.notice(_, notice)) = message { notice } else { nil }
        }
    }

    private func nextStatus() async throws -> FileTransferStatus {
        try await harness.awaitMessage { message in
            if case let .fileTransfer(status) = message { status } else { nil }
        }
    }

    private func send(_ frame: BulkFrame) async throws {
        try await harness.client.sendFrame(WireFrame(channel: .bulk, payload: frame.encode()))
    }
}
