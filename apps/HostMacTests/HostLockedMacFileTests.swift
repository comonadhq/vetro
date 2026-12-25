import CoreProtocol
import CryptoKit
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@Suite("Files and the clipboard of a locked Mac", .timeLimit(.minutes(1)))
@MainActor
struct HostLockedMacFileTests {
    @Test(
        "A locked Mac takes no file, and an older phone gets the reason that it knows [control:locked-mac-files]",
        arguments: [true, false]
    )
    func lockedMacTakesNoFile(isOlder: Bool) async throws {
        let phone = try await FilePhone(features: Self.features(isOlder: isOlder), isMacLocked: true)
        let offer = try Self.offer(Data("notes".utf8))
        try await FilePhone.send(.offer(offer), on: phone.client)
        #expect(try await phone.nextStatus() == .failed(offer.transferID, isOlder ? .viewOnly : .screenLocked))
        #expect(phone.parts.isEmpty)
        await phone.end()
    }

    @Test("A lock in the middle of a file stops it and leaves no part [control:locked-mac-stops-file]")
    func lockStopsTheFile() async throws {
        let phone = try await FilePhone()
        let offer = try Self.offer(Data(count: 40000))
        try await FilePhone.send(.offer(offer), on: phone.client)
        #expect(try await phone.nextStatus() == .credit(offer.transferID, creditLimit: 40000))
        #expect(phone.parts.count == 1)
        phone.powerPort.setScreenLocked(true)
        await phone.controller.handleObservedScreenLockChange(true)
        #expect(try await phone.nextStatus() == .failed(offer.transferID, .screenLocked))
        #expect(phone.parts.isEmpty)
        await phone.end()
    }

    @Test("A lock at the same moment as a part keeps its own reason [control:locked-mac-reason]", arguments: [
        FileWriteAuthority.screenLocked,
        .interactive(sessionID: UUID(uuidString: "00000000-0000-4000-8000-000000000522") ?? UUID())
    ])
    func lockKeepsItsReason(authority: FileWriteAuthority) async throws {
        let answers = Mutex<[FileTransferStatus]>([])
        let staging = LocalDownloadsStaging(downloadsDirectory: .temporaryDirectory, availableBytes: { _ in nil })
        let receiver = HostFileReceiver(staging: staging) { status, _ in answers.withLock { $0.append(status) } }
        let gate = CommitAuthorityGate()
        gate.markRevokedSynchronously(as: .screenLocked)
        gate.markRevokedSynchronously()
        let offer = try Self.offer(Data([1]))
        await receiver.receive(.offer(offer), sessionID: UUID(), authority: authority, commitGate: gate)
        #expect(answers.withLock(\.self) == [.failed(offer.transferID, .screenLocked)])
    }

    @Test("A locked Mac keeps its clipboard, for a text and for an image [control:locked-mac-clipboard]", arguments: [
        true, false
    ])
    func lockedMacKeepsItsClipboard(isOlder: Bool) async throws {
        let phone = try await FilePhone(features: Self.features(isOlder: isOlder), isMacLocked: true)
        phone.pasteboard.simulateLocalCopy("my copy")
        let request = UUID()
        try await phone.send(.clipboardPush(requestID: request, text: "a command"))
        let answer = try await phone.next { message -> ClipboardPushResult? in
            guard case let .clipboardPushResult(request, result) = message, request == request else { return nil }
            return result
        }
        #expect(answer == (isOlder ? .viewOnly : .screenLocked))
        let file = try Self.offer(Data([1]))
        let image = try ClipboardImageOffer(
            transferID: file.transferID,
            copy: nil,
            type: .png,
            width: 1,
            height: 1,
            size: file.size,
            digest: file.digest
        )
        try await FilePhone.send(.imageOffer(image), on: phone.client)
        #expect(try await phone.nextStatus() == .failed(file.transferID, isOlder ? .viewOnly : .screenLocked))
        #expect(phone.pasteboard.text == "my copy")
        await phone.end()
    }

    private static func features(isOlder: Bool) -> ProtocolFeatureSet {
        isOlder ? .v1Baseline.subtracting(.largeFiles) : .v1Baseline
    }

    private static func offer(_ data: Data) throws -> FileOffer {
        try FileOffer(
            transferID: FileTransferID(UUID()),
            name: TransferBasename("notes.txt"),
            size: FileByteCount(UInt64(data.count)),
            digest: FileSHA256Digest(Data(SHA256.hash(data: data)))
        )
    }
}
