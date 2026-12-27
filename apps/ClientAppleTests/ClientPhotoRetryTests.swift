import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Client Photos, a second try", .timeLimit(.minutes(1)))
@MainActor
struct ClientPhotoRetryTests {
    @Test("Try Again sends only the items that failed [control:client-photos-try-again]")
    func tryAgainSendsTheFailedItems() async throws {
        let phone = try await PhotoPhone.start(answers: [.success, .failure(.integrity)])
        await phone.store.sendPhotos(Self.photos(3))
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.saved, .failed(.integrity), .saved])
        #expect(phone.store.canTryPhotosAgain)
        await phone.store.tryPhotosAgain()
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.saved, .saved, .saved])
        #expect(await phone.mac.files.map(\.name) == ["P1.HEIC", "P2.HEIC", "P3.HEIC", "P2.HEIC"])
        #expect(!phone.store.canTryPhotosAgain)
        phone.store.closePhotos()
        #expect(phone.store.productivity.photoItems.isEmpty)
        await phone.end()
    }

    @Test("A cancelled item, a large item and an item that can be on the Mac do not go again", arguments: [
        (ClientPhotoQueue.State.failed(.cancelledByClient), false),
        (.failed(.tooLarge), false),
        (.unsent(.macTakesLess), false),
        (.unconfirmed, false),
        (.saved, false),
        (.notLoaded, true),
        (.failed(.disconnected), true),
        (.unsent(.macNeedsSpace(missingBytes: 1)), true)
    ])
    func onlySomeItemsGoAgain(state: ClientPhotoQueue.State, canTryAgain: Bool) {
        var queue = ClientPhotoQueue()
        queue.change(queue.start(["P1"], for: nil)[0], to: state)
        #expect(queue.canTryAgain == canTryAgain)
    }

    @Test("Without a connection, Try Again waits for the next Session")
    func tryAgainNeedsASession() async throws {
        let phone = try await PhotoPhone.start(answers: [.failure(.integrity)])
        await phone.store.sendPhotos(Self.photos(1))
        await phone.end()
        #expect(!phone.store.canTryPhotosAgain)
        await phone.store.tryPhotosAgain()
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.failed(.integrity)])
    }

    @Test("With too little space, Free Up Space opens, and the photos come back after it [control:client-photos-space]")
    func freeUpSpaceComesBack() async throws {
        let phone = try await PhotoPhone.start(answers: [.needsSpace(3_200_000_000)])
        await phone.store.sendPhotos(Self.photos(1))
        let state = try #require(phone.store.productivity.photos.rows.first?.state)
        #expect(String(localized: state.text)
            == "The Mac needs 3.2 GB more free space. Use Free Up Space, then send this again.")
        #expect(phone.store.offersSpaceForPhotos)
        await phone.store.freeUpSpaceForFiles()
        #expect(phone.store.activeCareSheet == .freeUpSpace)
        #expect(!phone.store.productivity.photos.isSheetPresented)
        await phone.store.closeFreeUpSpace()
        #expect(phone.store.productivity.photos.isSheetPresented)
        await phone.store.tryPhotosAgain()
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.saved])
        #expect(!phone.store.offersSpaceForPhotos)
        await phone.end()
    }

    @Test(
        "App Lock during the cleaning keeps the photos for after the unlock [control:client-photos-space-lock]",
        arguments: [
            true, false
        ]
    )
    func lockKeepsThePhotos(isLock: Bool) async throws {
        let phone = try await PhotoPhone.start(answers: [.needsSpace(1_000_000_000)])
        await phone.store.sendPhotos(Self.photos(1))
        await phone.store.freeUpSpaceForFiles()
        if isLock {
            phone.store.hideCleanupForLock()
        } else {
            phone.store.forgetCleanup()
        }
        #expect(phone.store.activeCareSheet == nil)
        #expect(phone.store.productivity.photos.isSheetPresented)
        #expect(phone.store.productivity.photos.needsSpace)
        await phone.end()
    }

    @Test("A Delete that App Lock stopped shows its page first, and the photos come back after it")
    func stoppedDeleteComesFirst() async throws {
        let phone = try await PhotoPhone.start(answers: [.needsSpace(1_000_000_000)])
        await phone.store.sendPhotos(Self.photos(1))
        await phone.store.freeUpSpaceForFiles()
        phone.store.productivity.cleanup.confirmed = try CleanupSelection([
            CleanupChoice(kind: .cachesAndLogs, itemIndexes: [0])
        ])
        phone.store.hideCleanupForLock()
        #expect(phone.store.activeCareSheet == .freeUpSpace)
        #expect(!phone.store.productivity.photos.isSheetPresented)
        await phone.store.closeFreeUpSpace()
        #expect(phone.store.activeCareSheet == nil)
        #expect(phone.store.productivity.photos.isSheetPresented)
        await phone.end()
    }

    @Test("Closed photos do not come back, and a different file offers no cleaning [control:client-photos-space-end]")
    func closedPhotosStayClosed() async throws {
        let phone = try await PhotoPhone.start(answers: [.needsSpace(1_000_000_000)])
        await phone.store.sendPhotos(Self.photos(1))
        await phone.store.freeUpSpaceForFiles()
        phone.store.closePhotos()
        await phone.store.closeFreeUpSpace()
        #expect(!phone.store.productivity.photos.isSheetPresented)

        await phone.store.sendPhotos(Self.photos(1))
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.saved])
        let full = ClientFileTransferProgress.unsent(fileName: "a", reason: .macNeedsSpace(missingBytes: 1))
        #expect(!phone.store.offersSpaceForFile)
        phone.store.productivity.fileTransferProgress = full
        #expect(phone.store.offersSpaceForFile && !phone.store.offersSpaceForPhotos)
        await phone.end()
    }

    @Test("Try Again right after Cancel keeps the new try [control:client-photos-quick-try]")
    func quickTryIsNotCancelled() async throws {
        let phone = try await PhotoPhone.start(answers: [.failure(.integrity)])
        let last = SamplePhoto("P2", files: ["P2.HEIC": Data([2])])
        last.beforeCopy = { _ in await phone.transport.armStallNextBulkWrite() }
        let work = Task { await phone.store.sendPhotos(Self.photos(1) + [last]) }
        try await waitForClientCondition(timeout: .seconds(20)) { await phone.transport.hasStalledWrite }
        await phone.store.cancelPhotos()
        let second = Task { await phone.store.tryPhotosAgain() }
        try await waitForClientCondition(timeout: .seconds(20)) { phone.store.productivity.photos.isRunning }
        await phone.transport.releaseStalledWrite()
        await work.value
        await second.value
        #expect(phone.store.productivity.photos.rows.map(\.state) == [.saved, .failed(.cancelledByClient)])
        await phone.end()
    }

    @Test("A sent item shows its size and the time that remains [control:client-photos-time]")
    func sizeAndTimeShow() {
        let sending = ClientPhotoQueue.Sending(
            sentBytes: 760_000_000,
            totalBytes: 1_900_000_000,
            speed: .measured(bytesPerSecond: 6_500_000)
        )
        let state = ClientPhotoQueue.State.sending(sending)
        #expect(String(localized: state.text) == "Sending, 40% of 1.9 GB")
        #expect(state.timeText.map { String(localized: $0) } == "About 3 min left")
        #expect(ClientPhotoQueue.State.waiting.timeText == nil)
    }

    private static func photos(_ count: Int) -> [SamplePhoto] {
        (1 ... count).map { SamplePhoto("P\($0)", files: ["P\($0).HEIC": Data([UInt8($0)])]) }
    }
}

