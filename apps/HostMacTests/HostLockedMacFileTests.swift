import CoreProtocol
import CryptoKit
import Darwin
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@Suite("Files and the clipboard of a locked Mac", .timeLimit(.minutes(1)))
@MainActor
struct HostLockedMacFileTests {
    @Test("An older phone cannot replace the clipboard during Secure Input")
    func secureFieldKeepsTheMacCopy() async throws {
        let phone = try await FilePhone(features: .v1Baseline.subtracting([.macPrompts, .passwordTextFocus]))
        defer { Task { await phone.end() } }
        phone.pasteboard.simulateLocalCopy("original")
        for blocked in [true, false] {
            phone.powerPort.setSecureEventInputEnabled(blocked)
            let id = UUID()
            try await phone.send(.clipboardPush(requestID: id, text: "sample"))
            let result = try await phone.next { message -> ClipboardPushResult? in
                if case let .clipboardPushResult(reply, status) = message, reply == id { return status }
                return nil
            }
            #expect(result == (blocked ? .viewOnly : .applied))
            #expect(phone.pasteboard.text == (blocked ? "original" : "sample"))
        }
    }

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

    @Test("A file from the phone has the mark of a received file [control:host-file-quarantine]")
    func savedFileHasTheMark() async throws {
        let phone = try await FilePhone()
        let file = try SparseFile(name: "setup.pkg", bytes: 20)
        defer { file.remove() }
        #expect(await phone.send(file.url) == .saved(fileName: "setup.pkg"))
        let marks = try phone.saved("setup.pkg").resourceValues(forKeys: [.quarantinePropertiesKey])
            .quarantineProperties
        #expect(marks?[kLSQuarantineAgentNameKey as String] as? String == "Vetro")
        #expect(getxattr(phone.saved("setup.pkg").path, "com.apple.quarantine", nil, 0, 0, 0) > 0)
        await phone.end()
    }

    @Test(
        "The mark comes before the file shows, and with no mark the file does not arrive [control:host-file-mark-first]"
    )
    func markComesFirst() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vetro-mark-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let shown = Mutex<[Bool]>([])
        let saved = folder.appending(path: "notes.txt").path
        let staging = LocalDownloadsStaging(
            downloadsDirectory: folder,
            availableBytes: { _ in nil },
            markAsReceived: { _ in
                shown.withLock { $0.append(FileManager.default.fileExists(atPath: saved)) }
                return false
            }
        )
        let offer = try Self.offer(Data([1]))
        let part = try await staging.openStaging(for: offer, sessionID: UUID())
        let result = await staging.commitExclusive(
            attemptToken: UUID(),
            staging: part,
            name: offer.name,
            authorityGate: CommitAuthorityGate()
        )
        #expect(result == .storageFailed)
        #expect(shown.withLock(\.self) == [false])
        #expect(!FileManager.default.fileExists(atPath: saved) && !FileManager.default.fileExists(atPath: part.path))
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

extension HostLockedMacFileTests {
    @Test("A Mac copy during a permission prompt never leaves even before prompt notification")
    func permissionPromptPausesHostClipboardSync() async throws {
        let clock = HostManualClock()
        let phone = try await FilePhone(
            features: .v1Baseline.subtracting(.macPrompts),
            clipboardClock: clock,
            waits: HostWaits().with { $0.inputBlockLook = .seconds(60) }
        )
        defer { Task { await phone.end() } }
        let prompt = MutableMacPromptFinder(.permission)
        try await waitUntilMain { phone.controller.surfaceState.lastSentPasswordFillState != nil }
        phone.controller.macPromptFinder = prompt
        try await phone.send(.clientActivity(.foreground))
        try await phone.send(.setClipboardSync(enabled: true, generation: 1))
        await clock.waitForSleeps(1)
        phone.pasteboard.simulateLocalCopy("secret-during-prompt")
        clock.advance(by: .milliseconds(400))
        await clock.waitForSleeps(2)
        #expect(phone.controller.surfaceState.lastSentMacPrompt == nil)
        prompt.set(nil)
        phone.pasteboard.simulateLocalCopy("after-prompt")
        clock.advance(by: .milliseconds(400))
        let text = try await phone.next { message -> String? in
            if case let .clipboardFromHost(_, _, text) = message { text } else { nil }
        }
        #expect(text == "after-prompt")
    }

