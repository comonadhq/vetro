import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization
import TransportCore
@testable import VetroClient

final class FakeWordLine: Sendable {
    private struct State {
        var sent: [PhoneWords] = []
        var log: [String] = []
        var isClosed = false
        var goodbye: PhoneWords?
        var holdsGoodbye = false
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())
    private let messages: AsyncStream<MacEar>
    private let input: AsyncStream<MacEar>.Continuation

    init() {
        (messages, input) = AsyncStream.makeStream()
    }

    var sent: [PhoneWords] {
        state.withLock { $0.sent }
    }

    var log: [String] {
        state.withLock { $0.log }
    }

    var isClosed: Bool {
        state.withLock { $0.isClosed }
    }

    var goodbye: PhoneWords? {
        state.withLock { $0.goodbye }
    }

    func holdGoodbye() {
        state.withLock { $0.holdsGoodbye = true }
    }

    func releaseGoodbye() {
        let waiting = state.withLock { state in
            defer { (state.holdsGoodbye, state.waiting) = (false, []) }
            return state.waiting
        }
        for continuation in waiting {
            continuation.resume()
        }
    }

    private func passGoodbye() async {
        await withCheckedContinuation { continuation in
            let isHeld = state.withLock { state in
                if state.holdsGoodbye { state.waiting.append(continuation) }
                return state.holdsGoodbye
            }
            if !isHeld { continuation.resume() }
        }
    }

    func note(_ entry: String) {
        state.withLock { $0.log.append(entry) }
    }

    func say(_ message: MacEar) {
        input.yield(message)
    }

    func show(
        _ show: MacEar.Show, sentence: UInt32 = 1, dropsBefore: UInt32 = 1, language: String = "en-US"
    ) throws {
        try say(.state(MacEar.State(language: language, sentence: sentence, dropsBefore: dropsBefore, show: show)))
    }

    func lose() {
        input.finish()
    }

    var line: WordLine<PhoneWords, MacEar> {
        WordLine(
            next: { [messages] in
                for await message in messages { return message }
                return nil
            },
            send: { [self] message in
                state.withLock { $0.sent.append(message) }
                note("\(message)".components(separatedBy: "(")[0])
            },
            close: { [self] news in
                state.withLock { if !$0.isClosed { $0.goodbye = news } }
                await passGoodbye()
                state.withLock {
                    guard !$0.isClosed else { return }
                    $0.isClosed = true
                    $0.log.append("line closes")
                    if let news = $0.goodbye { $0.sent.append(news) }
                }
                input.finish()
            }
        )
    }
}

final class FakeEar: EarOpening, OpenEar {
    private struct State {
        var opened: [String] = []
        var cuts: [UInt32] = []
        var drops: [UInt32] = []
        var closes = 0
        var failure: DictationBackendError?
        var lastWords: HeardWords?
        var holdsFinish = false
        var isFinishing = false
    }

    let events: AsyncStream<EarEvent>
    private let input: AsyncStream<EarEvent>.Continuation
    private let finalText = AsyncStream<Void>.makeStream()
    private let state = Mutex(State())
    private let line: FakeWordLine

    init(_ line: FakeWordLine) {
        self.line = line
        (events, input) = AsyncStream.makeStream()
    }

    var opened: [String] {
        state.withLock { $0.opened }
    }

    var cuts: [UInt32] {
        state.withLock { $0.cuts }
    }

    var drops: [UInt32] {
        state.withLock { $0.drops }
    }

    var closes: Int {
        state.withLock { $0.closes }
    }

    var isFinishing: Bool {
        state.withLock { $0.isFinishing }
    }

    func fail(with error: DictationBackendError) {
        state.withLock { $0.failure = error }
    }

    func holdLastWords(_ words: HeardWords) {
        state.withLock { $0.lastWords = words }
    }

    func holdFinish() {
        state.withLock { $0.holdsFinish = true }
    }

    func releaseFinish() {
        finalText.continuation.finish()
    }

    func hear(_ text: String, sentence: UInt32 = 1, isFinal: Bool = false) throws {
        try input.yield(.words(HeardWords(sentence: sentence, text: text, isFinal: isFinal)))
    }

    func lose(_ reason: DictationCancellationReason) {
        input.yield(.ended(reason))
        input.finish()
    }

    func open(
        _ language: String,
        isStillAuthorized: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) -> any OpenEar {
        guard await isStillAuthorized() else {
            throw .cancelled
        }
        if let failure = state.withLock(\.failure) {
            throw failure
        }
        state.withLock { $0.opened.append(language) }
        line.note("microphone opens")
        return self
    }

    func cut(to sentence: UInt32) async {
        state.withLock { $0.cuts.append(sentence) }
    }

    func drop(to sentence: UInt32) async {
        state.withLock { $0.drops.append(sentence) }
    }

    func finish() async {
        let isHeld = state.withLock { state in
            state.isFinishing = true
            return state.holdsFinish
        }
        if isHeld {
            for await _ in finalText.stream {}
        }
        if let words = state.withLock(\.lastWords) {
            input.yield(.words(words))
        }
        await close()
    }

    func close() async {
        let isFirst = state.withLock { state in
            state.closes += 1
            return state.closes == 1
        }
        if isFirst { line.note("microphone closes") }
        input.finish()
    }
}

@MainActor
struct LendingPhone {
    let phone: SessionPhone
    let backend: FakeDictationBackend
    let clock: ClientManualClock
    let line: FakeWordLine
    let ear: FakeEar

    var store: WorkspaceStore {
        phone.store
    }

    var microphone: LentMicrophone {
        phone.store.lentMicrophone
    }

    static func start(
        hasPlan: Bool = true,
        answer: WordLineAnswer.Refusal? = nil,
        billing: any StoreKitBillingClient = CountingStoreKitClient()
    ) async throws -> Self {
        let (backend, clock, line) = (FakeDictationBackend(), ClientManualClock(), FakeWordLine())
        let phone = try await SessionPhone.start(
            hasPlan: hasPlan,
            doubles: SessionPhoneDoubles(billing: billing, dictation: backend, voiceClock: clock)
        )
        let ear = FakeEar(line)
        phone.store.lentMicrophone.openEar = ear
        phone.store.lentMicrophone.openLine = { _, _ in
            line.note("dial")
            return answer.map(WordLineAnswer.refused) ?? .open(line.line)
        }
        return Self(phone: phone, backend: backend, clock: clock, line: line, ear: ear)
    }

    func lend() {
        microphone.start(on: phone.studio, in: store)
    }

    func listen() async throws {
        lend()
        try line.show(.listening)
        try await wait(for: .listening(.listening))
    }

    func wait(for phase: LentMicrophone.Phase) async throws {
        try await phone.wait("\(phase), not \(microphone.phase)") { microphone.phase == phase }
    }

    func waitForTheEnd() async throws {
        try await phone.wait("the line closes") { line.isClosed }
    }
}
