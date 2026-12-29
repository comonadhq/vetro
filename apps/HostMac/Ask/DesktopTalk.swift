import AccessibilityReader
import AppKit
import Commander
import CoreProtocol
import Foundation
import Observation

@MainActor
@Observable
final class DesktopTalk {
    enum Notice: Equatable {
        case approveByHand
        case question(FollowUp.Question)
        case missed(String)
        case unavailable
        case notByHand

        var text: String {
            switch self {
            case .approveByHand: "A voice cannot approve. Click the copper button or press ⌃⇧↩."
            case let .question(question): question.text
            case let .missed(reason): reason
            case .unavailable: "Bring a window to the front that Vetro can use."
            case .notByHand: "Another program sent that click. Use the mouse, the trackpad or the keyboard of this Mac."
            }
        }
    }

    struct Planned: Equatable {
        let words: String
        var capability: Capability?
        var scope: SkillScope?

        init(_ step: PlannedStep) {
            words = step.call.words
            capability = step.call.capability
            scope = step.scope
        }

        init(said words: String) {
            self.words = words
        }
    }

    struct Probe: Equatable {
        let words: String
        let isExact: Bool
    }

    static let longestQuiet = Duration.seconds(45)
    static let rest = Duration.milliseconds(700)

    let ear = AskDraft()
    var conversation = Conversation() { didSet { forgetLater() } }
    var quietLimit = Conversation.longestPause
    var isOn = false
    var isSpoken = false
    var isTrusted = false
    var halts = 0
    var waiting = 0
    var notice: Notice?
    var understood: [String] = []
    var planned: [Planned] = []
    var drafted: [Planned] = []
    var lastMove: PreparedWindowMove?
    var heard = ""
    var probe: Probe?
    var lastHeard = ContinuousClock.now
    var changedAt = ContinuousClock.now
    private(set) var apps = AppNames.none
    private var namesReadAt: ContinuousClock.Instant?
    @ObservationIgnored var loop: Task<Void, Never>?
    @ObservationIgnored private var idle: Task<Void, Never>?
    @ObservationIgnored var catalog: @Sendable () async -> [String] = { [] }

    func isRested(at now: ContinuousClock.Instant = .now) -> Bool {
        changedAt.duration(to: now) >= Self.rest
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
        heard = ""
    }

    private func forgetLater() {
        idle?.cancel()
        guard !conversation.turns.isEmpty else { return }
        idle = Task { [weak self, quietLimit] in
            guard await (try? Task.sleep(for: quietLimit)) != nil else { return }
            self?.lastMove = nil
            self?.conversation.clear()
        }
    }

    func forgetAll() {
        halts += 1
        forgetRequest()
        notice = nil
        lastMove = nil
        conversation.clear()
    }

    private static var browser: String? {
        guard let page = URL(string: "https://example.org"),
              let app = NSWorkspace.shared.urlForApplication(toOpen: page) else { return nil }
        return app.deletingPathExtension().lastPathComponent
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
