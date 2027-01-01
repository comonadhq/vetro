import AccessibilityReader
import AppKit
import CoreProtocol

extension WindowPair {
    struct Review: Equatable {
        let pair: WindowPair
        let left: DesktopAppTarget
        let right: DesktopAppTarget
        let areas: [DisplayArea]

        var suggestion: SuggestedRoute {
            SuggestedRoute(title: "Side by side on Display \(pair.display)", steps: pair.steps)
        }

        @MainActor
        func isCurrent(on mac: HostSessionController) -> Bool {
            let settings = mac.ask.services.preferences
            return mac.windows.displays.areas() == areas && !mac.ask.services.assistant.showOnly &&
                [left, right].allSatisfy { settings.permits($0.identifier) && !settings.guideOnly($0.identifier) }
        }
    }

    @MainActor
    func review(from front: FrontApp, on mac: HostSessionController) -> Review? {
        let apps = mac.ask.services.applications
        let areas = mac.windows.displays.areas()
        func target(_ command: String) -> DesktopAppTarget? {
            switch apps.resolve(command, from: front) {
            case let .destination(app): return app
            case .alreadyActive:
                guard let app = apps.running().first(where: {
                    $0.processID == front.processID && $0.bundleID == front.app.bundleID.value
                }) else { return nil }
                return .running(app)
            case .unrelated, .unavailable: return nil
            }
        }
        guard display <= areas.count, !areas[display - 1].visible.isEmpty,
              let first = target(left), let second = target(right),
              first.identifier != second.identifier else { return nil }
        return Review(pair: self, left: first, right: second, areas: areas)
    }
}

extension DesktopAsk {
    func prepareLayout(on mac: HostSessionController) -> Bool {
        layout = nil
        guard currentMode == .plan || currentMode == .review else { return true }
        do {
            guard let pair = try WindowPair(words) else { return true }
            guard canStart, let front = availableTarget(on: mac), mac.ask.task == nil,
                  let preview = pair.review(from: front, on: mac) else {
                finish(.nothingFound)
                return false
            }
            guard preview.isCurrent(on: mac) else {
                finish(.protectedApp)
                return false
            }
            layout = preview
            return true
        } catch {
            finish(.unclear)
            return false
        }
    }

    func beginLayout(_ review: WindowPair.Review, on mac: HostSessionController, edit: Bool) async {
        guard let request, review.pair.request == request.words,
              review.pair.review(from: request.front, on: mac) == review,
              let plan = try? DesktopPlan.make(request.words),
              plan.steps.map(\.value) == review.pair.steps,
              canContinue(request, on: mac) else { return finish(.changed) }
        reset()
        mode = .review
        currentMode = .review
        if edit {
            reopen(at: request.front)
            words = review.pair.steps.joined(separator: "; ")
            return
        }
        layout = review
        await beginSteps(plan, on: mac, requiring: request.front)
    }

    func reviewLayoutStep(_ next: Request, layout: WindowPair.Review, on mac: HostSessionController) async {
        let target = number <= 2 ? layout.left : layout.right
        let id = next.front.app.bundleID.value
        guard (1 ... 4).contains(number), layout.pair.steps[number - 1] == next.words else { return finish(.changed) }
        if number.isMultiple(of: 2) {
            guard id == target.identifier, let adjustment = WindowAdjustment(request: next.words) else {
                return finish(.changed)
            }
            await position(adjustment, for: next, on: mac)
            return
        }
        switch mac.ask.services.applications.resolve(next.words, from: next.front) {
        case .destination(target): phase = .bringForward(target)
        case .alreadyActive where id == target.identifier: finish(.alreadySet)
        default: finish(.changed)
        }
    }
}

struct DesktopApplications: Sendable {
    let running: @MainActor @Sendable () -> [OpenAppProcess]
    let activate: @Sendable (FrontApp, OpenAppProcess) -> Bool
    let isFrontmost: @Sendable (Int32) -> Bool
    var opening: AppOpening = .unavailable

    static let unavailable = Self(running: { [] }, activate: { _, _ in false }, isFrontmost: { _ in false })
    static let live = Self(
        running: { SystemOpenAppsPort().openApps() },
        activate: { source, destination in
            guard let app = NSRunningApplication(processIdentifier: destination.processID),
                  app.bundleIdentifier == destination.bundleID, app.launchDate == destination.launchDate,
                  app.bundleURL?.path == destination.bundlePath, !app.isTerminated,
                  (try? SystemAccessibilityPort().isFrontmost(source.processID)) == true else { return false }
            return NextApp.bringToFront(destination.processID)
        },
        isFrontmost: { (try? SystemAccessibilityPort().isFrontmost($0)) == true },
        opening: .live
    )

    enum Match: Equatable {
        case unrelated, unavailable, alreadyActive, destination(DesktopAppTarget)
    }

    @MainActor
    func suggestedDraft(for app: OpenAppProcess, from front: FrontApp, keeping draft: String) -> String? {
        suggestedDraft(for: .running(app), from: front, keeping: draft)
    }

    @MainActor
    func suggestedDraft(for app: DesktopAppTarget, from front: FrontApp, keeping draft: String) -> String? {
        suggestedDraft(for: app, from: front, keeping: draft, among: running())
    }

