import CoreProtocol
import CryptoKit
import Foundation
import SwiftUI
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@MainActor
final class SamplePhoto: ClientPhotoItem {
    let name: String?
    let types: [String]
    let files: [String: Data]
    let isLivePhoto: Bool
    var beforeCopy: ((FileLoad) async throws -> Void)?
    private(set) var copyCount = 0

    init(_ name: String?, types: [String] = ["public.heic"], files: [String: Data], isLivePhoto: Bool = false) {
        self.name = name
        self.types = types
        self.files = files
        self.isLivePhoto = isLivePhoto
    }

    func copyFile(ofType _: String, into folder: URL, load: FileLoad) async throws -> URL {
        try await beforeCopy?(load)
        let target = isLivePhoto ? folder.appending(path: "IMG_0001.pvt") : folder
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        for (name, data) in files {
            try data.write(to: target.appending(path: name))
        }
        copyCount += 1
        return isLivePhoto ? target : folder.appending(path: files.keys.first ?? "")
    }
}

@Suite("Client Photos", .timeLimit(.minutes(1)))
@MainActor
struct ClientPhotoTests {
    @Test("Three photos go one after the other with their names and checksums [control:client-photos-order]")
    func photosGoInOrder() async throws {
        let phone = try await PhotoPhone.start()
        let photos = (1 ... 3).map { index in
            SamplePhoto("IMG_000\(index)", files: ["IMG_000\(index).HEIC": Data(repeating: UInt8(index), count: 20000)])
        }
        await phone.store.sendPhotos(photos)
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.saved, .saved, .saved])
        let sent = await phone.mac.files
        #expect(sent.map(\.name) == ["IMG_0001.HEIC", "IMG_0002.HEIC", "IMG_0003.HEIC"])
        #expect(sent.map(\.data) == photos.compactMap(\.files.values.first))
        #expect(!sent.contains { !$0.isComplete })
        #expect(try FileManager.default.contentsOfDirectory(atPath: phone.store.photoFolder.path).isEmpty)
        #expect(phone.store.fileTransferProgress == .idle)
        await phone.end()
    }

    @Test("A Live Photo arrives as a photo and a video, with no other file [control:client-photos-live]")
    func livePhotoIsTwoFiles() async throws {
        let phone = try await PhotoPhone.start()
        let live = SamplePhoto(
            "IMG_0001",
            types: ["com.apple.live-photo-bundle", "public.jpeg", "public.heic"],
            files: ["IMG_0001.MOV": Data([2]), "IMG_0001.HEIC": Data([1]), "metadata.plist": Data([3])],
            isLivePhoto: true
        )
        await phone.store.sendPhotos([live])
        #expect(await phone.mac.files.map(\.name) == ["IMG_0001.HEIC", "IMG_0001.MOV"])
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.saved])
        await phone.end()
    }

    @Test("A photo that Photos loads first shows its progress [control:client-photos-icloud]")
    func downloadShows() async throws {
        let phone = try await PhotoPhone.start()
        let photo = SamplePhoto("IMG_0007", files: ["IMG_0007.HEIC": Data([1])])
        let seen = Mutex<ClientPhotoQueue.State?>(nil)
        photo.beforeCopy = { load in
            let progress = Progress(totalUnitCount: 10)
            progress.completedUnitCount = 4
            load.attach(progress)
            try await waitForClientCondition {
                phone.store.productivity.photos.rows.first?.state == .loading(0.4)
            }
            seen.withLock { $0 = phone.store.productivity.photos.rows.first?.state }
            #expect(phone.store.fileTransferProgress == .loading(fileName: "IMG_0007", fraction: 0.4))
            #expect(await phone.mac.files.isEmpty)
        }
        await phone.store.sendPhotos([photo])
        #expect(seen.withLock(\.self) == .loading(0.4))
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.saved])
        await phone.end()
    }

    @Test("Cancel stops the photo on its way and each later one [control:client-photos-cancel]")
    func cancelEndsTheQueue() async throws {
        let phone = try await PhotoPhone.start(grantsCredit: false)
        let photos = (1 ... 2).map { SamplePhoto("P\($0)", files: ["P\($0).HEIC": Data(repeating: 1, count: 9)]) }
        let work = Task { await phone.store.sendPhotos(photos) }
        try await waitForClientCondition { await phone.mac.files.count == 1 }
        await phone.store.cancelPhotos()
        await work.value
        #expect(phone.store.productivity.photos.rows.map(\.state) == [
            .failed(.cancelledByClient), .failed(.cancelledByClient)
        ])
        try await waitForClientCondition { await phone.mac.cancelled == 1 }
        #expect(await phone.mac.files.count == 1)
        await phone.end()
    }

    @Test("Cancel in the banner stops the load and each later photo")
    func bannerStopsTheLoad() async throws {
        let phone = try await PhotoPhone.start()
        let progress = Progress(totalUnitCount: 10)
        let photos = (1 ... 2).map { SamplePhoto("P\($0)", files: ["P\($0).HEIC": Data([1])]) }
        photos[0].beforeCopy = { load in
            load.attach(progress)
            try await waitForClientCondition { progress.isCancelled }
        }
        let work = Task { await phone.store.sendPhotos(photos) }
        try await waitForClientCondition { phone.store.fileTransferProgress.canCancel }
        phone.store.closePhotos()
        await phone.store.cancelTransfer()
        #expect(phone.store.fileTransferProgress == .idle)
        await work.value
        #expect(phone.store.productivity.photos.rows.map(\.state) == [
            .failed(.cancelledByClient), .failed(.cancelledByClient)
        ])
        #expect(!phone.store.productivity.photos.isSheetPresented)
        #expect(phone.store.fileTransferProgress == .idle)
        #expect(await phone.mac.files.isEmpty)
        await phone.end()
    }

    @Test("Cancel while the Mac checks a photo waits for its answer [control:client-photos-verifying]")
    func cancelWaitsForTheAnswer() async throws {
        let phone = try await PhotoPhone.start()
        await phone.mac.hold()
        let photos = (1 ... 2).map { SamplePhoto("P\($0)", files: ["P\($0).HEIC": Data([1])]) }
        let work = Task { await phone.store.sendPhotos(photos) }
        try await waitForClientCondition { phone.store.productivity.photos.rows.first?.state == .verifying }
        await phone.store.cancelPhotos()
        phone.store.closePhotos()
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.verifying, .failed(.cancelledByClient)])
        await phone.mac.release()
        await work.value
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.saved, .failed(.cancelledByClient)])
        #expect(phone.store.fileTransferProgress == .idle)
        #expect(await phone.mac.files.count == 1)
        await phone.end()
    }

    @Test("App Lock hides the sheet, and the photos go on [control:client-photos-lock]")
    func appLockKeepsTheQueue() async throws {
        let lock = FaceIDLockController(
            authPort: AvailableBiometricAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        #expect(lock.enableLock())
        let phone = try await PhotoPhone.start(lock: lock)
        let photos = (1 ... 2).map { SamplePhoto("P\($0)", files: ["P\($0).HEIC": Data([1])]) }
        photos[0].beforeCopy = { _ in
            lock.handleSceneWillDeactivateOrBackground(isBackground: false)
            #expect(!phone.store.isEffectiveInputEnabled)
        }
        await phone.store.sendPhotos(photos)
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.saved, .saved])
        #expect(phone.store.productivity.photos.isSheetPresented)
        await phone.end()
    }

    @Test("A failure behind a closed sheet opens the sheet again")
    func failureShowsAgain() async throws {
        let phone = try await PhotoPhone.start(answers: [.failure(.storage)])
        let photo = SamplePhoto("P1", files: ["P1.HEIC": Data([1])])
        photo.beforeCopy = { _ in phone.store.closePhotos() }
        await phone.store.sendPhotos([photo])
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.failed(.storage)])
        #expect(phone.store.productivity.photos.isSheetPresented)
        await phone.end()
    }

    @Test("A photo that loads while the Session changes does not go to the next Mac [control:client-photos-session]")
    func photoStaysWithItsSession() async throws {
        let phone = try await PhotoPhone.start()
        let photos = (1 ... 2).map { SamplePhoto("P\($0)", files: ["P\($0).HEIC": Data([1])]) }
        photos[0].beforeCopy = { _ in
            phone.store.activeSessionToken = UUID()
        }
        await phone.store.sendPhotos(photos)
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.failed(.disconnected), .failed(.disconnected)])
        #expect(await phone.mac.files.isEmpty)
        await phone.end()
    }

    @Test("The end of the Session ends each photo and stops its download")
    func sessionEndStopsTheQueue() async throws {
        let phone = try await PhotoPhone.start()
        let progress = Progress(totalUnitCount: 10)
        let photo = SamplePhoto("P1", files: ["P1.HEIC": Data([1])])
        photo.beforeCopy = { load in
            load.attach(progress)
            await phone.store.disconnect(reason: "test")
        }
        await phone.store.sendPhotos([photo])
        #expect(progress.isCancelled)
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.failed(.disconnected)])
        #expect(await phone.mac.files.isEmpty)
        await phone.end()
    }

    @Test("A cancelled download that ends late does not change the next photos")
    func lateDownloadChangesNothing() async throws {
        let phone = try await PhotoPhone.start()
        let isReleased = Mutex(false)
        let late = SamplePhoto("Late", files: ["Late.HEIC": Data([1])])
        late.beforeCopy = { _ in
            try await waitForClientCondition(timeout: .seconds(20)) { isReleased.withLock(\.self) }
        }
        let work = Task { await phone.store.sendPhotos([late]) }
        try await waitForClientCondition(timeout: .seconds(20)) { phone.store.productivity.photoLoad != nil }
        await phone.store.cancelPhotos()
        await phone.store.sendPhotos([SamplePhoto("Next", files: ["Next.HEIC": Data([2])])])
        isReleased.withLock { $0 = true }
        await work.value
        try await waitForClientCondition(timeout: .seconds(20)) { late.copyCount == 1 }
        try await waitForClientCondition(timeout: .seconds(20)) {
            (try? FileManager.default.contentsOfDirectory(atPath: phone.store.photoFolder.path))?.isEmpty == true
        }
        #expect(phone.store.productivity.photos.rows.map(\.name) == ["Next.HEIC"])
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.saved])
        #expect(await phone.mac.files.map(\.name) == ["Next.HEIC"])
        await phone.end()
    }

    @Test("A Mac in View-Only ends the queue, and a refused item does not [control:client-photos-refused]")
    func onlySomeFailuresEndTheQueue() async throws {
        let phone = try await PhotoPhone.start(answers: [.failure(.storage), .success, .failure(.viewOnly)])
        let photos = (1 ... 4).map { SamplePhoto("P\($0)", files: ["P\($0).HEIC": Data(repeating: 1, count: 9)]) }
        await phone.store.sendPhotos(photos)
        #expect(phone.store.productivity.photos.rows.map(\.state) == [
            .failed(.storage), .saved, .failed(.viewOnly), .failed(.viewOnly)
        ])
        await phone.end()
    }

    @Test("The best type keeps the original of a photo", arguments: [
        (["com.apple.live-photo-bundle", "public.jpeg"], "com.apple.live-photo-bundle"),
        (["public.jpeg", "com.apple.quicktime-movie"], "com.apple.quicktime-movie"),
        (["public.jpeg", "com.adobe.raw-image"], "com.adobe.raw-image"),
        (["public.jpeg", "public.heic"], "public.heic"),
        (["public.jpeg", "public.png"], "public.png"),
        (["public.plain-text"], nil)
    ] as [([String], String?)])
    func bestType(types: [String], best: String?) {
        #expect(PhotoFiles.bestType(of: types) == best)
    }

    struct NameCase: Sendable {
        let suggested: String?
        let loaded: String
        let name: String

        init(_ suggested: String?, _ loaded: String, _ name: String) {
            self.suggested = suggested
            self.loaded = loaded
            self.name = name
        }
    }

    @Test("Each name is safe on the Mac and keeps its ending", arguments: [
        NameCase("IMG_0001", "abc.HEIC", "IMG_0001.HEIC"),
        NameCase("IMG_0001.heic", "abc.HEIC", "IMG_0001.heic"),
        NameCase("a/b:c\\d", "x.png", "a-b-c-d.png"),
        NameCase("..hidden", "x.png", "hidden.png"),
        NameCase("", "x.png", "Photo.png"),
        NameCase(nil, "FullSizeRender.jpeg", "FullSizeRender.jpeg")
    ])
    func names(row: NameCase) throws {
        #expect(PhotoFiles.fileName(suggested: row.suggested, loaded: row.loaded) == row.name)
        let long = PhotoFiles.fileName(suggested: String(repeating: "é", count: 300), loaded: row.loaded)
        #expect(try TransferBasename(long).value.hasSuffix((row.loaded as NSString).pathExtension))
    }
}

