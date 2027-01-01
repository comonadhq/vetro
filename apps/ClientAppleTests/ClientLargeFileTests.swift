import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
@testable import VetroClient

@Suite("Client Large Files", .serialized, .timeLimit(.minutes(1)))
struct ClientLargeFileTests {
    @Test("A large file goes in parts, and the memory stays flat [control:client-large-file-memory]")
    func memoryStaysFlat() async throws {
        let bytes = FullRun.isOn ? FileByteCount.maximum : 256_000_000
        let file = try SparseFile(bytes: bytes)
        defer { file.remove() }
        let mac = FileMac()
        let before = ProcessMemory.footprintBytes
        let last = await mac.receive(file.url)
        #expect(last == .saved(fileName: "holiday.mov"))
        #expect(mac.receivedBytes == bytes)
        #expect(mac.largestPart == FileChunk.maxBytes)
        #expect(mac.largestFootprint < before + 64_000_000)
    }

    @Test("Cancel during the checksum sends nothing [control:client-large-file-cancel]")
    func cancelDuringTheChecksum() async throws {
        let file = try SparseFile(bytes: FileByteCount.maximum)
        defer { file.remove() }
        let mac = FileMac()
        let connection = Self.connection(roundTrip: .milliseconds(50))
        let last = await mac.receive(file.url, over: connection) { progress, sender in
            if case .sending = progress {
                Task { await sender.cancel(failure: .cancelledByClient, sendBulk: nil) }
            }
        }
        #expect(last == .failed(fileName: "holiday.mov", failure: .cancelledByClient))
        #expect(mac.frameCount == 0)
    }

    @Test("A file over the limit of the Mac or of Vetro never starts [control:client-file-limit]", arguments: [
        (FileByteCount.maximum + 1, FileByteCount.maximum, "larger than 2 GB"),
        (FileByteCount.maximum + 1, FileByteCount.maximumWithoutLargeFiles, "larger than 2 GB"),
        (FileByteCount.maximumWithoutLargeFiles + 1, FileByteCount.maximumWithoutLargeFiles, "Update Vetro on the Mac")
    ])
    func limits(bytes: UInt64, maximumBytes: UInt64, text: String) async throws {
        let file = try SparseFile(bytes: bytes)
        defer { file.remove() }
        let mac = FileMac()
        let last = await mac.receive(file.url, over: Self.connection(maximumBytes: maximumBytes))
        let shown = last.summaryText(macName: "Studio Mac").map { String(localized: $0) } ?? ""
        #expect(shown.contains(text), "\(shown)")
        #expect(mac.frameCount == 0)
    }

    @Test("A file of exactly the limit starts [control:client-file-exact-limit]", arguments: [
        FileByteCount.maximum, FileByteCount.maximumWithoutLargeFiles
    ])
    func exactLimitStarts(bytes: UInt64) async throws {
        let file = try SparseFile(bytes: bytes)
        defer { file.remove() }
        let startedBytes = Mutex<UInt64?>(nil)
        let connection = Self.connection(maximumBytes: bytes, roundTrip: .milliseconds(50))
        let last = await FileMac().receive(file.url, over: connection) { progress, sender in
            if case let .sending(sending) = progress {
                startedBytes.withLock { $0 = sending.totalBytes }
                await sender.cancel(failure: .cancelledByClient, sendBulk: nil)
            }
        }
        #expect(startedBytes.withLock(\.self) == bytes, "\(last)")
    }

    @Test("With too little space on the Mac, no part goes and the phone names the size [control:client-file-space]")
    func missingSpaceHasASize() async throws {
        let file = try SparseFile(bytes: 400_000)
        defer { file.remove() }
        let mac = FileMac(missingBytes: 3_200_000_000)
        let last = await mac.receive(file.url)
        #expect(last == .unsent(fileName: "holiday.mov", reason: .macNeedsSpace(missingBytes: 3_200_000_000)))
        let shown = last.summaryText(macName: "Studio Mac").map { String(localized: $0) } ?? ""
        #expect(shown.contains("3.2 GB more free space"), "\(shown)")
        #expect(mac.frameCount == 1 && mac.receivedBytes == 0)
    }

