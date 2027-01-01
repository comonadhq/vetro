import AccessibilityReader
import AskEngine
import Commander
import CoreProtocol

extension DesktopAsk {
    func runsUnasked(on mac: HostSessionController) -> Bool {
        let services = mac.ask.services
        guard services.preferences.approval == .destructive, !services.link.isPending,
              !services.assistant.showOnly, talk.isTrusted, !talk.isHeardByPhone else { return false }
        if services.voiceprint.isEnabled, talk.isFromVoice {
            return talk.isSpeakerVerified
        }
        return true
    }

    func promise(on mac: HostSessionController) -> String {
        (runsUnasked(on: mac) ? mac.ask.services.preferences.approval : .every).promise
    }

    func check(_ hand: DesktopHand) {
        if hand.source == .program { talk.isTrusted = false }
    }

    func proceed(on mac: HostSessionController) async {
        guard runsUnasked(on: mac), !isHearing else { return }
        switch phase {
        case .suggestion where layout != nil || isRulePlan: await acceptSuggestion(on: mac)
        case .ended(.alreadySet), .window(_, restore: true):
            if !remaining.isEmpty { await next(on: mac) }
        default:
            if awaitsApproval, isKnownStep { await approveShown(on: mac) }
        }
    }

    func takeBack(on mac: HostSessionController) async {
        guard runsUnasked(on: mac), remaining.isEmpty, case let .window(move, true) = phase else { return }
        await placeWindow(move, restore: true, on: mac)
    }

    private var isRulePlan: Bool { request?.appPlan != nil && request?.generationProvider == nil }

    var isKnownStep: Bool {
        guard request?.isGuess != true, !rawChordSteps.contains(number) else { return false }
        switch phase {
        case .bringForward, .focus, .window, .scroll: return true
        case let .site(site): return request?.link == nil && site.url.query() == nil && currentScope == nil
        case let .menuReview(row):
            return AskFinder.canRunUnasked(row.command)
                || SkillBook.knows(row.command.title, for: .runMenu, in: row.command.app.value)
        case let .review(control, action, _):
            guard let look = request?.look else { return false }
            let isKnown = SkillBook.knows(control.name, for: .press, in: look.reading.app.bundleID.value)
            return AskFinder.canRunUnasked(action, on: control, in: look.reading, isKnown: isKnown)
                || CalculatorTask.isKey(control, in: look)
        default: return false
        }
    }
}

extension DesktopPreferences {
    func change(to choice: Approval, by hand: DesktopHand, on mac: HostSessionController) -> Bool {
        guard choice == .every || hand.source != .program else { return false }
        mac.interruptAsk(.stopped)
        approval = choice
        return true
    }
}
