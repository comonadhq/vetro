import CoreProtocol
import CryptoKit
import Foundation
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@Suite("Client Clipboard Images", .timeLimit(.minutes(1)))
@MainActor
struct ClientClipboardImageTests {
    @Test("Paste to Mac sends the copied image with its shape and checksum [control:client-image-push]")
    func pushSendsTheImage() async throws {
        let phone = try await PhotoPhone.start()
        let data = try Self.picture(width: 200, height: 100)
        phone.pasteboard.image = (.png, data)
        await phone.store.pushClipboardToHost()
        #expect(phone.store.clipboardPushStatus == .applied)
        let offer = try #require(await phone.mac.images.first)
        #expect(offer.type == .png && offer.copy == nil)
        #expect(offer.width == 200 && offer.height == 100)
        #expect(await phone.mac.files.first?.data == data)
        #expect(await phone.mac.files.first?.isComplete == true)
        #expect(phone.pasteboard.readCount == 0)
        await phone.end()
    }

    @Test("An image over the limit names the limit and can go as a file [control:client-image-large]")
    func largeImageGoesAsAFile() async throws {
        let phone = try await PhotoPhone.start()
        var data = try Self.picture(width: 20, height: 10)
        data.append(Data(count: Int(ClipboardImageLimits.maxBytes)))
        phone.pasteboard.image = (.png, data)
        await phone.store.pushClipboardToHost()
        let text = phone.store.clipboardPushStatus.noticeText.map { String(localized: $0) }
        #expect(text == "The clipboard takes images up to 16 MB and 50 megapixels. Send this image as a file.")
        #expect(await phone.mac.files.isEmpty)
        #expect(phone.store.offersClipboardImageAsFile)

        await phone.store.sendLargeClipboardImageAsFile()
        #expect(phone.store.clipboardPushStatus == .idle)
        #expect(await phone.mac.files.map(\.name) == ["copied.png"])
        #expect(await phone.mac.files.first?.data.count == data.count)
        #expect(await phone.mac.images.isEmpty)
        await phone.end()
    }

    @Test("A copied text over 32 KB stays on the phone, and a message says why [control:client-text-too-long]")
    func longTextStaysOnThePhone() async throws {
        let phone = try await PhotoPhone.start()
        let fullText = String(repeating: "\u{E9}", count: ControlMessage.maxClipboardBytes / 2)

        phone.pasteboard.setLocalValueForTest(fullText + "x")
        await phone.store.pushClipboardToHost()
        let message = phone.store.clipboardPushStatus.noticeText.map { String(localized: $0) }
        #expect(message == "The copied text is too long. Copy a shorter part, then try again.")
        #expect(await phone.sentTexts().isEmpty)

        phone.pasteboard.setLocalValueForTest(fullText)
        await phone.store.pushClipboardToHost()
        #expect(await phone.sentTexts() == [fullText])
        await phone.end()
    }

    @Test("A newer text deletes the copy of an image over the limit")
    func newerTextDeletesTheLargeImage() async throws {
        let phone = try await PhotoPhone.start()
        var data = try Self.picture(width: 20, height: 10)
        data.append(Data(count: Int(ClipboardImageLimits.maxBytes)))
        phone.pasteboard.image = (.png, data)
        await phone.store.pushClipboardToHost()
        #expect(FileManager.default.fileExists(atPath: phone.store.clipboardFolder.path))
        phone.pasteboard.image = nil
        phone.pasteboard.setLocalValueForTest("newer text")
        await phone.store.pushClipboardToHost()
        #expect(!FileManager.default.fileExists(atPath: phone.store.clipboardFolder.path))
        await phone.end()
    }

    @Test("A Mac prompt cancels an active clipboard image upload so it never applies later")
    func macPromptCancelsActiveImageUpload() async throws {
        let phone = try await PhotoPhone.start(grantsCredit: false)
        let data = try Self.picture(width: 80, height: 40)
        phone.pasteboard.image = (.png, data)
        let upload = Task { await phone.store.pushClipboardToHost() }
        try await waitForClientCondition { await phone.mac.images.count == 1 }
        phone.store.handleIncomingMacPrompt(.permission)
        await upload.value
        try await waitForClientCondition { await phone.mac.cancelled == 1 }
        #expect(phone.store.clipboardPushStatus == .idle)
        #expect(await phone.mac.files.first?.isComplete != true)
        phone.store.handleIncomingMacPrompt(nil)
        #expect(phone.store.clipboardPushStatus == .idle)
        await phone.end()
    }

    @Test("A prompt opening and closing during image copy cancels the upload")
    func promptDuringImageCopyCancelsUpload() async throws {
        let phone = try await PhotoPhone.start()
        phone.pasteboard.image = try (.png, Self.picture(width: 40, height: 20))
        phone.pasteboard.duringCopy = {
            phone.store.handleIncomingMacPrompt(.permission)
            phone.store.handleIncomingMacPrompt(nil)
        }
        await phone.store.pushClipboardToHost()
        #expect(phone.store.clipboardPushStatus == .idle)
        #expect(await phone.mac.images.isEmpty)
        #expect(await phone.mac.files.isEmpty)
        await phone.end()
    }

