import AccessibilityReader
import AskEngine
import CoreProtocol
import Foundation

extension DesktopAsk {
    @discardableResult
    func searchMenus(
        _ current: Request,
        on mac: HostSessionController,
        direct: Bool,
        fallback: Bool = false
    ) async -> Bool {
        guard let query = direct ? explicitMenuName ?? menuQuery : menuQuery else {
            finish(.unclear)
            return true
        }
        let result = await current.lookup(query, exact: direct, on: mac)
        guard canContinue(current, on: mac) else { return true }
        switch result {
        case let .matches(matches):
            if fallback, matches.rows.contains(where: { AskFinder.requiresManualMenu($0.command) }) {
                return false
            }
            appIcon = WindowAppIcon.source(processID: current.front.processID, bundleID: matches.app.bundleID.value)
            phase = .menus(matches)
            if direct, matches.rows.count == 1, !matches.hasMore, let row = matches.rows.first, row.isAvailable {
                await reviewMenu(row, on: mac)
            }
        case let .refused(end):
            if fallback, end == .nothingFound { return false }
            finish(end)
        }
        return true
    }

    func reviewMenu(_ row: MenuCommandMatch, on mac: HostSessionController) async {
        guard case let .menus(items) = phase, row.isAvailable, items.rows.contains(row),
              !AskFinder.requiresManualMenu(row.command),
              !mac.ask.services.preferences.guideOnly(row.command.app.value),
              let current = request, !mac.ask.services.assistant.showOnly,
              canContinue(current, on: mac) else { return }
        phase = .looking
        let target = await mac.accessibilityReader.prepare(row.command, in: current.front)
        guard canContinue(current, on: mac) else { return }
        guard case let .ready(press) = target else { return finish(.changed) }
        current.menu = press
        phase = .menuReview(row)
    }

    func approveMenu(on mac: HostSessionController) async {
        guard case let .menuReview(row) = phase, currentMode == .menus || currentMode == .review, let current = request,
              let earlier = current.menu, canContinue(current, on: mac),
              !AskFinder.requiresManualMenu(row.command),
              !mac.ask.services.preferences.guideOnly(row.command.app.value),
              !mac.ask.services.assistant.showOnly else { return }
        beginApprovedStep()
        if case let .read(before) = await mac.accessibilityReader.readScreen(current.front) {
            guard canContinue(current, on: mac) else { return }
            guard !before.reading.isQuestion else { return finish(.changed) }
            current.look = before
        }
        let latest = await mac.accessibilityReader.prepare(row.command, in: current.front)
        guard canContinue(current, on: mac) else { return }
        guard case let .ready(press) = latest, press.stillMatches(earlier) else { return finish(.changed) }
        let result = await current.submit(press, on: mac)
        mac.ask.services.preferences.activity.record(.menu, result == .done ? .sent : .check)
        if result == .done { talk.conversation.finish(.menu(row.command.title)) }
        await conclude(result, request: current, action: .press, on: mac)
    }
}
