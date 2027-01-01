import AccessibilityReader
import AppKit
import Commander
import CoreProtocol
import Foundation
import Observation
import Synchronization

@MainActor
@Observable
final class DesktopTalk {
    struct Planned: Equatable {
        let words: String
        var capability: Capability?
        var scope: SkillScope?
        var isRawChord = false

        init(_ step: PlannedStep) {
            words = step.call.words
            capability = step.call.capability
            scope = step.scope
        }

        init(said words: String) {
            self.words = words
        }

        init(said words: String, isRawChord: Bool) {
            self.words = words
            self.isRawChord = isRawChord
        }
    }

    struct Probe: Equatable {
        let words: String
        let isExact: Bool
    }

    struct SuppressedEcho: Equatable {
        let text: String
        let expiresAt: ContinuousClock.Instant
    }

    final class TextEditEpoch: Sendable {
        private let count = Mutex<UInt64>(0)
        var value: UInt64 { count.withLock { $0 } }
        func bump() { count.withLock { $0 &+= 1 } }
    }

    struct TextUndoTarget {
        let window: ScreenLook.WindowReference?
        let element: AccessibilityElement
        let fieldName: String
        let expectedState: FieldEditState
        let editEpoch: UInt64
    }

    enum UndoTarget {
        case windowMove(PreparedWindowMove)
        case appSwitch(fromBundleID: String)
        case scroll(window: AccessibilityElement?, start: Double, target: Double)
        case toggle(
            window: ScreenLook.WindowReference?,
            element: AccessibilityElement,
            controlName: String,
            expectedOn: Bool
        )
        case textAppend(TextUndoTarget)
    }

    struct FrozenTarget {
        var id = UUID()
        let snapshot: GroundingSnapshot
        var focusedWindow: AccessibilityElement?
        var windowReference: ScreenLook.WindowReference?
        var question: AccessibilityElement?
        var controlElement: AccessibilityElement?
        var controlKind: AskTargetKind?
        var finderSelection: [URL] = []
        var finderSelectionTooMany = false
        var hasFinderSelection = false
        var isResolved = false
    }

    static let longestQuiet = VoiceTiming.longestQuiet
    static let longestSilence = Duration.seconds(15)
    static let longestFinish = VoiceTiming.longestFinish
    static let rest = Duration.milliseconds(700)
    static let speechUntrustedTail = Duration.milliseconds(3100)

    let ear = AskDraft()
    let recorder = DesktopSkillRecorder()
    var conversation = Conversation() { didSet { forgetLater() } }
    var undo = UndoLedger()
    private var undoSteps: [UndoStep] = []
    private var step = 0
    var undoTargets: [UndoTarget] { undoSteps.map(\.target) }
    @ObservationIgnored let textEditCounter = TextEditEpoch()
    @ObservationIgnored var textEditMonitor: Any?
    var recentSpeech: SpeechEchoFilter.RecentSpeech?
    var lastSpeechEndedAt: ContinuousClock.Instant?
    var heardDuringSpeech = false
    var suppressedEchoReply: SuppressedEcho?
    var pendingRawChordSteps: Set<Int> = []
    var frozenTarget: FrozenTarget?
    var grounding: GroundingSnapshot? { frozenTarget?.snapshot }
    var pendingFileChoices: [NamedTargetCandidate] = []
    var pendingFileChoicesComplete = true
    var guideRequested = false
    @ObservationIgnored weak var guidePressedRequest: DesktopAsk.Request?
    var doubleEscape = DoubleEscapeGuard()
    var quietLimit = Conversation.longestPause
    var isOn = false
    @ObservationIgnored private var wish = UUID()
    @ObservationIgnored var earFront: FrontApp?
    var prompt = MicrophonePrompt.none
    var hasListened = false
    var closingSince: ContinuousClock.Instant?
    var longestDictation = Duration.seconds(120)
    var isSpoken = false
    var isFromVoice = false
    var isSpeakerVerified = false
    var isTrusted = false
    private(set) var phone: String?
    var hasPhoneMicrophone = false
    @ObservationIgnored private var tellPhone: (@MainActor (MacEar.End) -> Void)?
    var isHeardByPhone = false
    var isPhoneRequest = false
    var phoneDraft = PhoneDraft.none
    var phoneMemory = PhoneMemory()
    var handWords: Set<String> = []
    var isUndoing = false
    var pendingUndoCommit = false
    var halts = 0
    var waiting = 0
    var notice: Notice?
    var understood: [String] = []
    var planned: [Planned] = []
    var drafted: [Planned] = []
    var lastMove: PreparedWindowMove? {
        for target in undoTargets.reversed() {
            if case let .windowMove(move) = target { return move }
        }
        return nil
    }