    @MainActor
    func otherApps(from front: FrontApp) -> [OpenAppProcess] {
        let all = running()
        return all.filter { suggestedDraft(for: .running($0), from: front, keeping: "", among: all) != nil }
    }

    @MainActor
    func launchChoices(in catalog: [InstalledMacApp], from front: FrontApp) -> [DesktopAppTarget] {
        let open = running()
        return catalog.compactMap { app in
            guard app.bundleID != front.app.bundleID.value, !open.contains(where: {
                $0.bundleID == app.bundleID || $0.name.localizedCaseInsensitiveCompare(app.name) == .orderedSame
            }) else { return nil }
            return .installed(app)
        }
    }

    @MainActor
    private func suggestedDraft(
        for app: DesktopAppTarget,
        from front: FrontApp,
        keeping draft: String,
        among apps: [OpenAppProcess]
    ) -> String? {
        guard !app.name.contains("\""), !app.name.contains(where: \.isNewline),
              !app.name.unicodeScalars.contains(where: \.properties.isBidiControl) else { return nil }
        let change = (app.needsLaunch ? "Launch" : "Switch to") + " \"\(app.name)\""
        guard resolve(change, from: front, among: apps) == .destination(app) else { return nil }
        return DesktopPlan.prepending(change, to: draft)
    }

    @MainActor
    func resolve(_ request: String, from front: FrontApp) -> Match {
        resolve(request, from: front, among: running())
    }

    @MainActor
    private func resolve(
        _ request: String,
        from front: FrontApp,
        among list: @autoclosure () -> [OpenAppProcess]
    ) -> Match {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = text.wholeMatch(of: /(switch to|bring forward|open|launch) (.+)/.ignoresCase()) else {
            return .unrelated
        }
        let name = match.2.trimmingCharacters(in: CharacterSet(charactersIn: " .“”\""))
        let all = list()
        let apps = all.filter { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
        if apps.isEmpty, ["launch", "open"].contains(match.1.lowercased()) {
            let candidates = opening.lookup(name)
            if candidates.isEmpty, match.1.lowercased() == "open" { return .unrelated }
            guard candidates.count == 1, let app = candidates.first,
                  !ProtectedApps.isNeverAsked(app.bundleID) else { return .unavailable }
            let open = all.filter { $0.bundleID == app.bundleID }
            return open.isEmpty ? .destination(.installed(app)) : target(among: open, from: front)
        }
        return target(among: apps, from: front)
    }

    private func target(among apps: [OpenAppProcess], from front: FrontApp) -> Match {
        guard apps.count == 1, let app = apps.first, let id = app.bundleID,
              !ProtectedApps.isNeverAsked(id), app.launchDate != nil,
              let path = app.bundlePath, id == NextApp.finder || !path.hasPrefix("/System/Library/") else {
            return .unavailable
        }
        return app.processID == front.processID ? .alreadyActive : .destination(.running(app))
    }

    enum Result {
        case arrived(FrontApp)
        case refused(AskEnd)
    }

    @MainActor
    func change(
        from front: FrontApp,
        to app: DesktopAppTarget,
        on mac: HostSessionController,
        while allowed: @escaping @Sendable () -> Bool
    ) async -> Result {
        guard let id = app.identifier, !ProtectedApps.isNeverAsked(id),
              mac.frontmostAppObserver.frontApp() == front else { return .refused(.changed) }
        let arrival = DesktopArrival()
        let result = await mac.inputEngine.performLocalAction(
            in: id,
            while: allowed,
            unless: {
                if case let .installed(candidate) = app, !opening.unchanged(candidate) { return .changed }
                return nil
            },
            {
                guard isFrontmost(front.processID) else { return .changed }
                switch app {
                case let .running(process):
                    guard activate(front, process) else { return .changed }
                    arrival.finish(process.processID)
                case let .installed(candidate):
                    opening.open(candidate, arrival.finish)
                }
                return .done
            }
        )
        guard result == .done else { return .refused(result) }
        return await confirm(arrival, from: front, to: app, on: mac, while: allowed)
    }

    @MainActor
    private func confirm(
        _ arrival: DesktopArrival,
        from front: FrontApp,
        to app: DesktopAppTarget,
        on mac: HostSessionController,
        while allowed: @Sendable () -> Bool
    ) async -> Result {
        let deadline = ContinuousClock.now + .seconds(app.needsLaunch ? 10 : 2)
        while allowed(), ContinuousClock.now < deadline {
            if arrival.state == .failed { return .refused(.failed) }
            if let reason = mac.currentInputBlock { return .refused(.blocked(reason)) }
            guard mac.ask.isOn, !mac.ask.services.assistant.showOnly, mac.activeSessionID == nil else {
                return .refused(.stopped)
            }
            if let now = mac.frontmostAppObserver.frontApp(), now != front {
                guard now.app.bundleID.value == app.identifier, now.canAsk else { return .refused(.changed) }
                if case let .opened(pid) = arrival.state {
                    guard now.processID == pid, running().contains(where: { $0.processID == pid && app.matches($0) })
                    else { return .refused(.changed) }
                    return .arrived(now)
                }
            }
            try? await mac.ask.services.desktop.waits.watch(.milliseconds(40))
        }
        return .refused(.unconfirmed)
    }
}
