import AskEngine
import CoreProtocol
import Foundation

extension DesktopAsk {
    enum Alternative: CaseIterable, Identifiable {
        case explore, read, menus, plan

        var id: Self { self }

        var title: String {
            switch self {
            case .explore: "Show Me Where It Is"
            case .read: "Read This Window"
            case .menus: "Search the Menus"
            case .plan: "Make a Plan"
            }
        }
    }

    func alternatives(on mac: HostSessionController) -> [Alternative] {
        guard canEdit, currentMode == .review || currentMode == .show, !mac.ask.services.link.isPending else {
            return []
        }
        let isOneRequest = currentScope == nil && goals == nil && correction?.steps.count == 1
        return Alternative.allCases.filter { alternative in
            switch alternative {
            case .explore: isOneRequest
            case .read: canFindInWindow
            case .menus: isOneRequest && (try? MenuSearchText(DesktopReading.searchTerms(words))) != nil
            case .plan:
                isOneRequest && currentMode == .review && GoalSeries.parse(words) != nil
                    && mac.ask.services.assistant.provider.canPlanAndExplain
            }
        }
    }

    func take(_ alternative: Alternative, on mac: HostSessionController) async {
        guard alternatives(on: mac).contains(alternative) else { return }
        let request = words
        switch alternative {
        case .read: await findInWindow(on: mac)
        case .explore:
            await repeatRequest(DesktopReading.searchTerms(request), as: .explore, on: mac)
            if case let .choose(controls, _) = phase,
               !controls.contains(where: { $0.name.localizedStandardContains(words) }) { words = "" }
        case .menus: await repeatRequest(DesktopReading.searchTerms(request), as: .menus, on: mac)
        case .plan: await repeatRequest(request, as: .plan, on: mac)
        }
    }

    func onlyPoints(_ request: Request, on mac: HostSessionController) -> Bool {
        currentMode == .show && total == 1 && !isGuideDraft
            && (mac.ask.services.assistant.showOnly
                || mac.ask.services.preferences.guideOnly(request.front.app.bundleID.value))
    }

    private func repeatRequest(_ request: String, as next: Mode, on mac: HostSessionController) async {
        edit(on: mac)
        guard phase == .idle, draftFront != nil else { return }
        talk.forgetRequest()
        talk.notice = nil
        (mode, words) = (next, request)
        await run(on: mac)
    }
}