    var heard = ""
    var probe: Probe?
    var lastHeard = ContinuousClock.now
    var changedAt = ContinuousClock.now
    private(set) var apps = AppNames.none
    @ObservationIgnored var namesReadAt: ContinuousClock.Instant?
    @ObservationIgnored var loop: Task<Void, Never>?
    @ObservationIgnored private var idle: Task<Void, Never>?
    @ObservationIgnored private var securityWatch: Task<Void, Never>?
    @ObservationIgnored var groundingTask: Task<Void, Never>?
    @ObservationIgnored var catalog: @Sendable () async -> [String] = { [] }
    @ObservationIgnored var pointerProvider: (@MainActor () -> (
        point: GroundingPoint,
        movedAt: ContinuousClock.Instant
    )?)?
    @ObservationIgnored var fileSearch: HostFileSearchPort = .live
    @ObservationIgnored var finderSelection: HostFinderSelectionPort = .live

    func makeWish() -> @MainActor () -> Bool {
        let mine = UUID()
        wish = mine
        return { [weak self] in self?.wish == mine }
    }

    func dropWish() { wish = UUID() }

    func hearPhone(_ name: String, telling end: @escaping @MainActor (MacEar.End) -> Void = { _ in }) {
        (phone, tellPhone, isHeardByPhone, hasPhoneMicrophone) = (name, end, true, true)
    }

    func noteSpeech(isTrusted: Bool, isByPhone: Bool) {
        if !isTrusted { self.isTrusted = false }
        if isByPhone { isHeardByPhone = true }
    }

    func leavePhone(telling end: MacEar.End = .stopped) {
        let tell = tellPhone
        (phone, tellPhone, hasPhoneMicrophone) = (nil, nil, false)
        tell?(end)
    }

    func clearGrounding() {
        groundingTask?.cancel()
        groundingTask = nil
        frozenTarget = nil
    }

    func watchSecurityBoundaries(on mac: HostSessionController) {
        guard securityWatch == nil, !undo.isEmpty || !conversation.turns.isEmpty else { return }
        securityWatch = Task { [weak self, weak mac, waits = mac.ask.services.desktop.waits] in
            defer { self?.securityWatch = nil }
            while await (try? waits.watch(.milliseconds(150))) != nil {
                guard !Task.isCancelled, let self, let mac else { return }
                if self.undo.isEmpty, self.conversation.turns.isEmpty { return }
                if !mac.ask.isOn || mac.activeSessionID != nil || mac.currentInputBlock != nil {
                    self.forgetAll()
                    return
                }
            }
        }
    }

    func recordUndoEntry(_ entry: UndoLedger.Entry, target: UndoTarget, on mac: HostSessionController) {
        undo.record(entry)
        undoSteps.append(UndoStep(target: target, turn: openTurn, step: step))
        if undoSteps.count > UndoLedger.maximum {
            undoSteps.removeFirst(undoSteps.count - UndoLedger.maximum)
        }
        syncTextEditMonitor()
        watchSecurityBoundaries(on: mac)
    }

    func recordWindowMove(
        _ move: PreparedWindowMove, app: MenuApp, spot: WindowSpot, on mac: HostSessionController
    ) {
        let place = UndoLedger.Place(app: app.name, bundleID: app.bundleID.value)
        recordUndoEntry(.windowMove(place, spot: spot), target: .windowMove(move), on: mac)
    }

    func peekUndoTarget() -> (entry: UndoLedger.Entry, target: UndoTarget)? {
        guard let entry = undo.latest, let target = undoTargets.last else { return nil }
        return (entry, target)
    }

    func commitUndoEntry() {
        pendingUndoCommit = false
        _ = undo.commitUndo()
        if let taken = undoSteps.popLast(), taken.turn != nil, taken.step == step { step -= 1 }
        syncTextEditMonitor()
    }

    func discardUndoEntry() {
        pendingUndoCommit = false
        _ = undo.commitUndo()
        _ = undoSteps.popLast()
        syncTextEditMonitor()
    }

    func clearUndoHistory() {
        pendingUndoCommit = false
        isUndoing = false
        undo.clear()
        undoSteps.removeAll()
        syncTextEditMonitor()
        if conversation.turns.isEmpty {
            securityWatch?.cancel()
            securityWatch = nil
        }
    }

    func isRested(at now: ContinuousClock.Instant = .now) -> Bool {
        changedAt.duration(to: now) >= Self.rest
    }

    func hear(_ spoken: String) {
        heard = spoken
        lastHeard = .now
        if notice == .sayAgain { notice = nil }
    }

    func forgetPicture() {
        if notice == .noPicture { notice = nil }
    }

    var hasNews: Bool {
        isOn || notice != nil || undoableTurn != nil || conversation.turns.count > 1
            || conversation.turns.last?.understood != nil
    }

    func refreshNames(from running: [OpenAppProcess]) async {
        let open = running.map(\.name)
        if apps.names.isEmpty { apps = AppNames(open, browser: Self.browser) }
        if let namesReadAt, namesReadAt.duration(to: .now) < .seconds(60) { return }
        namesReadAt = .now
        apps = await AppNames(open + catalog(), browser: Self.browser)
    }

    func use(_ names: AppNames) {
        apps = names
        namesReadAt = .now
    }

