import CoreProtocol
import Foundation
import NetworkAdapters
import Observation

@MainActor
@Observable
final class LentMicrophone {
    enum End: Equatable {
        case voice(DictationBackendError)
        case mac(MacEar.End)
        case refused(WordLineAnswer.Refusal)
        case askStayedOff
        case lost
    }

    enum Phase: Equatable {
        case off
        case dialing
        case askIsOff
        case starting
        case listening(MacEar.Show)
        case ended(End)
    }

    typealias LineOpening = @MainActor (WorkspaceStore, PairedHostRecord) async -> WordLineAnswer

    static let longestWait = Duration.seconds(60)

    private(set) var phase = Phase.off
    private(set) var words = ""
    private(set) var speaksEnglish = true
    @ObservationIgnored var openEar: any EarOpening = LongEar()
    @ObservationIgnored var openLine: LineOpening = { await $0.openWordLine(to: $1) }
    @ObservationIgnored private var lend: Lend?
    @ObservationIgnored private var closing: [Lend] = []

    var isRunning: Bool {
        lend != nil
    }

    var isOpen: Bool {
        if case .listening = phase { true } else { false }
    }

    func start(on mac: PairedHostRecord, in store: WorkspaceStore) {
        guard lend == nil else {
            return
        }
        let lend = Lend(store: store)
        self.lend = lend
        (phase, words) = (.dialing, "")
        store.holdScreen(for: .microphone, true)
        lend.work = Task { await run(lend, on: mac, in: store) }
    }

    func stop() {
        guard let lend else {
            return
        }
        leave(lend, for: .off)
        track(lend) { await lend.finish() }
    }

    func leftApp() {
        end(.voice(.ended(.backgrounded)))
    }

    func endWithoutPlan() -> Bool {
        for lend in closing {
            lend.work?.cancel()
            close(lend, saying: .left)
        }
        guard let lend, lend.hasPlan else {
            return false
        }
        silence(lend, for: .off, saying: .left)
        return true
    }

    private func end(_ end: End) {
        if let lend { silence(lend, for: .ended(end), saying: end.news) }
    }

    private func silence(_ lend: Lend, for next: Phase, saying news: PhoneWords.End?) {
        leave(lend, for: next)
        lend.opening?.cancel()
        track(lend) { await lend.close(saying: news) }
    }

    private func track(_ lend: Lend, untilClosed end: @escaping @MainActor () async -> Void) {
        closing.append(lend)
        lend.work = Task {
            await end()
            closing.removeAll { $0 === lend }
        }
    }

    private func close(_ lend: Lend, saying news: PhoneWords.End?) {
        lend.opening?.cancel()
        Task { await lend.close(saying: news) }
    }

    private func leave(_ lend: Lend, for next: Phase) {
        self.lend = nil
        phase = next
        lend.limit?.cancel()
        lend.work?.cancel()
        lend.store?.holdScreen(for: .microphone, false)
    }

    private func run(_ lend: Lend, on mac: PairedHostRecord, in store: WorkspaceStore) async {
        guard await store.hasPlanToStart(isStillWanted: { self.lend === lend }) else {
            if self.lend === lend { leave(lend, for: .off) }
            return
        }
        guard self.lend === lend else {
            return
        }
        lend.hasPlan = true
        await store.endSessionBeforeLending()
        guard self.lend === lend else {
            return
        }
        switch await openLine(store, mac) {
        case let .refused(refusal):
            if self.lend === lend { end(.refused(refusal)) }
        case let .open(line):
            guard self.lend === lend else {
                return await line.close()
            }
            lend.line = line
            await line.send(.prepares)
            await follow(lend, on: line, in: store)
        }
    }

    private func follow(_ lend: Lend, on line: WordLine<PhoneWords, MacEar>, in store: WorkspaceStore) async {
        while let message = await line.next(), self.lend === lend {
            let before = (lend.rules.show, lend.rules.sentence)
            for effect in lend.rules.hear(message) {
                switch effect {
                case let .openMicrophone(language):
                    speaksEnglish = Locale(identifier: language).language.languageCode == .english
                    lend.opening = Task { await openMicrophone(lend, in: language, on: line, of: store) }
                case .cut:
                    words = ""
                    await lend.ear?.cut(to: lend.rules.sentence)
                case .drop:
                    words = ""
                    await lend.ear?.drop(to: lend.rules.sentence)
                case let .closed(reason):
                    return end(.mac(reason))
                }
            }
            if before != (lend.rules.show, lend.rules.sentence) { show(lend, in: store) }
        }
        if self.lend === lend { end(.lost) }
    }

    private func openMicrophone(
        _ lend: Lend,
        in language: String,
        on line: WordLine<PhoneWords, MacEar>,
        of store: WorkspaceStore
    ) async {
        let answer = await store.askForMicrophone(with: store.dictationBackend) { $0.isSceneActive }
        guard self.lend === lend else {
            return
        }
        do throws(DictationBackendError) {
            switch answer {
            case .granted: break
            case .microphoneDenied: throw .permissionDenied
            case .left: throw .ended(.backgrounded)
            }
            let ready = try await store.dictationBackend.catalog().ready(for: language)
            let ear = try await openEar.open(ready) { [weak self, weak store] in
                self?.lend === lend && store?.isSceneActive == true
            }
            guard self.lend === lend else {
                return await ear.close()
            }
            lend.ear = ear
            await line.send(.listens)
            show(lend, in: store)
            await pass(ear.events, of: lend, on: line, in: store)
        } catch {
            if self.lend === lend { end(.voice(error)) }
        }
    }

