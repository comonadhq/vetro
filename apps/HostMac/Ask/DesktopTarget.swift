import AccessibilityReader
import CoreProtocol

enum DesktopTarget: Equatable {
    enum Block: Equatable {
        case askOff
        case session
        case screenLocked
        case passwordField
        case viewOnly
        case sharingStopped
        case screenAccess
        case accessibility
        case oneApp(String)
        case noWindow
        case question
        case protected(String)
        case excluded(String)
    }

    case ready(FrontApp)
    case blocked(Block)
}

extension DesktopTarget.Block {
    init(_ reason: InputBlockReason) {
        self = switch reason {
        case .viewOnly: .viewOnly
        case .accessibilityMissing: .accessibility
        case .screenRecordingMissing: .screenAccess
        case .screenLocked: .screenLocked
        case .passwordField: .passwordField
        case .sharingStopped: .sharingStopped
        }
    }

    private static let questions: Set<String> = [
        "com.apple.UserNotificationCenter", "com.apple.tcc.AuthorizationPromptService", "com.apple.SecurityAgent",
        "com.apple.coreservices.uiagent", "com.apple.CoreLocationAgent", "com.apple.LocalAuthentication.UIAgent",
        "com.apple.accessibility.universalAccessAuthWarn"
    ]

    init(refusing name: String, _ identifier: String) {
        self = if Self.questions.contains(identifier) { .question } else if ProtectedApps.isNeverAsked(identifier) {
            .protected(name)
        } else { .noWindow }
    }

    var endsListening: Bool {
        switch self {
        case .noWindow, .question: false
        case .askOff, .session, .screenLocked, .passwordField, .viewOnly, .sharingStopped, .screenAccess,
             .accessibility, .oneApp, .protected, .excluded: true
        }
    }

    var text: String {
        switch self {
        case .askOff: "Ask is off on this Mac."
        case .session: "Your phone controls this Mac now. Talk to Vetro from there."
        case .screenLocked: "This Mac is locked. Unlock it, then talk."
        case .passwordField: "Voice is off while a password field is open. Close it, then talk."
        case .viewOnly: "View-Only is on, so Vetro changes nothing on this Mac."
        case .sharingStopped: "Sharing stopped on this Mac. Start it again, then talk."
        case .screenAccess: "Vetro needs \(HostFunction.screenRecording.title) for this."
        case .accessibility: "Vetro needs Accessibility to find buttons."
        case let .oneApp(name): "Vetro may not control \(name). Allow it in Accessibility."
        case .noWindow: "Click a window of the app that you want to use, then talk."
        case .question: "macOS has a question. Answer it, then talk."
        case let .protected(name): "Vetro doesn’t work in \(name). Click another window, then talk."
        case let .excluded(name): "You told Vetro to skip \(name)."
        }
    }

    var way: DesktopWayOut? {
        switch self {
        case .askOff, .session, .screenLocked, .passwordField, .noWindow, .question, .protected: nil
        case .viewOnly: .settings(.viewOnly)
        case .sharingStopped: .settings(.sharing)
        case .screenAccess: .access(.screenRecording)
        case .accessibility, .oneApp: .access(.accessibility)
        case .excluded: .skippedApps
        }
    }
}

extension DesktopAsk {
    func target(on mac: HostSessionController) -> DesktopTarget {
        guard mac.ask.isOn else { return .blocked(.askOff) }
        guard mac.activeSessionID == nil else { return .blocked(.session) }
        if let reason = mac.currentInputBlock { return .blocked(DesktopTarget.Block(reason)) }
        guard let front = mac.frontmostAppObserver.frontApp() else { return .blocked(.noWindow) }
        let (name, identifier) = (front.app.name, front.app.bundleID.value)
        guard front.canAsk else { return .blocked(DesktopTarget.Block(refusing: name, identifier)) }
        guard mac.ask.services.preferences.permits(identifier) else { return .blocked(.excluded(name)) }
        guard mac.accessibilityChecker.isAccessibilityTrusted() else { return .blocked(.accessibility) }
        guard mac.accessibilityChecker.canControl(.app(bundleID: identifier)) else { return .blocked(.oneApp(name)) }
        return .ready(front)
    }

    func stays(in front: FrontApp, on mac: HostSessionController) -> Bool {
        let place = target(on: mac)
        let asking = place == .blocked(.question) ? mac.frontmostAppObserver.frontApp()?.processID : nil
        if talk.prompt != .none {
            talk.prompt = talk.prompt.next(mac.ask.services.preferences.microphones.access(), shownBy: asking)
        }
        return place == .ready(front) || asking != nil && talk.prompt != .none
    }

    func availableTarget(on mac: HostSessionController) -> FrontApp? {
        guard case let .ready(front) = target(on: mac) else { return nil }
        return front
    }
}
