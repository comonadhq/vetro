import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters

@Suite("Words that wait for the Mac", .timeLimit(.minutes(1)))
struct WordLineQueueTests {
    enum End: CaseIterable, Sendable {
        case phoneLeft, macCuts, phoneLeftAndMacCuts
    }

    @Test(
        "Waiting words outlive a goodbye, but no closer of the Mac [control:word-closed-queue]",
        arguments: End.allCases
    )
    func closersDropWaitingWords(end: End) async throws {
        let messages: [PhoneWords] = [.hears(LineMac.finalWords), .closed(.stopped)]
        var (phone, mac) = try Self.transports()
        let channel = try QueuedFrames(messages.map { try phone.encrypt($0.encode()) })
        let link = WordLineLink<MacEar, PhoneWords>(channel: channel, transport: mac)
        let running = Task { await link.run() }
        await channel.waitUntilRead()
        if end != .macCuts {
            channel.lose()
            await running.value
        }
        if end != .phoneLeft {
            await link.abort()
        }
        for message in end == .phoneLeft ? messages : [] {
            #expect(await link.next() == message)
        }
        #expect(await link.next() == nil)
        await running.value
    }

    @Test("A phone with no plan takes back the words that still wait behind a stop [control:word-left-late]")
    func leavingOverrulesAStop() async throws {
        var (phone, mac) = try Self.transports()
        let channel = QueuedFrames([])
        let (held, sending) = (AsyncStream<Void>.makeStream(), AsyncStream<Void>.makeStream())
        let clock = ManualTestClock()
        let link = WordLineLink<PhoneWords, MacEar>(
            channel: channel,
            transport: phone,
            timing: WordLineTiming(clock: clock)
        ) {
            sending.continuation.finish()
            for await _ in held.stream {}
            return true
        }
        let running = Task { await link.run() }
        await link.send(.listens)
        for await _ in sending.stream {}
        await link.send(.hears(LineMac.finalWords))
        await link.close(saying: .closed(.stopped))
        await link.close(saying: .closed(.left))
        held.continuation.finish()
        try await waitForNetworkTestCondition(label: "the goodbye left") { channel.sentFrames.count == 2 }
        try await clock.passTheLongestClose()
        await running.value
        let sent = try channel.sentFrames.map { try PhoneWords.decode(mac.decrypt($0)) }
        #expect(sent == [.listens, .closed(.left)])
    }

    private static func transports() throws -> (phone: TransportSession, mac: TransportSession) {
        let (phone, mac) = (NoisePrivateKey(), NoisePrivateKey())
        let prologue = Data("vetro-v1".utf8)
        var initiator = try HandshakeState(
            pattern: .ik, role: .initiator, localStatic: phone, remoteStatic: mac.publicKey, prologue: prologue
        )
        var responder = try HandshakeState(pattern: .ik, role: .responder, localStatic: mac, prologue: prologue)
        _ = try responder.readMessage(initiator.writeMessage())
        _ = try initiator.readMessage(responder.writeMessage())
        return try (initiator.finalize(), responder.finalize())
    }
}

private final class QueuedFrames: HostSessionWireChannel {
    private let frames: Mutex<[Data]>
    private let sent = Mutex<[Data]>([])
    private let reading = AsyncStream<Void>.makeStream()
    private let ending = AsyncStream<Void>.makeStream()

    init(_ frames: [Data]) {
        self.frames = Mutex(frames)
    }

    var sentFrames: [Data] {
        sent.withLock(\.self)
    }

    func waitUntilRead() async {
        for await _ in reading.stream {}
    }

    func lose() {
        ending.continuation.finish()
    }

    func sendHandshakeBytes(_: Data) async throws(NetworkAdapterError) {}

    func readHandshakeConfirmation() async throws(NetworkAdapterError) -> Data {
        throw .connectionClosed
    }

    func sendEncryptedFrame(
        _ frame: Data,
        performAuthorizedSubmit _: (@Sendable (() -> Void) -> Bool)?
    ) async throws(NetworkAdapterError) -> Bool {
        sent.withLock { $0.append(frame) }
        return true
    }

    func sendSelectedEncryptedFrame(_: @escaping SelectedCiphertextSubmit) async throws(NetworkAdapterError) {}

    func readEncryptedFrame() async throws(NetworkAdapterError) -> Data {
        if let frame = frames.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) {
            return frame
        }
        reading.continuation.finish()
        for await _ in ending.stream {}
        throw .connectionClosed
    }

    func setDisconnectHandler(_: (@Sendable () -> Void)?) async {}

    func close() async {
        lose()
    }
}
