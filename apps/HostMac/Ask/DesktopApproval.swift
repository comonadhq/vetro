import AccessibilityReader
import AskEngine
import Commander
import CoreProtocol

extension DesktopAsk {
    func runsUnasked(on mac: HostSessionController) -> Bool {
        let services = mac.ask.services
        return services.preferences.approval == .destructive && !services.link.isPending
            && !services.assistant.showOnly && !talk.isFromProgram
    }

    func noteHand(_ hand: DesktopHand) {
        talk.isFromProgram = hand.source == .program
    }

    func proceed(on mac: HostSessionController) async {
        guard runsUnasked(on: mac) else { return }
        switch phase {
        case .suggestion where layout != nil || isRulePlan: await acceptSuggestion(on: mac)
        case .ended(.alreadySet), .window(_, restore: true):
            if !remaining.isEmpty { await next(on: mac) }
        default:
            if awaitsApproval, canTakeBack { await approveShown(on: mac) }
        }
    }

    func takeBack(on mac: HostSessionController) async {
        guard runsUnasked(on: mac), remaining.isEmpty, case let .window(move, true) = phase else { return }
        await placeWindow(move, restore: true, on: mac)
    }

    private var isRulePlan: Bool { request?.appPlan != nil && request?.generationProvider == nil }

    private var canTakeBack: Bool {
        switch phase {
        case .bringForward, .focus, .window, .scroll: return true
        case .site: return request?.link == nil
        case let .menuReview(row):
            return AskFinder.canRunUnasked(row.command)
                || SkillBook.hasMenu(row.command.title, in: row.command.app.value)
        case let .review(control, action, _):
            guard let look = request?.look else { return false }
            return AskFinder.canRunUnasked(action, on: control, in: look.reading)
                || CalculatorTask.isKey(control, in: look)
        default: return false
        }
    }
}