extension ClientPhotoTests {
    @Test("Only the last file of a Live Photo can end without an answer")
    func firstFileWithNoAnswerFails() {
        let noAnswer = ClientFileTransferProgress.unconfirmed(fileName: "IMG_0001.HEIC")
        let photo = ClientPhotoPart(bytesBefore: 0, bytes: 1, totalBytes: 4, isLast: false)
        let video = ClientPhotoPart(bytesBefore: 1, bytes: 3, totalBytes: 4, isLast: true)
        #expect(noAnswer.photoState(of: photo) == .failed(.creditTimeout))
        #expect(noAnswer.photoState(of: video) == .unconfirmed)
        let saved = ClientFileTransferProgress.saved(fileName: "IMG_0001.HEIC")
        #expect(saved.photoState(of: photo) == .sending(ClientPhotoQueue.Sending(sentBytes: 1, totalBytes: 4)))
        #expect(saved.photoState(of: video) == .saved)
    }

    @Test("A file that starts after the cancel of its photo stops at once")
    func lateStartStops() async throws {
        let phone = try await PhotoPhone.start(grantsCredit: false)
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).MOV")
        try Data([3]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let mac = phone.store.activeConnectedHostPublicKeyHex
        let row = phone.store.productivity.photos.start(["IMG_0001"], for: mac)[0]
        phone.store.productivity.photos.cancel()
        let work = Task { await phone.store.sendFile(at: file) }
        try await waitForClientCondition { await phone.mac.files.count == 1 }
        let progress = ClientFileTransferProgress.preparing(fileName: file.lastPathComponent)
        let part = ClientPhotoPart(bytesBefore: 1, bytes: 1, totalBytes: 2, isLast: true)
        await phone.store.showPhoto(progress, of: part, as: row, in: phone.store.photoRun)
        try await waitForClientCondition { await phone.mac.cancelled == 1 }
        await phone.store.disconnect(reason: "test")
        await work.value
        await phone.end()
    }