    @Test("An older Mac and wrong data send nothing and give a message", arguments: [true, false])
    func nothingIsSent(isOldMac: Bool) async throws {
        let phone = try await PhotoPhone.start(
            features: isOldMac ? .v1Baseline.subtracting(.clipboardImages) : .v1Baseline
        )
        phone.pasteboard.image = try (.png, isOldMac ? Self.picture(width: 2, height: 2) : Data("text".utf8))
        await phone.store.pushClipboardToHost()
        #expect(phone.store.clipboardPushStatus == (isOldMac ? .macTooOld : .empty))
        #expect(await phone.mac.files.isEmpty)
        await phone.end()
    }

    @Test("An image from the Mac is ready to paste on the phone [control:client-image-receive]")
    func macImageArrives() async throws {
        let phone = try await PhotoPhone.start()
        await phone.store.setClipboardSyncEnabled(true)
        let data = try Self.picture(width: 300, height: 200)
        try await phone.receive(data, copy: phone.nextCopy(revision: 4), width: 300, height: 200)
        try await waitForClientCondition { phone.pasteboard.writtenImages.count == 1 }
        #expect(phone.pasteboard.writtenImages.first?.type == .png)
        #expect(phone.pasteboard.writtenImages.first?.data == data)
        #expect(phone.store.productivity.lastAppliedHostClipboardRevision == 4)
        await phone.end()
    }

    @Test("A wrong checksum, a wrong shape and an old copy write nothing [control:client-image-refused]", arguments: [
        "checksum", "shape", "old", "sync off"
    ])
    func wrongImageIsRefused(fault: String) async throws {
        let phone = try await PhotoPhone.start()
        await phone.store.setClipboardSyncEnabled(true)
        let copy = try phone.nextCopy(revision: 4)
        if fault == "old" {
            phone.store.productivity.lastAppliedHostClipboardRevision = 4
        }
        if fault == "sync off" {
            await phone.store.setClipboardSyncEnabled(false)
        }
        let data = try Self.picture(width: 30, height: 20)
        try await phone.receive(
            data,
            copy: copy,
            width: fault == "shape" ? 31 : 30,
            height: 20,
            digest: fault == "checksum" ? Data(repeating: 1, count: 32) : nil
        )
        try await waitUntilEarlierFramesHandled(on: phone.transport, pingTimestamp: 5)
        #expect(phone.pasteboard.writtenImages.isEmpty)
        let gaveCredit = await phone.transport.sentControlMessages.contains { message in
            if case .clipboard(.imageStatus(.credit)) = message { true } else { false }
        }
        #expect(gaveCredit == ["checksum", "shape"].contains(fault))
        await phone.end()
    }

    @Test("A copy on the Mac that is too large gives a message [control:client-clipboard-notice]")
    func noticeShows() async throws {
        let phone = try await PhotoPhone.start()
        await phone.store.setClipboardSyncEnabled(true)
        let texts: [(ClipboardNotice, String)] = [
            (.textTooLarge, "The text on the Mac clipboard is larger than 32 KB. Copy a shorter part on the Mac."),
            (
                .imageTooLarge,
                "The image on the Mac clipboard is over 16 MB or 50 megapixels. Copy a smaller image on the Mac."
            ),
            (
                .accessDenied,
                "macOS does not let Vetro read the clipboard. "
                    + "Allow Vetro in System Settings on the Mac, in Paste from Other Apps."
            )
        ]
        #expect(texts.map(\.0) == ClipboardNotice.allCases)
        for (revision, row) in texts.enumerated() {
            try await phone.send(.clipboard(.notice(phone.nextCopy(revision: UInt64(revision + 1)), row.0)))
            try await waitForClientCondition {
                phone.store.productivity.hostClipboardNotice.map { String(localized: $0) } == row.1
            }
        }
        phone.store.dismissHostClipboardNotice()
        #expect(phone.store.productivity.hostClipboardNotice == nil)
        await phone.end()
    }

