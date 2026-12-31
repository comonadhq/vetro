import AskEngine
import Commander
import CoreProtocol

extension DesktopAsk {
    var shownRequest: String? {
        guard let turn = talk.conversation.turns.last, turn.result == nil else { return nil }
        return (talk.isFromVoice ? "You said" : "You asked") + " “\(turn.said)”"
    }

    var canChange: Bool {
        guard layout == nil, goals == nil else { return false }
        return switch phase {
        case .review, .menuReview, .bringForward, .focus, .scroll, .site, .window(_, false): true
        default: false
        }
    }

    func escapeKeys(isBarKey: Bool, isTool: Bool = false) -> DesktopEscapeKeys {
        if isBarKey { return .stopsHere }
        guard awaitsApproval else { return .stopsAfterTwo }
        return canPause && !isTool ? .pausesThenStops : .endsStepThenStops
    }

    func stepTitle(_ action: AskAction, on control: ScreenControl) -> String {
        switch action {
        case .press: "Press \(control.name)"
        case .turnOn: "Turn \(control.name) on"
        case .turnOff: "Turn \(control.name) off"
        case .type: "Add this text to \(control.name)"
        }
    }
}

extension DesktopAppTarget {
    var stepTitle: String { needsLaunch ? "Open \(name)" : "Switch to \(name)" }

    var unusualPlace: String {
        let usual = ["/Applications/", "/System/Applications/", "/System/Library/CoreServices/"]
        return usual.contains { path.hasPrefix($0) } ? "" : path
    }
}