    @Test("A cancelled download that ends late keeps the message of the next file")
    func lateDownloadKeepsTheFileMessage() async throws {
        let phone = try await PhotoPhone.start(answers: [.failure(.storage)])
        let isReleased = Mutex(false)
        let late = SamplePhoto("Late", files: ["Late.HEIC": Data([1])])
        late.beforeCopy = { _ in
            try await waitForClientCondition { isReleased.withLock(\.self) }
        }
        let work = Task { await phone.store.sendPhotos([late]) }
        try await waitForClientCondition { phone.store.productivity.photoLoad != nil }
        phone.store.closePhotos()
        await phone.store.cancelTransfer()
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).txt")
        try Data([3]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        await phone.store.sendFile(at: file)
        let message = phone.store.fileTransferProgress
        #expect(message == .failed(fileName: file.lastPathComponent, failure: .storage))
        isReleased.withLock { $0 = true }
        await work.value
        #expect(phone.store.fileTransferProgress == message)
        await phone.end()
    }

    @Test("A Session that ends behind a closed sheet shows each photo again [control:client-photos-lost]")
    func lostSessionShowsThePhotos() async throws {
        let phone = try await PhotoPhone.start()
        await phone.mac.hold()
        let photos = (1 ... 2).map { SamplePhoto("P\($0)", files: ["P\($0).HEIC": Data([1])]) }
        let work = Task { await phone.store.sendPhotos(photos) }
        try await waitForClientCondition { phone.store.productivity.photos.rows.first?.state == .verifying }
        phone.store.closePhotos()
        await phone.end()
        await work.value
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.unconfirmed, .failed(.disconnected)])
        #expect(phone.store.productivity.photos.isSheetPresented)
    }

    @Test("After the unlock, the photo sheet is there again [control:client-photos-lock-sheet]")
    func lockOfThePageKeepsTheSheet() async throws {
        let lock = FaceIDLockController(
            authPort: AvailableBiometricAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        #expect(lock.enableLock())
        let phone = try await PhotoPhone.start(lock: lock)
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
            window.rootViewController = UIHostingController(rootView: WorkspaceRootView(store: phone.store))
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            _ = phone.store.productivity.photos.start(["P1.HEIC"], for: phone.store.activeConnectedHostPublicKeyHex)
            phone.store.isPlanPagePresented = true
            lock.handleSceneWillDeactivateOrBackground(isBackground: false)
            try await waitForClientCondition { !phone.store.isPlanPagePresented }
            #expect(phone.store.productivity.photos.isSheetPresented)
        }
        await phone.end()
    }
}