    @Test("A long transfer says its time before the first byte [control:client-file-expected-time]")
    func timeBeforeTheStart() async throws {
        let file = try SparseFile(bytes: 1_310_720_000)
        defer { file.remove() }
        let mac = FileMac()
        let first = Mutex<String?>(nil)
        _ = await mac.receive(file.url, over: Self.connection(roundTrip: .milliseconds(40))) { progress, sender in
            guard case let .sending(sending) = progress, sending.sentBytes == 0 else {
                return
            }
            #expect(mac.frameCount == 0)
            let time = sending.speed?.timeText(for: sending.totalBytes)
            first.withLock { $0 = time.map { String(localized: $0) } }
            await sender.cancel(failure: .cancelledByClient, sendBulk: nil)
        }
        #expect(first.withLock(\.self) == "At least 6 min on this connection")
    }

    @Test("The next file uses the speed of the last one, also in a new Session [control:client-file-known-speed]")
    func knownSpeedStays() async throws {
        let first = try SparseFile(name: "first.mov", bytes: 12_000_000)
        let second = try SparseFile(name: "second.mov", bytes: 300_000_000)
        defer {
            first.remove()
            second.remove()
        }
        let clock = ClientManualClock()
        let sender = ClientFileDropSender(clock: clock)
        let mac = FileMac()
        let home = Self.connection(roundTrip: .milliseconds(10))
        let saved = await mac.receive(first.url, over: home, from: sender, onFrame: { frame in
            if case .chunk = frame {
                clock.advance(by: .milliseconds(20))
            }
        })
        #expect(saved == .saved(fileName: "first.mov"))
        await sender.cancel(failure: .disconnected, sendBulk: nil)
        let texts = Mutex<[String]>([])
        for connection in [home, Self.connection(name: "cellular", roundTrip: .milliseconds(10))] {
            _ = await mac.receive(second.url, over: connection, from: sender) { progress, sender in
                guard case let .sending(sending) = progress, sending.sentBytes == 0 else { return }
                let time = sending.speed?.timeText(for: sending.totalBytes)
                texts.withLock { $0.append(time.map { String(localized: $0) } ?? "none") }
                await sender.cancel(failure: .cancelledByClient, sendBulk: nil)
            }
        }
        #expect(texts.withLock(\.self) == ["About 7 min left", "none"])
    }

    @Test("Cancel while the phone measures the connection ends the file at once [control:client-file-measure-cancel]")
    @MainActor
    func cancelDuringTheMeasurement() async throws {
        let phone = try await PhotoPhone.start()
        await phone.transport.stopAnsweringPings()
        phone.store.productivity.echo = ConnectionEcho(answerLimit: .seconds(600))
        let file = try SparseFile(bytes: 20_000_000)
        defer { file.remove() }
        let work = Task { await phone.store.sendFile(at: file.url) }
        try await waitForClientCondition(timeout: .seconds(20)) {
            await phone.transport.sentControlMessages.contains { if case .ping = $0 { true } else { false } }
        }
        await phone.store.cancelTransfer()
        await work.value
        #expect(phone.store.fileTransferProgress == .failed(fileName: "holiday.mov", failure: .cancelledByClient))
        let pings = await phone.transport.sentControlMessages.count { if case .ping = $0 { true } else { false } }
        #expect(pings == 1)
        #expect(await phone.mac.files.isEmpty)
        await phone.end()
    }

    @Test("A file that loses its Session says so after the next connection [control:client-file-lost]")
    @MainActor
    func lostSessionShows() async throws {
        let phone = try await PhotoPhone.start(grantsCredit: false)
        let file = try SparseFile(bytes: 40000)
        defer { file.remove() }
        let work = Task { await phone.store.sendFile(at: file.url) }
        try await waitForClientCondition(timeout: .seconds(20)) { await phone.mac.files.count == 1 }
        await phone.end()
        await work.value
        #expect(phone.store.fileTransferProgress == .failed(fileName: "holiday.mov", failure: .disconnected))
    }