    func forgetRequest() {
        understood = []
        planned = []
        drafted = []
        pendingRawChordSteps = []
        heard = ""
    }

    private func forgetLater() {
        idle?.cancel()
        guard !conversation.turns.isEmpty else { return }
        idle = Task { [weak self, quietLimit] in
            guard await (try? Task.sleep(for: quietLimit)) != nil else { return }
            self?.clearUndoHistory()
            self?.recentSpeech = nil
            self?.lastSpeechEndedAt = nil
            self?.heardDuringSpeech = false
            self?.suppressedEchoReply = nil
            self?.clearGrounding()
            self?.pendingFileChoices = []
            self?.pendingFileChoicesComplete = true
            self?.conversation.clear()
        }
    }

    func forgetAll() {
        halts += 1
        isFromVoice = false
        isSpeakerVerified = false
        recorder.cancel()
        forgetRequest()
        clearGrounding()
        pendingFileChoices = []
        pendingFileChoicesComplete = true
        guideRequested = false
        if notice?.isAboutVoice != true { notice = nil }
        clearUndoHistory()
        recentSpeech = nil
        lastSpeechEndedAt = nil
        heardDuringSpeech = false
        suppressedEchoReply = nil
        conversation.clear()
    }

    private static var browser: String? {
        guard let page = URL(string: "https://example.org"),
              let app = NSWorkspace.shared.urlForApplication(toOpen: page) else { return nil }
        return app.deletingPathExtension().lastPathComponent
    }
}

extension DesktopTalk {
    enum WatchLearnOrigin: Equatable {
        case typed(trusted: Bool)
        case phone
        case voice(verified: Bool, trusted: Bool)

        func permits(voiceprintEnabled: Bool) -> Bool {
            switch self {
            case let .typed(trusted): trusted
            case .phone: false
            case let .voice(verified, trusted): trusted && (!voiceprintEnabled || verified)
            }
        }
    }
}

extension DesktopTalk {
    private struct UndoStep {
        let target: UndoTarget
        let turn: Conversation.Turn.ID?
        let step: Int
    }

    var undoableTurn: Conversation.Turn.ID? {
        guard !undo.isEmpty, let last = conversation.turns.last, last.result == .done,
              let latest = undoSteps.last, latest.turn == last.id, latest.step == step else { return nil }
        return last.id
    }

    private var openTurn: Conversation.Turn.ID? {
        conversation.turns.last.flatMap { $0.result == nil ? $0.id : nil }
    }

    func beginStep() {
        forgetPicture()
        if openTurn != nil { step += 1 }
    }

    func repeatStep() {
        if openTurn != nil { step -= 1 }
    }
}

extension DesktopTalk {
    var currentTextEditEpoch: UInt64 {
        textEditCounter.value
    }

    func noteInterveningFieldEdit() {
        textEditCounter.bump()
    }

    func syncTextEditMonitor() {
        let needsMonitor = undoTargets.contains {
            if case .textAppend = $0 { true } else { false }
        }
        guard needsMonitor else {
            if let monitor = textEditMonitor {
                NSEvent.removeMonitor(monitor)
                textEditMonitor = nil
            }
            return
        }
        guard textEditMonitor == nil else { return }
        let counter = textEditCounter
        textEditMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown]
        ) { event in
            if event.type == .keyDown,
               event.keyCode == 53 || DesktopShortcut.isAskKey(event.keyCode, with: event.modifierFlags) { return }
            counter.bump()
        }
    }
}

struct DoubleEscapeGuard: Equatable, Sendable {
    static let window = Duration.seconds(1)
    private var lastPress: ContinuousClock.Instant?

    mutating func registerPress(at now: ContinuousClock.Instant = .now) -> Bool {
        defer { lastPress = now }
        guard let lastPress, lastPress.duration(to: now) <= Self.window else { return false }
        self.lastPress = nil
        return true
    }

    mutating func reset() {
        lastPress = nil
    }
}

struct DesktopHand {
    enum Source: Equatable {
        case hardware, assistive, program
    }

    static let refusal = "Vetro refused a click that a program sent."
    static let eventLife: TimeInterval = 2

    let source: Source

    init(_ source: Source) {
        self.source = source
    }

    @MainActor
    init(event: NSEvent? = NSApp.currentEvent, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let space = NSWorkspace.shared
        source = Self.sender(
            of: event, now: now, hasAssistant: space.isVoiceOverEnabled || space.isSwitchControlEnabled
        )
    }

    static func sender(of event: NSEvent?, now: TimeInterval, hasAssistant: Bool) -> Source {
        let pressed: Set<NSEvent.EventType> = [.leftMouseDown, .leftMouseUp, .keyDown, .keyUp]
        let last = event.flatMap { pressed.contains($0.type) ? $0.cgEvent : nil }
        if let last, last.getIntegerValueField(.eventSourceUnixProcessID) != 0 {
            return .program
        }
        if last != nil, let event, now - event.timestamp < eventLife {
            return .hardware
        }
        return hasAssistant ? .assistive : .program
    }
}