@Suite("Connection Echo", .timeLimit(.minutes(1)))
@MainActor
struct ConnectionEchoTests {
    @Test("The shortest of three answers is the time of the connection [control:client-round-trip]")
    func shortestAnswerWins() async throws {
        let echo = ConnectionEcho()
        var tags: [UInt64] = []
        let time = await echo.shortestRoundTrip { tag in
            tags.append(tag)
            echo.receive(tag + 100)
            try? await Task.sleep(for: tag == 2 ? .milliseconds(1) : .milliseconds(400))
            echo.receive(tag)
        }
        #expect(tags == [1, 2, 3])
        #expect(try #require(time) < .milliseconds(400))
        let silent = await echo.shortestRoundTrip { tags.append($0) }
        #expect(silent == nil)
        #expect(tags == [1, 2, 3, 4])
    }

    @Test("The Mac gets a ping, and its answer reaches the file sender")
    func pingGoesThroughTheSession() async throws {
        let phone = try await PhotoPhone.start()
        await phone.transport.stopAnsweringPings()
        let file = try SparseFile(bytes: 20_000_000)
        defer { file.remove() }
        let work = Task { await phone.store.sendFile(at: file.url) }
        try await waitForClientCondition(timeout: .seconds(20)) {
            await phone.transport.sentControlMessages.contains { if case .ping = $0 { true } else { false } }
        }
        let pings = await phone.transport.sentControlMessages.compactMap { message -> UInt64? in
            if case let .ping(tag) = message { tag } else { nil }
        }
        #expect(pings.first == 1)
        try await phone.transport.enqueueInbound(WireFrame(
            channel: .control,
            payload: ControlMessage.pong(timestampMs: 1).encode()
        ))
        try await waitForClientCondition(timeout: .seconds(20)) {
            await phone.transport.sentControlMessages.contains { $0 == .ping(timestampMs: 2) }
        }
        await work.value
        #expect(phone.store.fileTransferProgress == .saved(fileName: "holiday.mov"))
        await phone.end()
    }
}