    @Test("The message of a file shows its size and its time [control:client-file-message]")
    func messageShowsSizeAndTime() {
        func text(speed: TransferSpeed?) -> String? {
            ClientFileTransferProgress.sending(ClientFileSending(
                transferID: FileTransferID(UUID()),
                fileName: "holiday.mov",
                sentBytes: 760_000_000,
                totalBytes: 1_900_000_000,
                speed: speed
            )).summaryText(macName: "Studio Mac").map { String(localized: $0) }
        }
        #expect(text(speed: nil) == "Sending holiday.mov to Studio Mac (40%)")
        #expect(text(speed: .measured(bytesPerSecond: 6_500_000))
            == "Sending holiday.mov to Studio Mac (40% of 1.9 GB). About 3 min left")
    }

    @Test("A small file asks for no speed and shows no time")
    func smallFileShowsNoTime() async throws {
        let file = try SparseFile(bytes: 9_999_999)
        defer { file.remove() }
        let mac = FileMac()
        let asked = Mutex(0)
        let connection = FileConnection(name: "home", maximumBytes: FileByteCount.maximum) {
            asked.withLock { $0 += 1 }
            return .seconds(1)
        }
        #expect(await mac.receive(file.url, over: connection) == .saved(fileName: "holiday.mov"))
        #expect(asked.withLock(\.self) == 0)
    }

    @Test("The time that remains follows the speed of the last 10 seconds [control:client-file-speed]")
    func speedFollowsTheConnection() {
        var meter = TransferMeter(speed: nil)
        meter.add(sentBytes: 0, at: .zero)
        meter.add(sentBytes: 1_000_000, at: .seconds(1))
        #expect(meter.speed == nil)
        meter.add(sentBytes: 4_000_000, at: .seconds(2))
        #expect(meter.speed == .measured(bytesPerSecond: 2_000_000))
        for second in 3 ... 20 {
            meter.add(sentBytes: 4_000_000 + UInt64(second - 2) * 1_000_000, at: .seconds(second))
        }
        #expect(meter.speed == .measured(bytesPerSecond: 1_000_000))
    }

    @Test("A late first answer or a stall gives no false time [control:client-file-stall]")
    func stallKeepsTheSpeed() {
        var meter = TransferMeter(speed: nil)
        for second in 0 ... 4 {
            meter.add(sentBytes: UInt64(second) * 5_000_000, at: .seconds(second))
        }
        #expect(meter.speed == .measured(bytesPerSecond: 5_000_000))
        meter.add(sentBytes: 20_016_384, at: .seconds(16))
        meter.add(sentBytes: 21_000_000, at: .milliseconds(16500))
        #expect(meter.speed == .measured(bytesPerSecond: 5_000_000))
        meter.add(sentBytes: 24_016_384, at: .seconds(18))
        #expect(meter.speed == .measured(bytesPerSecond: 2_000_000))

        var slow = TransferMeter(speed: nil)
        for step in 0 ... 5 {
            slow.add(sentBytes: UInt64(step) * 60000, at: .seconds(step * 3))
        }
        #expect(slow.speed == .measured(bytesPerSecond: 20000))
    }

    @Test("The clock starts with the first answer of the Mac [control:client-file-late-answer]")
    func lateAnswerGivesNoFalseTime() async throws {
        let file = try SparseFile(bytes: 1_000_000)
        defer { file.remove() }
        let clock = ClientManualClock()
        let mac = FileMac()
        let speeds = Mutex<[TransferSpeed?]>([])
        let last = await mac.receive(
            file.url,
            from: ClientFileDropSender(clock: clock),
            onProgress: { progress, _ in
                if case let .sending(sending) = progress {
                    speeds.withLock { $0.append(sending.speed) }
                }
            },
            onFrame: { _ in clock.advance(by: .milliseconds(10)) },
            beforeCredit: {
                while clock.pendingSleeperCount == 0 {
                    await Task.yield()
                }
                clock.advance(by: .seconds(4))
            }
        )
        #expect(last == .saved(fileName: "holiday.mov"))
        #expect(speeds.withLock { $0.compactMap(\.self) }.isEmpty)
        #expect(speeds.withLock(\.count) > 1)
    }

    @Test("Each time has short words", arguments: [
        (TransferSpeed.atMost(bytesPerSecond: 1_000_000), UInt64(59_000_000), nil),
        (.atMost(bytesPerSecond: 1_000_000), 119_000_000, "At least 1 min on this connection"),
        (.measured(bytesPerSecond: 1_000_000), 60_000_000, "Less than a minute left"),
        (.measured(bytesPerSecond: 1_000_000), 61_000_000, "About 2 min left"),
        (.measured(bytesPerSecond: 500_000), 2_000_000_000, "About 1 hr, 7 min left"),
        (.limit(roundTrip: .milliseconds(64)), 2_048_000_000, "At least 16 min on this connection")
    ])
    func timeTexts(speed: TransferSpeed, bytes: UInt64, text: String?) {
        #expect(speed.timeText(for: bytes).map { String(localized: $0) } == text)
    }

    private static func connection(
        name: String = "home",
        maximumBytes: UInt64 = FileByteCount.maximum,
        roundTrip: Duration? = nil
    ) -> FileConnection {
        FileConnection(name: name, maximumBytes: maximumBytes, roundTrip: { roundTrip })
    }
}

