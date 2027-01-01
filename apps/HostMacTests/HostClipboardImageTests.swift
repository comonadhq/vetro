import AppKit
import CoreProtocol
import CryptoKit
import Foundation
import ImageIO
import Synchronization
import Testing
@testable import NetworkAdapters
@testable import VetroHost

@Suite("Host Clipboard Images", .timeLimit(.minutes(1)))
@MainActor
struct HostClipboardImageTests {
    @Test("The Mac selects text, a picture or nothing from the types of a copy [control:clipboard-choice]", arguments: [
        (["public.utf8-plain-text", "public.html", "public.tiff"], HostClipboardChoice.text),
        (["public.url", "public.utf8-plain-text", "public.png", "public.tiff"], .image(.png)),
        (["public.heic", "public.tiff"], .image(.heic)),
        (["public.tiff"], .tiff),
        (["public.file-url", "public.jpeg", "public.utf8-plain-text"], .image(.jpeg)),
        (["public.file-url", "com.apple.icns", "public.tiff", "public.utf8-plain-text"], .text),
        (["public.file-url", "public.tiff"], .nothing),
        (["public.utf8-plain-text", "public.url", "public.file-url", "public.tiff"], .text),
        (["com.adobe.pdf"], .nothing),
        ([], .nothing)
    ])
    func choosesFromTheTypes(types: [String], choice: HostClipboardChoice) {
        #expect(HostClipboardChoice(itemTypes: [types], sendsImages: true) == choice)
        let old = HostClipboardChoice(itemTypes: [types], sendsImages: false)
        #expect(old == (types.contains("public.utf8-plain-text") ? .text : .nothing))
    }

    @Test("A copy with a private mark or from another device never leaves the Mac [control:clipboard-private]")
    func privateCopiesStay() {
        for mark in ClipboardTypes.privateMarks.union([ClipboardTypes.remoteCopy]) {
            let items = [["public.utf8-plain-text", "public.png"], [mark]]
            #expect(HostClipboardChoice(itemTypes: items, sendsImages: true) == .nothing)
            #expect(HostClipboardChoice(itemTypes: items, sendsImages: false) == .nothing)
        }
        #expect(ClipboardTypes.privateMarks.count == 8)
    }

