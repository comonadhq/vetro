import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization

/// One open Word Line, as an app sees it. `next` gives nil when the other side is gone.
public struct WordLine<Outgoing: WordLineMessage, Incoming: WordLineMessage>: Sendable {
    private let nextMessage: @Sendable () async -> Incoming?
    private let sendMessage: @Sendable (Outgoing) async -> Void
    private let closeLine: @Sendable (Outgoing?) async -> Void
    private let checkAuthorization: @Sendable () -> Bool

    public init(
        next: @escaping @Sendable () async -> Incoming?,
        send: @escaping @Sendable (Outgoing) async -> Void,
        close: @escaping @Sendable (Outgoing?) async -> Void,
        isAuthorized: @escaping @Sendable () -> Bool = { true }
    ) {
        nextMessage = next
        sendMessage = send
        closeLine = close
        checkAuthorization = isAuthorized
    }

    /// False after a closer of this side. Then a message that `next` already gave also counts no more.
    public var isAuthorized: Bool {
        checkAuthorization()
    }

    public func next() async -> Incoming? {
        await nextMessage()
    }

    public func send(_ message: Outgoing) async {
        await sendMessage(message)
    }

    public func close(saying last: Outgoing? = nil) async {
        await closeLine(last)
    }
}

public struct WordLineTiming: Sendable {
    public static let beat = Duration.seconds(2)
    public static let longestSilence = Duration.seconds(6)
    static let longestClose = Duration.seconds(1)

    let clock: any Clock<Duration>

    public init(clock: any Clock<Duration> = ContinuousClock()) {
        self.clock = clock
    }
}

actor WordLineLink<Outgoing: WordLineMessage, Incoming: WordLineMessage> {
    private static var maxCiphertextBytes: Int {
        WordLineLimits.maxMessageBytes + CipherState.tagByteCount
    }

    private enum Phase {
        case open, closing, closed
    }

    private let channel: any HostSessionWireChannel
    private let timing: WordLineTiming
    private let isAllowed: @Sendable () async -> Bool
    private var transport: TransportSession
    private var phase = Phase.open
    private var outbox = WordLineBox<Outgoing>()
    private var inbox = WordLineBox<Incoming>()
    private var latest: Outgoing?
    private var readers: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var writer: CheckedContinuation<Void, Never>?
    private var silence: Task<Void, Never>?
    private let isAborted = Mutex(false)

    init(
        channel: any HostSessionWireChannel,
        transport: TransportSession,
        timing: WordLineTiming = WordLineTiming(),
        isAllowed: @escaping @Sendable () async -> Bool = { true }
    ) {
        self.channel = channel
        self.transport = transport
        self.timing = timing
        self.isAllowed = isAllowed
    }

    nonisolated var line: WordLine<Outgoing, Incoming> {
        WordLine(
            next: { await self.next() },
            send: { await self.send($0) },
            close: { await self.close(saying: $0) },
            isAuthorized: { self.isAborted.withLock { !$0 } }
        )
    }

    func run() async {
        limitSilence()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.read() }
            group.addTask { await self.write() }
            await group.waitForAll()
        }
    }

    func next() async -> Incoming? {
        while !Task.isCancelled {
            if let message = inbox.take() {
                return message
            }
            guard phase == .open else {
                return nil
            }
            let id = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { readers[id] = $0 }
            } onCancel: {
                Task { await self.wakeReader(id) }
            }
        }
        return nil
    }

    func send(_ message: Outgoing) {
        guard phase == .open else {
            return
        }
        outbox.put(message)
        wakeWriter()
    }

    func close(saying last: Outgoing?) async {
        guard phase == .open else {
            if phase == .closing, let last, !outbox.waiting.isEmpty { outbox.put(last) }
            return
        }
        guard let last else {
            return await abort()
        }
        outbox.put(last)
        phase = .closing
        wakeWriter()
        wakeReaders()
        silence?.cancel()
        silence = Task { [timing] in
            guard await (try? timing.clock.sleep(for: WordLineTiming.longestClose)) != nil else { return }
            await self.end()
        }
    }

    func abort() async {
        isAborted.withLock { $0 = true }
        inbox = WordLineBox()
        await end()
    }

    private func end() async {
        guard phase != .closed else {
            return
        }
        phase = .closed
        silence?.cancel()
        wakeWriter()
        wakeReaders()
        await channel.close()
    }

    private func read() async {
        while phase != .closed {
            do throws(NetworkAdapterError) {
                let ciphertext = try await channel.readEncryptedFrame(maxCiphertextBytes: Self.maxCiphertextBytes)
                let isAllowed = await isAllowed()
                guard phase == .open else {
                    continue
                }
                guard isAllowed, let message = decrypt(ciphertext) else {
                    return await abort()
                }
                limitSilence()
                inbox.put(message)
                wakeReaders()
            } catch {
                return await end()
            }
        }
    }

    private func write() async {
        while phase != .closed {
            guard let message = outbox.take() else {
                guard phase == .open else {
                    return
                }
                await waitForWork()
                continue
            }
            let isAllowed = await isAllowed()
            guard phase != .closed else {
                return
            }
            guard isAllowed, let ciphertext = encrypt(message) else {
                return await abort()
            }
            latest = message
            guard await (try? channel.sendEncryptedFrame(ciphertext, performAuthorizedSubmit: nil)) == true else {
                return await end()
            }
        }
    }

    private func waitForWork() async {
        let beat = Task { [timing] in
            guard await (try? timing.clock.sleep(for: WordLineTiming.beat)) != nil else { return }
            self.repeatLatest()
        }
        await withCheckedContinuation { writer = $0 }
        beat.cancel()
    }

    private func repeatLatest() {
        if let latest, phase == .open, outbox.waiting.isEmpty {
            outbox.put(latest)
        }
        wakeWriter()
    }

    private func limitSilence() {
        silence?.cancel()
        silence = Task { [timing] in
            guard await (try? timing.clock.sleep(for: WordLineTiming.longestSilence)) != nil else { return }
            await self.end()
        }
    }

    private func encrypt(_ message: Outgoing) -> Data? {
        (try? message.encode()).flatMap { try? transport.encrypt($0) }
    }

    private func decrypt(_ ciphertext: Data) -> Incoming? {
        (try? transport.decrypt(ciphertext)).flatMap { try? Incoming.decode($0) }
    }

    private func wakeWriter() {
        writer?.resume()
        writer = nil
    }

    private func wakeReader(_ id: UUID) {
        readers.removeValue(forKey: id)?.resume()
    }

    private func wakeReaders() {
        let waiting = readers.values
        readers = [:]
        waiting.forEach { $0.resume() }
    }
}