    private func pass(
        _ events: AsyncStream<EarEvent>,
        of lend: Lend,
        on line: WordLine<PhoneWords, MacEar>,
        in store: WorkspaceStore
    ) async {
        for await event in events where !Task.isCancelled {
            switch event {
            case let .words(heard):
                await line.send(.hears(heard))
                guard self.lend === lend else {
                    continue
                }
                if heard.sentence == lend.rules.sentence { words = heard.text }
                show(lend, in: store)
            case let .ended(reason):
                if self.lend === lend { end(.voice(.ended(reason))) }
            }
        }
    }

    private func show(_ lend: Lend, in store: WorkspaceStore) {
        guard self.lend === lend, let shown = lend.rules.show else {
            return
        }
        lend.limit?.cancel()
        if shown == .askIsOff {
            phase = .askIsOff
            limit(lend, to: Self.longestWait, in: store, then: .askStayedOff)
        } else if lend.ear == nil {
            phase = .starting
        } else {
            phase = .listening(shown)
            guard shown != .working else {
                return
            }
            limit(lend, to: VoiceTiming.longestQuiet, in: store, then: .voice(.ended(.quiet)))
        }
    }

    private func limit(_ lend: Lend, to time: Duration, in store: WorkspaceStore, then end: End) {
        let clock = store.productivityConfig.voiceClock
        lend.limit = Task { [weak self] in
            guard await (try? clock.sleep(for: time)) != nil, let self, self.lend === lend else {
                return
            }
            self.end(end)
        }
    }
}

@MainActor
private final class Lend {
    weak var store: WorkspaceStore?
    var hasPlan = false
    var rules = PhoneWordLine()
    var line: WordLine<PhoneWords, MacEar>?
    var ear: (any OpenEar)?
    var work: Task<Void, Never>?
    var opening: Task<Void, Never>?
    var limit: Task<Void, Never>?

    init(store: WorkspaceStore) {
        self.store = store
    }

    func finish() async {
        rules.end()
        guard let ear, let line else {
            return await close(saying: .stopped)
        }
        let deadline = Task {
            guard await (try? Task.sleep(for: VoiceTiming.longestFinish)) != nil else { return }
            await ear.close()
        }
        await ear.finish()
        await opening?.value
        deadline.cancel()
        guard !Task.isCancelled else {
            return
        }
        await line.close(saying: .closed(.stopped))
    }

    func close(saying news: PhoneWords.End?) async {
        rules.end()
        opening?.cancel()
        await ear?.close()
        await line?.close(saying: news.map(PhoneWords.closed))
    }
}

private extension LentMicrophone.End {
    var news: PhoneWords.End? {
        switch self {
        case .voice(.ended(.quiet)): .quiet
        case .voice(.ended(.backgrounded)): .left
        case .voice: .noMicrophone
        case .mac(.lookAtMac), .askStayedOff: .stopped
        case .mac, .refused, .lost: nil
        }
    }
}

private extension DictationCatalog {
    func ready(for language: String) throws(DictationBackendError) -> String {
        switch earLanguage(for: language) {
        case let .installed(name): name
        case let .needsDownload(name): throw .needsDownload(name)
        case .unknown: throw .unsupportedLocale
        }
    }
}

extension WorkspaceStore {
    var lentMicrophone: LentMicrophone {
        productivity.lentMicrophone
    }

    func canLendMicrophone(to mac: PairedHostRecord) -> Bool {
        !isSample && !connectionState.isConnected && !failoverStatus.isReconnecting && !isWaitingForNetwork(of: mac)
    }

    func endLendingWithoutPlan() {
        if planAccess == .needsPlan, lentMicrophone.endWithoutPlan() { openPlanPage() }
    }

    func endSessionBeforeLending() async {
        if connectionState != .disconnected || failoverStatus != .idle || activeConnectToken != nil {
            await disconnect(reason: "lending the microphone")
        }
    }

    private func waitForTailnetInForeground() async -> Bool {
        guard tailnetPresence == .foreground, !Task.isCancelled else {
            return false
        }
        return await prepareBackgroundTailnetLeaseIfNeeded(leaseAcquired: PowerLeaseFlag())
    }

    func openWordLine(to mac: PairedHostRecord) async -> WordLineAnswer {
        guard let key = try? identityStore.loadExistingStaticKey(), let macKey = try? mac.noisePublicKey() else {
            return .refused(.noAnswer)
        }
        let dials = makeTailnetDials()
        let client = WordLineClient(
            clientStaticKey: key,
            hostAddressResolver: hostAddressResolver,
            tailnetDialEndpoint: { [weak self] route in
                guard await self?.waitForTailnetInForeground() == true else {
                    return nil
                }
                return await dials.dialEndpoint(for: route)
            },
            nearbyMacs: searchNearbyMacs
        )
        let answer = await client.open(
            routes: mac.routesInUse(hasTailscaleSignIn: tailnetSettings.hasStoredSignIn),
            hostPublicKey: macKey
        )
        guard case let .open(line) = answer else {
            await dials.end()
            return answer
        }
        return .open(WordLine(
            next: { await line.next() },
            send: { await line.send($0) },
            close: { news in
                await line.close(saying: news)
                await dials.end()
            }
        ))
    }
}