    @Test("A picture keeps its bytes, a TIFF becomes a PNG, and other data is refused [control:clipboard-picture]")
    func picturesKeepTheirBytes() throws {
        for type in ClipboardImageType.allCases {
            let data = try Self.sample(type.identifier)
            let picture = try ClipboardPicture(data: data, expected: type)
            #expect(picture == ClipboardPicture(type: type, data: data, width: 40, height: 30))
            let types = try #require(picture.representations()).map(\.type)
            #expect(types == (type == .png ? ["public.png"] : ["public.png", type.identifier]))
        }
        #expect(try ClipboardPicture(data: Self.sample(ClipboardTypes.tiff), expected: nil).type == .png)
        #expect(throws: ClipboardPictureError.notAnImage) {
            try ClipboardPicture(data: Data("not a picture".utf8), expected: nil)
        }
        for (type, expected) in [("public.jpeg", ClipboardImageType.png), ("com.compuserve.gif", nil)] {
            #expect(throws: ClipboardPictureError.notAnImage) {
                try ClipboardPicture(data: Self.sample(type), expected: expected)
            }
        }
        #expect(throws: ClipboardPictureError.tooLarge) {
            let large = try Self.sample("public.png") + Data(count: Int(ClipboardImageLimits.maxBytes))
            return try ClipboardPicture(data: large, expected: .png)
        }
        #expect(throws: ClipboardPictureError.tooLarge) {
            try ClipboardPicture(data: Self.pictureWithTooManyPixels(), expected: .png)
        }
    }

    @Test("A photo that the phone took upright is upright in each Mac app")
    func turnedPhotoIsUpright() throws {
        let photo = try ClipboardPicture(data: Self.sample("public.jpeg", orientation: 6), expected: .jpeg)
        #expect(photo.width == 40 && photo.height == 30)
        let png = try #require(photo.representations()?.first)
        let upright = try ClipboardPicture(data: png.data, expected: .png)
        #expect(upright.width == 30 && upright.height == 40)
    }

    @Test("The text of each copied item goes to the phone, not only the first one")
    func textOfAllItems() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        #expect(board.writeObjects(["One" as NSString, "Two" as NSString]))
        let data = try #require(await SystemHostPasteboard(pasteboard: board).read(ClipboardTypes.text))
        #expect(String(bytes: data, encoding: .utf8) == "One\nTwo")
    }

    @Test("An image from the phone is ready to paste on the Mac [control:host-clipboard-image-push]")
    func phoneImageArrives() async throws {
        let mac = try await ClipboardMac.start(syncs: true)
        defer { Task { await mac.harness.stop() } }
        let data = try Self.sample("public.heic")
        #expect(try await mac.push(data, type: .heic) == .saved(mac.marks.value, savedName: "image.heic"))
        #expect(mac.pasteboard.writes.first?.map(\.type) == ["public.png", "public.heic"])
        #expect(mac.pasteboard.writes.first?.last?.data == data)
        await mac.poll()
        #expect(mac.pasteboard.reads.isEmpty)
    }

    @Test("In View-Only or with wrong data, the Mac clipboard stays [control:host-clipboard-image-refused]")
    func refusedImageChangesNothing() async throws {
        let mac = try await ClipboardMac.start()
        defer { Task { await mac.harness.stop() } }
        let text = Data("this is no picture".utf8)
        #expect(try await mac.push(text, type: .png) == .failed(mac.marks.value, .storage))
        let picture = try Self.sample("public.png")
        #expect(try await mac.push(picture, type: .png, width: 41) == .failed(mac.marks.value, .storage))
        await mac.harness.controller.setViewOnly(true)
        #expect(try await mac.push(picture, type: .png) == .failed(mac.marks.value, .viewOnly))
        #expect(mac.pasteboard.writes.isEmpty)
    }

    @Test("The Mac keeps only the bytes that the offer of an image names [control:clipboard-staging]")
    func stagingObeysTheOffer() async throws {
        let staging = ClipboardImageStaging { _, _ in true }
        let offer = try Self.offer(bytes: 4)
        let file = try offer.fileOffer()
        let session = UUID()
        await #expect(throws: DownloadsStagingError.stagingDirectoryUnavailable) {
            try await staging.openStaging(for: file, sessionID: session)
        }
        let id = offer.transferID
        for other in try [Self.offer(bytes: 5, id: id), Self.offer(bytes: 4, mark: 2, id: id)] {
            await staging.expect(offer)
            await #expect(throws: DownloadsStagingError.stagingDirectoryUnavailable) {
                try await staging.openStaging(for: other.fileOffer(), sessionID: session)
            }
        }
        await staging.expect(offer)
        let place = try await staging.openStaging(for: file, sessionID: session)
        try await staging.append(Data(count: 4), to: place)
        await #expect(throws: DownloadsStagingError.writeFailed(EFBIG)) {
            try await staging.append(Data(count: 1), to: place)
        }
        await staging.discard(staging: place)
        await #expect(throws: DownloadsStagingError.self) { try await staging.append(Data(count: 1), to: place) }
    }

    @Test("A file with the number of an image never reaches the clipboard [control:clipboard-own-receiver]")
    func fileNeverReachesTheClipboard() async throws {
        let mac = try await ClipboardMac.start()
        defer { Task { await mac.harness.stop() } }
        let controller = mac.harness.controller
        let host = try #require(controller.sessionArbiter)
        let offer = try Self.offer(bytes: 4)
        let (images, _) = await controller.receiver(for: .imageOffer(offer), on: host)
        let (files, _) = try await controller.receiver(for: .offer(offer.fileOffer()), on: host)
        #expect(images !== files)
        let (next, _) = await controller.receiver(for: .complete(offer.transferID), on: host)
        #expect(next === images)
        let (other, _) = await controller.receiver(for: .complete(FileTransferID(UUID())), on: host)
        #expect(other === files)
    }

    @Test("A picture that a person copies on the Mac goes to the phone [control:host-clipboard-image-copy]")
    func macImageGoesToThePhone() async throws {
        let mac = try await ClipboardMac.start(syncs: true)
        defer { Task { await mac.harness.stop() } }
        let data = try Self.sample("public.png", width: 200, height: 300, isNoise: true)
        #expect(data.count > FileChunk.maxBytes)
        await mac.copy([ClipboardRepresentation(type: "public.png", data: data)])

        let received = try await mac.receiveImage()
        #expect(received.data == data)
        #expect(received.offer.type == .png)
        #expect(received.offer.width == 200 && received.offer.height == 300)
        #expect(received.offer.digest.bytes == Data(SHA256.hash(data: data)))
        #expect(received.offer.copy?.generation == 5)
    }

    @Test("A newer copy stops the image that is on its way [control:host-clipboard-image-newest]")
    func newerCopyWins() async throws {
        let mac = try await ClipboardMac.start(syncs: true)
        defer { Task { await mac.harness.stop() } }
        let data = try Self.sample("public.png", width: 200, height: 300, isNoise: true)
        await mac.copy([ClipboardRepresentation(type: "public.png", data: data)])
        let offer = try await mac.nextOffer()
        await mac.copy([ClipboardRepresentation(type: ClipboardTypes.text, data: Data("newer".utf8))])
        var isCancelled = false
        var text: String?
        while !isCancelled || text == nil {
            let frame = try await mac.harness.client.receiveFrame()
            if frame.channel == .bulk {
                #expect(try BulkFrame.decode(frame.payload) == .cancel(offer.transferID, .cancelledByClient))
                isCancelled = true
            } else if case let .clipboardFromHost(_, _, newer) = try ControlMessage.decode(frame.payload) {
                text = newer
            }
        }
        #expect(text == "newer")
    }

    @Test("A copy from the phone stops the older image of the Mac [control:host-clipboard-image-push-wins]")
    func phoneCopyWins() async throws {
        let mac = try await ClipboardMac.start(syncs: true)
        defer { Task { await mac.harness.stop() } }
        let data = try Self.sample("public.png", width: 200, height: 300, isNoise: true)
        await mac.copy([ClipboardRepresentation(type: "public.png", data: data)])
        let offer = try await mac.nextOffer()
        try await mac.harness.send(.clipboardPush(requestID: UUID(), text: "from the phone"))
        #expect(try await mac.nextBulk() == .cancel(offer.transferID, .cancelledByClient))
        #expect(mac.pasteboard.text == "from the phone")
    }

    @Test("A private mark that comes during the read stops the copy [control:host-clipboard-late-mark]")
    func lateMarkStopsTheCopy() async throws {
        let mac = try await ClipboardMac.start(syncs: true)
        defer { Task { await mac.harness.stop() } }
        func copyWithALateMark(_ type: String, _ data: Data) async throws {
            mac.pasteboard.beforeRead = {
                mac.pasteboard.beforeRead = nil
                mac.pasteboard.addType("org.nspasteboard.ConcealedType")
            }
            await mac.copy([ClipboardRepresentation(type: type, data: data)])
            try await waitUntilMain(timeout: .seconds(20)) { mac.pasteboard.beforeRead == nil }
        }
        try await copyWithALateMark("public.png", Self.sample("public.png"))
        try await mac.copy([ClipboardRepresentation(type: "public.jpeg", data: Self.sample("public.jpeg"))])
        #expect(try await mac.receiveImage().offer.type == .jpeg)
        try await copyWithALateMark(ClipboardTypes.text, Data("secret".utf8))
        await mac.copyText("open")
        #expect(try await mac.firstCopy() == "open")
        #expect(mac.pasteboard.reads.count == 4)
    }

    @Test("A private copy sends nothing, and the Mac does not read it [control:host-clipboard-private]")
    func privateCopySendsNothing() async throws {
        let mac = try await ClipboardMac.start(syncs: true)
        defer { Task { await mac.harness.stop() } }
        await mac.copy([
            ClipboardRepresentation(type: ClipboardTypes.text, data: Data("secret".utf8)),
            ClipboardRepresentation(type: "org.nspasteboard.ConcealedType", data: Data())
        ])
        #expect(mac.pasteboard.reads.isEmpty)
        await mac.copyText("open")
        #expect(try await mac.firstCopy() == "open")
    }

    @Test("A copy that an app writes in two steps goes to the phone")
    func copyInTwoStepsArrives() async throws {
        let mac = try await ClipboardMac.start(syncs: true)
        defer { Task { await mac.harness.stop() } }
        let data = try Self.sample("public.png", width: 200, height: 300, isNoise: true)
        await mac.copy([ClipboardRepresentation(type: "public.png", data: data)])
        let offer = try await mac.nextOffer()
        await mac.copy([])
        #expect(try await mac.nextBulk() == .cancel(offer.transferID, .cancelledByClient))
        mac.pasteboard.addText("late")
        await mac.poll()
        #expect(try await mac.firstCopy() == "late")
        await mac.poll()
        #expect(mac.pasteboard.reads == ["public.png", ClipboardTypes.text])
    }

    @Test("A copy that is too large or that macOS blocks gives a message [control:host-clipboard-notice]")
    func largeAndBlockedCopiesGiveAMessage() async throws {
        let mac = try await ClipboardMac.start(syncs: true)
        defer { Task { await mac.harness.stop() } }
        await mac.copyText(String(repeating: "x", count: ControlMessage.maxClipboardBytes + 1))
        #expect(try await mac.nextNotice() == .textTooLarge)
        let large = try Self.pictureWithTooManyPixels()
        await mac.copy([ClipboardRepresentation(type: "public.png", data: large)])
        #expect(try await mac.nextNotice() == .imageTooLarge)

        mac.pasteboard.isReadable = false
        await mac.copyText("first")
        #expect(try await mac.nextNotice() == .accessDenied)
        let reads = mac.pasteboard.reads.count
        await mac.copyText("second")
        try await mac.startSync(generation: 6)
        await mac.copyText("after a return to the app")
        mac.pasteboard.isReadable = true
        await mac.copyText("third")
        #expect(try await mac.firstCopy() == "third")
        #expect(mac.pasteboard.reads.count == reads + 1)
    }

    private static func offer(
        bytes: UInt64,
        mark: UInt8 = 1,
        id: FileTransferID = FileTransferID(UUID())
    ) throws -> ClipboardImageOffer {
        try ClipboardImageOffer(
            transferID: id,
            copy: nil,
            type: .png,
            width: 40,
            height: 30,
            size: FileByteCount(bytes),
            digest: FileSHA256Digest(Data(repeating: mark, count: 32))
        )
    }

    static func sample(
        _ type: String,
        width: Int = 40,
        height: Int = 30,
        isNoise: Bool = false,
        orientation: UInt32 = 1
    ) throws -> Data {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        if isNoise, let bytes = context.data {
            arc4random_buf(bytes, width * height * 4)
        }
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
        try CGImageDestinationAddImage(
            destination,
            #require(context.makeImage()),
            [kCGImagePropertyOrientation: orientation] as CFDictionary
        )
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}