    @Test("App Lock or a newer copy on the phone stops an image on its way [control:client-image-late]", arguments: [
        "lock", "newer copy", "nothing"
    ])
    func lateImageIsDropped(reason: String) async throws {
        let lock = FaceIDLockController(
            authPort: AvailableBiometricAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        #expect(lock.enableLock())
        let phone = try await PhotoPhone.start(lock: lock)
        await phone.store.setClipboardSyncEnabled(true)
        let data = try Self.picture(width: 300, height: 200)
        let frames = try phone.frames(data, copy: phone.nextCopy(revision: 4), width: 300, height: 200)
        try await phone.receive(frames[0])
        try await waitUntilEarlierFramesHandled(on: phone.transport, pingTimestamp: 5)
        switch reason {
        case "lock": await phone.store.applyScenePhaseChangeSynchronously(.background)?.value
        case "newer copy": phone.pasteboard.changeCount += 1
        default: break
        }
        for frame in frames.dropFirst() {
            try await phone.receive(frame)
        }
        try await waitUntilEarlierFramesHandled(on: phone.transport, pingTimestamp: 6)
        #expect(phone.pasteboard.writtenImages.count == (reason == "nothing" ? 1 : 0))
        await phone.end()
    }

    @Test("Photos and a clipboard image never share the way to the Mac [control:client-image-alone]")
    func oneTransferAtATime() async throws {
        let phone = try await PhotoPhone.start()
        phone.pasteboard.image = try (.png, Self.picture(width: 20, height: 10))
        phone.pasteboard.duringCopy = {
            #expect(phone.store.block(of: .sendFile) == .imageIsOnItsWay)
            await phone.store.sendPhotos([SamplePhoto("P1", files: ["P1.HEIC": Data([1])])])
        }
        await phone.store.pushClipboardToHost()
        #expect(phone.store.productivity.photos.rows.isEmpty)
        #expect(phone.store.clipboardPushStatus == .applied)
        phone.pasteboard.duringCopy = nil

        let photo = SamplePhoto("P2", files: ["P2.HEIC": Data([1])])
        photo.beforeCopy = { _ in
            await phone.store.pushClipboardToHost()
            #expect(phone.store.clipboardPushStatus == .busy)
        }
        await phone.store.sendPhotos([photo])
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.saved])
        #expect(await phone.mac.images.count == 1)
        await phone.end()
    }

    @Test("A second tap never sends an older copy last [control:client-image-second-tap]", arguments: [true, false])
    func secondTapDuringAnImage(isNewCopy: Bool) async throws {
        let phone = try await PhotoPhone.start()
        phone.pasteboard.image = try (.png, Self.picture(width: 20, height: 10))
        phone.pasteboard.duringCopy = {
            if isNewCopy {
                phone.pasteboard.image = nil
                phone.pasteboard.setLocalValueForTest("newer text")
                phone.pasteboard.changeCount += 1
            }
            await phone.store.pushClipboardToHost()
        }
        await phone.store.pushClipboardToHost()
        #expect(phone.store.clipboardPushStatus == (isNewCopy ? .busy : .applied))
        #expect(await phone.mac.images.count == 1)
        #expect(phone.pasteboard.readCount == 0)
        await phone.end()
    }

    @Test("View-Only that comes during the copy says why")
    func viewOnlyDuringTheCopy() async throws {
        let phone = try await PhotoPhone.start()
        phone.pasteboard.image = try (.png, Self.picture(width: 20, height: 10))
        phone.pasteboard.duringCopy = {
            try await phone.send(.setInputEnabled(false))
            try await waitForClientCondition { !phone.store.isEffectiveInputEnabled }
        }
        await phone.store.pushClipboardToHost()
        #expect(phone.store.clipboardPushStatus == .blockedViewOnly)
        #expect(await phone.mac.files.isEmpty)
        await phone.end()
    }

    private static func picture(width: Int, height: Int) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            for index in 0 ..< 40 {
                UIColor(hue: CGFloat(index) / 40, saturation: 1, brightness: 1, alpha: 1).setFill()
                context.fill(CGRect(x: index * 7 % width, y: index * 5 % height, width: 9, height: 9))
            }
        }
    }
}

private extension PhotoPhone {
    func sentTexts() async -> [String] {
        await transport.sentControlMessages.compactMap { message in
            if case let .clipboardPush(_, text) = message { text } else { nil }
        }
    }

    func nextCopy(revision: UInt64) throws -> ClipboardRevision {
        try ClipboardRevision(generation: store.productivity.activeClipboardSyncGeneration, revision: revision)
    }

    func send(_ message: ControlMessage) async throws {
        try await transport.enqueueInbound(WireFrame(channel: .control, payload: message.encode()))
    }

    func receive(_ frame: BulkFrame) async throws {
        try await transport.enqueueInbound(WireFrame(channel: .bulk, payload: frame.encode()))
    }

    func receive(
        _ data: Data,
        copy: ClipboardRevision,
        width: UInt32,
        height: UInt32,
        digest: Data? = nil
    ) async throws {
        for frame in try frames(data, copy: copy, width: width, height: height, digest: digest) {
            try await receive(frame)
        }
    }

    func frames(
        _ data: Data,
        copy: ClipboardRevision,
        width: UInt32,
        height: UInt32,
        digest: Data? = nil
    ) throws -> [BulkFrame] {
        let id = FileTransferID(UUID())
        var frames = try [BulkFrame.imageOffer(ClipboardImageOffer(
            transferID: id,
            copy: copy,
            type: .png,
            width: width,
            height: height,
            size: FileByteCount(UInt64(data.count)),
            digest: FileSHA256Digest(digest ?? Data(SHA256.hash(data: data)))
        ))]
        for offset in stride(from: 0, to: data.count, by: FileChunk.maxBytes) {
            let bytes = Data(data[offset ..< min(data.count, offset + FileChunk.maxBytes)])
            try frames.append(.chunk(FileChunk(transferID: id, offset: UInt64(offset), bytes: bytes)))
        }
        return frames + [.complete(id)]
    }
}