actor SampleMacReceiver {
    enum Answer: Sendable {
        case success
        case failure(FileTransferFailure)
        case needsSpace(UInt64)
    }

    struct File {
        let name: String
        let digest: Data
        var data = Data()
        var isComplete = false
    }

    private(set) var files: [File] = []
    private(set) var images: [ClipboardImageOffer] = []
    private(set) var cancelled = 0
    private var isHeld = false
    private var answers: [Answer]
    private let grantsCredit: Bool
    private var seen = 0

    init(answers: [Answer], grantsCredit: Bool) {
        self.answers = answers
        self.grantsCredit = grantsCredit
    }

    func hold() {
        isHeld = true
    }

    func release() {
        isHeld = false
    }

    func run(on transport: ScriptedDisplayFocusTransport) async {
        while !Task.isCancelled {
            let frames = await transport.sentFrames
            for frame in frames.dropFirst(seen) where frame.channel == .bulk {
                while isHeld, case .complete = try? BulkFrame.decode(frame.payload) {
                    try? await Task.sleep(for: .milliseconds(2))
                }
                if let bulk = try? BulkFrame.decode(frame.payload), let status = answer(bulk),
                   let payload = try? ControlMessage.fileTransfer(status).encode(),
                   let wire = try? WireFrame(channel: .control, payload: payload) {
                    await transport.enqueueInbound(wire)
                }
            }
            seen = frames.count
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    private func answer(_ frame: BulkFrame) -> FileTransferStatus? {
        switch frame {
        case let .offer(offer):
            if case let .needsSpace(missingBytes) = answers.first {
                answers.removeFirst()
                return .needsSpace(offer.transferID, missingBytes: missingBytes)
            }
            files.append(File(name: offer.name.value, digest: offer.digest.bytes))
            return grantsCredit ? .credit(offer.transferID, creditLimit: offer.size.value) : nil
        case let .imageOffer(offer):
            images.append(offer)
            files.append(File(name: "image", digest: offer.digest.bytes))
            return grantsCredit ? .credit(offer.transferID, creditLimit: offer.size.value) : nil
        case let .chunk(chunk):
            files[files.count - 1].data.append(chunk.bytes)
            return nil
        case let .complete(id):
            files[files.count - 1].isComplete = files.last.map { Data(SHA256.hash(data: $0.data)) == $0.digest } == true
            guard case let .failure(failure) = answers.isEmpty ? .success : answers.removeFirst() else {
                return .saved(id, savedName: files.last?.name ?? "")
            }
            return .failed(id, failure)
        case .cancel:
            cancelled += 1
            return nil
        }
    }
}

@MainActor
struct PhotoPhone {
    let store: WorkspaceStore
    let mac: SampleMacReceiver
    let transport: ScriptedDisplayFocusTransport
    let pasteboard: FakeClientPasteboard
    private let work: Task<Void, Never>

    static func start(
        answers: [SampleMacReceiver.Answer] = [],
        grantsCredit: Bool = true,
        features: ProtocolFeatureSet = .v1Baseline,
        lock: FaceIDLockController? = nil
    ) async throws -> Self {
        let pasteboard = FakeClientPasteboard()
        let fixture = try await makeDisplayFocusClientFixture(
            features: features,
            productivityConfig: ClientProductivityConfiguration(pasteboard: pasteboard),
            lock: lock
        )
        let mac = SampleMacReceiver(answers: answers, grantsCredit: grantsCredit)
        let transport = fixture.transport
        let work = Task { await mac.run(on: transport) }
        return Self(store: fixture.store, mac: mac, transport: transport, pasteboard: pasteboard, work: work)
    }

    func end() async {
        work.cancel()
        await store.disconnect(reason: "test end")
    }
}