extension HostClipboardImageTests {
    private static func pictureWithTooManyPixels() throws -> Data {
        let (width, height) = (10000, 5001)
        let provider = try #require(CGDataProvider(data: Data(count: width / 8 * height) as CFData))
        let image = try #require(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 1,
            bitsPerPixel: 1,
            bytesPerRow: width / 8,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: [],
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test(
        "Each private mark on a real clipboard stops the copy [control:clipboard-private-real]",
        arguments: ClipboardTypes.privateMarks.sorted()
    )
    func realMarkStopsTheCopy(mark: String) {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.declareTypes([.string, NSPasteboard.PasteboardType(mark)], owner: nil)
        board.setString("secret", forType: .string)
        let types = SystemHostPasteboard(pasteboard: board).itemTypes
        #expect(HostClipboardChoice(itemTypes: types, sendsImages: true) == .nothing)
    }

    @Test("A copy from the phone in the middle of an image ends it on both sides [control:host-clipboard-image-stop]")
    func phoneCopyEndsAnImageOnItsWay() async throws {
        let mac = try await ClipboardMac.start(syncs: true)
        defer { Task { await mac.harness.stop() } }
        let data = try Self.sample("public.png", width: 900, height: 900, isNoise: true)
        await mac.copy([ClipboardRepresentation(type: "public.png", data: data)])
        let offer = try await mac.nextOffer()
        try await mac.harness.send(.clipboard(.imageStatus(.credit(
            offer.transferID,
            creditLimit: offer.size.value - 1
        ))))
        try await mac.harness.send(.clipboardPush(requestID: UUID(), text: "from the phone"))
        var frame = try await mac.nextBulk()
        while case .chunk = frame {
            frame = try await mac.nextBulk()
        }
        #expect(frame == .cancel(offer.transferID, .cancelledByClient))
    }

    @Test("One picture converts at a time, and no older copy is read [control:host-clipboard-image-one-at-a-time]")
    func onePictureConvertsAtATime() async throws {
        let firstConversion = HostBoundedPauseGate()
        let conversions = Mutex((running: 0, most: 0))
        let mac = try await ClipboardMac.start(syncs: true) { data, expected in
            conversions.withLock { $0 = ($0.running + 1, max($0.most, $0.running + 1)) }
            await firstConversion.pauseOnce()
            let picture = await ClipboardPicture.convert(data, expected)
            conversions.withLock { $0.running -= 1 }
            return picture
        }
        defer { Task { await mac.harness.stop() } }
        try await mac.copy([ClipboardRepresentation(
            type: ClipboardTypes.tiff,
            data: Self.sample(ClipboardTypes.tiff)
        )])
        #expect(await firstConversion.waitUntilEntered(timeout: .seconds(20)))
        for type in ["public.png", "public.jpeg"] {
            try await mac.copy([ClipboardRepresentation(type: type, data: Self.sample(type))])
        }
        await mac.poll()
        #expect(mac.pasteboard.reads == [ClipboardTypes.tiff])
        firstConversion.release()

        #expect(try await mac.receiveImage().offer.type == .jpeg)
        #expect(mac.pasteboard.reads == [ClipboardTypes.tiff, "public.jpeg"])
        #expect(conversions.withLock(\.most) == 1)
    }

    @Test("On a full connection, only the newest image waits [control:host-clipboard-image-one-waits]")
    func fullConnectionKeepsOneImage() async throws {
        let mac = try await ClipboardMac.start(syncs: true) { _, _ in .failure(.tooLarge) }
        defer { Task { await mac.harness.stop() } }
        let fullConnection = HostBoundedPauseGate()
        try await #require(mac.harness.controller.sessionArbiter)
            .setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
                await fullConnection.pauseOnce()
                try await proceed()
            }
        let image = try ClipboardRepresentation(type: "public.png", data: Self.sample("public.png"))

        await mac.copy([image])
        #expect(await fullConnection.waitUntilEntered(timeout: .seconds(20)))
        for _ in 0 ..< 5 {
            await mac.copy([image])
        }
        #expect(mac.pasteboard.reads.count == 1)
        fullConnection.release()

        #expect(try await [mac.nextNotice(), mac.nextNotice()] == [.imageTooLarge, .imageTooLarge])
        #expect(mac.pasteboard.reads.count == 2)
        await mac.copyText("end")
        #expect(try await mac.firstCopy() == "end")
    }