final class FileMac: Sendable {
    private struct State {
        var ledger = FileReceiveLedger()
        var frameCount = 0
        var receivedBytes: UInt64 = 0
        var largestPart = 0
        var largestFootprint: UInt64 = 0
    }

    private let state = Mutex(State())
    private let session = UUID()
    private let missingBytes: UInt64?

    init(missingBytes: UInt64? = nil) {
        self.missingBytes = missingBytes
    }

    var frameCount: Int {
        state.withLock(\.frameCount)
    }

    var receivedBytes: UInt64 {
        state.withLock(\.receivedBytes)
    }

    var largestPart: Int {
        state.withLock(\.largestPart)
    }

    var largestFootprint: UInt64 {
        state.withLock(\.largestFootprint)
    }

    func receive(
        _ url: URL,
        over connection: FileConnection = .sample,
        from sender: ClientFileDropSender = ClientFileDropSender(),
        onProgress: @escaping @Sendable (ClientFileTransferProgress, ClientFileDropSender) async -> Void = { _, _ in },
        onFrame: @escaping @Sendable (BulkFrame) -> Void = { _ in },
        beforeCredit: (@Sendable () async -> Void)? = nil
    ) async -> ClientFileTransferProgress {
        let last = Mutex(ClientFileTransferProgress.idle)
        await sender.sendFile(
            at: url,
            over: connection,
            sendBulk: { [self] frame in
                onFrame(frame)
                guard let status = answer(frame) else {
                    return
                }
                if case .offer = frame, let beforeCredit {
                    Task {
                        await beforeCredit()
                        await sender.receiveStatus(status)
                    }
                } else {
                    await sender.receiveStatus(status)
                }
            },
            onProgress: { progress in
                last.withLock { $0 = progress }
                await onProgress(progress, sender)
            }
        )
        return last.withLock(\.self)
    }

    private func answer(_ frame: BulkFrame) -> FileTransferStatus? {
        state.withLock { state in
            state.frameCount += 1
            if state.frameCount.isMultiple(of: 512) {
                state.largestFootprint = max(state.largestFootprint, ProcessMemory.footprintBytes)
            }
            if let missingBytes {
                return .needsSpace(frame.transferID, missingBytes: missingBytes)
            }
            switch state.ledger.apply(frame, authority: .interactive(sessionID: session)) {
            case let .openStaging(_, grant):
                return grant
            case let .append(chunk, grant):
                state.receivedBytes += UInt64(chunk.bytes.count)
                state.largestPart = max(state.largestPart, chunk.bytes.count)
                return grant
            case let .verifyAndCommit(offer):
                return .saved(offer.transferID, savedName: offer.name.value)
            case let .abort(id, failure):
                return .failed(id, failure)
            case .ignore:
                return nil
            }
        }
    }
}

extension FileConnection {
    static let sample = Self(name: "home", maximumBytes: FileByteCount.maximum, roundTrip: { nil })
}
