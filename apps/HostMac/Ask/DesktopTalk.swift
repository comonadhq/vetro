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
    enum Notice: Equatable {
        case approveByHand
        case question(FollowUp.Question)
        case missed(String)
        case blocked(DesktopTarget.Block)
        case ready
        case toolWaits
        case afterStep
        case notByHand
        case noPicture

        var text: String {
            switch self {
            case .approveByHand: "A voice cannot approve. Click the copper button or press ⌃⇧↩."
            case let .question(question): question.text
            case let .missed(reason): reason
            case let .blocked(block): block.text
            case .ready: "Ready."
            case .toolWaits: "A connected tool waits for your answer. Answer it first, then talk."
            case .afterStep: "Vetro listens again after this step."
            case .noPicture: "macOS gave Vetro no picture of this window."
            case .notByHand: "Another program sent that click. Use the mouse, the trackpad or the keyboard of this Mac."
            }
        }

        var ways: [DesktopWayOut] {
            switch self {
            case let .blocked(block): block.way.map { [$0] } ?? []
            case .ready: [.talk("Talk")]
            case .approveByHand, .question, .missed, .notByHand, .noPicture, .toolWaits, .afterStep: []
            }
        }

        var symbol: String {
            switch self {
            case .approveByHand: "hand.tap"
            case .ready: "checkmark.circle"
            case .question, .missed, .notByHand, .noPicture, .blocked, .toolWaits, .afterStep: "exclamationmark.bubble"
            }
        }
    }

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

    enum WatchLearnOrigin: Equatable {
        case typed
        case voice(verified: Bool, trusted: Bool)

        func permits(voiceprintEnabled: Bool) -> Bool {
            switch self {
            case .typed: true
            case let .voice(verified, trusted): trusted && (!voiceprintEnabled || verified)
            }
        }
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

    static let longestQuiet = Duration.seconds(45)
    static let rest = Duration.milliseconds(700)
    static let speechUntrustedTail = Duration.milliseconds(3100)

    let ear = AskDraft()
    let recorder = DesktopSkillRecorder()
    var conversation = Conversation() { didSet { forgetLater() } }
    var undo = UndoLedger()
    private(set) var undoTargets: [UndoTarget] = []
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
    @ObservationIgnored var earFront: FrontApp?
    var isSpoken = false
    var isFromVoice = false
    var isSpeakerVerified = false
    var isTrusted = false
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
    private var namesReadAt: ContinuousClock.Instant?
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

    func clearGrounding() {
        groundingTask?.cancel()
        groundingTask = nil
        frozenTarget = nil
    }

    func watchSecurityBoundaries(on mac: HostSessionController) {
        guard securityWatch == nil, !undo.isEmpty || !conversation.turns.isEmpty else { return }
        securityWatch = Task { [weak self, weak mac] in
            defer { self?.securityWatch = nil }
            while await (try? Task.sleep(for: .milliseconds(150))) != nil {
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
        undoTargets.append(target)
        if undoTargets.count > UndoLedger.maximum {
            undoTargets.removeFirst(undoTargets.count - UndoLedger.maximum)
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
        if !undoTargets.isEmpty { undoTargets.removeLast() }
        syncTextEditMonitor()
    }

    func discardUndoEntry() {
        commitUndoEntry()
    }

    func clearUndoHistory() {
        pendingUndoCommit = false
        isUndoing = false
        undo.clear()
        undoTargets.removeAll()
        syncTextEditMonitor()
        if conversation.turns.isEmpty {
            securityWatch?.cancel()
            securityWatch = nil
        }
    }

    func isRested(at now: ContinuousClock.Instant = .now) -> Bool {
        changedAt.duration(to: now) >= Self.rest
    }

    func forgetPicture() {
        if notice == .noPicture { notice = nil }
    }

    var hasNews: Bool {
        isOn || notice != nil || conversation.turns.count > 1 || conversation.turns.last?.understood != nil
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
        notice = nil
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
            if event.type == .keyDown {
                let mods = event.modifierFlags.intersection([.control, .option, .command, .shift])
                let isVetroKey = event.keyCode == 53
                    || (mods == [.control, .option] && event.keyCode == 6)
                    || (mods == [.control, .shift] && [9, 36, 49].contains(event.keyCode))
                if isVetroKey { return }
            }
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

    let source: Source

    init(_ source: Source) {
        self.source = source
    }

    @MainActor
    init(event: NSEvent? = NSApp.currentEvent) {
        let pointer: Set<NSEvent.EventType> = [.leftMouseDown, .leftMouseUp, .keyDown, .keyUp]
        guard let event, pointer.contains(event.type), let raw = event.cgEvent else {
            let space = NSWorkspace.shared
            source = space.isVoiceOverEnabled || space.isSwitchControlEnabled ? .assistive : .program
            return
        }
        source = raw.getIntegerValueField(.eventSourceUnixProcessID) == 0 ? .hardware : .program
    }
}