    @Test("A permission prompt that opens and closes mid-upload invalidates a clipboard image write")
    func permissionPromptMidUploadInvalidatesClipboardImage() async throws {
        let phone = try await FilePhone(waits: .short)
        defer { Task { await phone.end() } }
        let prompt = MutableMacPromptFinder(nil)
        phone.controller.macPromptFinder = prompt
        phone.pasteboard.simulateLocalCopy("keep")
        let data = try HostClipboardImageTests.sample("public.png")
        let first = try Self.imageOffer(data)
        try await FilePhone.send(.imageOffer(first), on: phone.client)
        guard case .credit(first.transferID, _) = try await phone.nextStatus() else {
            Issue.record("Expected credit for first image offer")
            return
        }
        prompt.set(.permission)
        try await Self.awaitPromptAndFailure(transferID: first.transferID, on: phone)
        prompt.set(nil)
        _ = try await phone.next { if case .macPrompt(nil) = $0 { true } else { nil } }
        try await FilePhone.send(
            .chunk(FileChunk(transferID: first.transferID, offset: 0, bytes: data)),
            on: phone.client
        )
        try await FilePhone.send(.complete(first.transferID), on: phone.client)
        #expect(try await phone.nextStatus() == .failed(first.transferID, .protocolViolation))
        #expect(try await phone.nextStatus() == .failed(first.transferID, .protocolViolation))
        #expect(phone.pasteboard.text == "keep")
        #expect(!phone.pasteboard.writes.joined().contains { $0.type == "public.png" })

        let next = try Self.imageOffer(data)
        try await FilePhone.send(.imageOffer(next), on: phone.client)
        guard case .credit(next.transferID, _) = try await phone.nextStatus() else {
            Issue.record("Expected credit for image upload after prompt closed")
            return
        }
        try await FilePhone.send(
            .chunk(FileChunk(transferID: next.transferID, offset: 0, bytes: data)),
            on: phone.client
        )
        try await FilePhone.send(.complete(next.transferID), on: phone.client)
        guard case .saved(next.transferID, _) = try await phone.nextStatus() else {
            Issue.record("Expected saved image upload after prompt closed")
            return
        }
        #expect(phone.pasteboard.writes.joined().contains { $0.type == "public.png" })

        let ordinary = try SparseFile(name: "after-prompt.txt", bytes: 16)
        defer { ordinary.remove() }
        #expect(await phone.send(ordinary.url) == .saved(fileName: "after-prompt.txt"))
    }

    @Test("A handoff generation bump during image commit blocks the write even after the prompt closes")
    func handoffGenerationDuringCommitBlocksWrite() async throws {
        @MainActor final class Box {
            var generation: UInt64 = 1
            var wrote = false
        }
        let box = Box()
        let staging = ClipboardImageStaging { generation, _ in
            guard generation == box.generation else { return false }
            box.wrote = true
            return true
        }
        let data = try HostClipboardImageTests.sample("public.png")
        let offer = try Self.imageOffer(data)
        let file = try offer.fileOffer()
        await staging.expect(offer, handoffGeneration: box.generation)
        let url = try await staging.openStaging(for: file, sessionID: UUID())
        try await staging.append(data, to: url)
        box.generation &+= 1
        let result = await staging.commitExclusive(
            attemptToken: UUID(),
            staging: url,
            name: file.name,
            authorityGate: CommitAuthorityGate()
        )
        #expect(result == .storageFailed)
        #expect(!box.wrote)
    }

    private static func imageOffer(_ data: Data) throws -> ClipboardImageOffer {
        let file = try offer(data)
        return try ClipboardImageOffer(
            transferID: file.transferID,
            copy: nil,
            type: .png,
            width: 40,
            height: 30,
            size: file.size,
            digest: file.digest
        )
    }

    private static func awaitPromptAndFailure(transferID: FileTransferID, on phone: FilePhone) async throws {
        var sawPrompt = false
        var sawFailure = false
        while !(sawPrompt && sawFailure) {
            let event = try await phone.next { message -> String? in
                switch message {
                case .macPrompt(.permission): "prompt"
                case .fileTransfer(.failed(transferID, .viewOnly)): "failed"
                default: nil
                }
            }
            if event == "prompt" { sawPrompt = true }
            if event == "failed" { sawFailure = true }
        }
    }
}

private final class MutableMacPromptFinder: MacPromptFinding {
    private let state: Mutex<(window: Int, prompt: MacPrompt?)>

    init(_ prompt: MacPrompt?) {
        state = Mutex((window: 1, prompt: prompt))
    }

    func set(_ prompt: MacPrompt?) {
        state.withLock { $0 = ($0.window + 1, prompt) }
    }

    func openPrompt() -> OpenMacPrompt? {
        state.withLock { current in current.prompt.map { OpenMacPrompt(prompt: $0, window: current.window) } }
    }
}