    @Test("An image that waits is not read when a private copy came after it")
    func waitingImageDoesNotReadAPrivateCopy() async throws {
        let firstConversion = HostBoundedPauseGate()
        let mac = try await ClipboardMac.start(syncs: true) { data, expected in
            await firstConversion.pauseOnce()
            return await ClipboardPicture.convert(data, expected)
        }
        defer { Task { await mac.harness.stop() } }
        let image = try ClipboardRepresentation(type: "public.png", data: Self.sample("public.png"))
        await mac.copy([image])
        #expect(await firstConversion.waitUntilEntered(timeout: .seconds(20)))
        await mac.copy([image])
        await mac.copy([image, ClipboardRepresentation(type: "org.nspasteboard.ConcealedType", data: Data())])
        firstConversion.release()

        await mac.copyText("open")
        #expect(try await mac.firstCopy() == "open")
        #expect(mac.pasteboard.reads == ["public.png", ClipboardTypes.text])
    }

    @Test("A copy that gets old during its read is not converted [control:host-clipboard-image-old-read]")
    func oldCopyIsNotConverted() async throws {
        let conversions = Mutex<[ClipboardImageType?]>([])
        let mac = try await ClipboardMac.start(syncs: true) { data, expected in
            conversions.withLock { $0.append(expected) }
            return await ClipboardPicture.convert(data, expected)
        }
        defer { Task { await mac.harness.stop() } }
        let older = try ClipboardRepresentation(type: ClipboardTypes.tiff, data: Self.sample(ClipboardTypes.tiff))
        let newer = try ClipboardRepresentation(type: "public.jpeg", data: Self.sample("public.jpeg"))
        mac.pasteboard.beforeRead = {
            mac.pasteboard.beforeRead = nil
            mac.pasteboard.simulateLocalCopy([newer, older])
        }
        await mac.copy([older])
        try await waitUntilMain(timeout: .seconds(20)) { mac.pasteboard.beforeRead == nil }
        await mac.poll()
        #expect(try await mac.receiveImage().offer.type == .jpeg)
        #expect(conversions.withLock(\.self) == [.jpeg])
    }
}
