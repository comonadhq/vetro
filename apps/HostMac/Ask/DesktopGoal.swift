import AccessibilityReader
import AskEngine
import Commander
import CoreProtocol
import Foundation

enum GoalSteps {
    static let maximum = 8
}

protocol DesktopPlanner: AskModel {
    func steps(for goal: String, options: [String]) async throws -> [String]
}

struct DestinationGoal {
    let command: String
    let goal: String

    init?(_ words: String) {
        let form = /((?:switch to|open|launch|bring forward) [\p{L}\p{N} .’'+_-]{1,96}?),? +(?:and then|then|and) +(.+)/
        let input = words.replacing(/^please +/.ignoresCase(), with: "")
        let local = /open (?:a |the )?(?:new |next |previous )?(?:tab|window|sidebar|current document)/
        guard let app = input.wholeMatch(of: form.ignoresCase()), !app.2.contains(/[;；]/),
              app.1.wholeMatch(of: local.ignoresCase()) == nil,
              !AskFinder.requestsCalendarView(String(app.1)), GoalSteps.accepts(String(app.2)) else { return nil }
        command = String(app.1)
        goal = String(app.2)
    }
}

struct GoalSeries {
    let goals: [AskText]
    let provider: AskProvider
    private(set) var index = 0
    private(set) var used = 0

    var current: String { goals[index].value }
    var later: ArraySlice<AskText> { goals.dropFirst(index + 1) }
    var editable: String { goals[index...].map(\.value).joined(separator: " then ") }

    static func parse(_ text: String) -> [AskText]? {
        guard GoalSteps.accepts(text) else { return nil }
        let boundary = #/
            (?:,?\x20+(?:and\x20then|then|and)\x20+|\x20*[;；]\x20*)
            (?=(?:switch\x20to|open|launch|bring\x20forward)\x20+)
            (?!(?:switch\x20to|open)\x20+(?:a\x20|the\x20)?(?:new\x20|next\x20|previous\x20)?(?:window|tab|sidebar)\b)
        /#
        let parts = text.split(separator: boundary.ignoresCase(), omittingEmptySubsequences: false)
        var stages: [AskText] = []
        for part in parts {
            let request = part.trimmingCharacters(in: .whitespaces)
            guard let step = try? AskText(request), !request.contains(/[;；]/), GoalSteps.accepts(request),
                  stages.isEmpty || DestinationGoal(request) != nil else { return nil }
            stages.append(step)
        }
        guard !stages.isEmpty, stages.count <= AskPlan.maximum / 2 else { return nil }
        return stages
    }

    init?(_ text: String, provider: AskProvider) {
        guard let stages = Self.parse(text) else { return nil }
        goals = stages
        self.provider = provider
    }

    mutating func reserve(_ count: Int) -> Bool {
        let cost = count + (DestinationGoal(current) == nil ? 0 : 1)
        guard count > 0, count <= GoalSteps.maximum, used + cost + 2 * later.count <= AskPlan.maximum else {
            return false
        }
        used += cost
        return true
    }

    mutating func advance() -> Bool {
        guard !later.isEmpty else { return false }
        index += 1
        return true
    }
}

extension BuiltInAskModel: DesktopPlanner {
    func steps(for goal: String, options: [String]) async throws -> [String] {
        try await plan(for: goal, options: options)
    }
}

extension GoalSteps {
    static func accepts(_ goal: String) -> Bool {
        guard (try? AskText(goal)) != nil, AskFinder.canNameButton(goal), !goal.contains("://"),
              !goal.contains(where: { DesktopPlan.pairs[$0] != nil }) else { return false }
        let unsupported = /\b(?:type|write|paste|fill|email|pay|delete|send|install|post|upload|download|publish)\b/
        let placement = /\bfill (?:this |the )?window\b(?= *[.!]?$| *,? (?:and|then) )/
        return !goal.replacing(placement.ignoresCase(), with: "").contains(unsupported.ignoresCase())
    }

    static func plan(
        _ goal: String, in reading: ScreenReading, using model: any DesktopPlanner
    ) async -> SuggestedRoute? {
        guard accepts(goal), model.state == .ready, !reading.isQuestion, reading.isComplete else { return nil }
        let routes = SuggestedRoute.options(in: reading).filter { $0.steps.count == 1 }
        let direct = await AskFinder(model: nil).find(goal, in: reading)
        guard !Task.isCancelled else { return nil }
        if direct != .nothing {
            guard case let .step(control, .press, .exactName) = direct,
                  routes.contains(where: { $0.title == control.name && $0.steps == [control.name] }) else {
                return nil
            }
            return SuggestedRoute(title: "Suggested plan", steps: [control.name])
        }
        let options = routes.map(\.title)
        guard !Task.isCancelled, let names = try? await model.steps(for: goal, options: options),
              (1 ... maximum).contains(names.count), names.count == Set(names).count,
              names.allSatisfy(options.contains), compatible(names), !Task.isCancelled,
              let second = try? await model.steps(for: goal, options: options.reversed()),
              names == second, !Task.isCancelled else { return nil }
        let steps = names.compactMap { name in routes.first { $0.title == name }?.steps.first }
        guard steps.count == names.count, let plan = try? DesktopPlan.make(steps.joined(separator: "; ")),
              plan.steps.map(\.value) == steps else { return nil }
        return SuggestedRoute(title: "Suggested plan", steps: steps)
    }

    private static func compatible(_ names: [String]) -> Bool {
        let exclusive = [
            ["Zoom In", "Zoom Out"], ["Scroll up", "Scroll down"], ["Next Page", "Previous Page"],
            ["Next Month", "Previous Month"], ["Show Sidebar", "Hide Sidebar", "Toggle Sidebar"],
            ["Show Details", "Hide Details"], ["Play", "Pause"], ["Next Track", "Previous Track"],
            ["Enter Full Screen", "Exit Full Screen"], ["Expand All", "Collapse All"],
            ["Go to the next open tab", "Go to the previous open tab"],
            [
                "Place the window on the left",
                "Place the window on the right",
                "Center the window",
                "Make the window fill the screen"
            ]
        ]
        let selected = Set(names.map { $0.lowercased() })
        return exclusive.allSatisfy { group in group.count { selected.contains($0.lowercased()) } <= 1 }
    }
}

extension DesktopAsk {
    func beginGoals(on mac: HostSessionController) async {
        guard let series = GoalSeries(words, provider: mac.ask.services.assistant.provider) else {
            return finish(.unclear)
        }
        if series.goals.count > 1 { goals = series }
        await start(series.current, on: mac)
    }

    func advanceGoal(on mac: HostSessionController, from front: FrontApp) async -> Bool {
        guard var series = goals, !series.later.isEmpty, remaining.count <= series.later.count else { return false }
        guard remaining.elementsEqual(series.later), series.advance(),
              series.provider == mac.ask.services.assistant.provider,
              !mac.ask.services.link.isPending, !mac.ask.services.assistant.showOnly else {
            finish(.changed)
            return true
        }
        goals = series
        remaining = []
        mode = .plan
        currentMode = .plan
        beginRetry(total: 1)
        await start(series.current, on: mac, requiring: front)
        return true
    }

    func planGoal(_ current: Request, on mac: HostSessionController) async {
        guard currentMode == .plan, canContinue(current, on: mac) else { return }
        guard !mac.ask.services.link.isPending, !mac.ask.services.assistant.showOnly,
              mac.ask.services.assistant.provider.canPlanAndExplain,
              let model = mac.ask.services.model as? any DesktopPlanner else { return finish(.modelNotReady) }
        current.generationProvider = mac.ask.services.assistant.provider
        var goal = current.words
        if let destination = DestinationGoal(current.words) {
            let options = mac.ask.services.preferences
            switch mac.ask.services.applications.resolve(destination.command, from: current.front) {
            case let .destination(app):
                guard options.permits(app.identifier), !options.guideOnly(app.identifier) else {
                    return finish(.protectedApp)
                }
                current.destinationGoal = destination
                phase = .bringForward(app)
                return
            case .alreadyActive: goal = destination.goal
            case .unavailable, .unrelated: return finish(.nothingFound)
            }
        }
        let answer = await current.readForPlanning(on: mac)
        guard canContinue(current, on: mac) else { return }
        guard case let .read(look) = answer, look.window != nil else { return finish(.changed) }
        current.look = look
        appIcon = WindowAppIcon.source(processID: current.front.processID, bundleID: current.front.app.bundleID.value)
        let route = await GoalSteps.plan(goal, in: look.reading, using: model)
        guard canContinue(current, on: mac) else { return }
        guard let route else { return finish(.unclear) }
        if var series = goals, !series.reserve(route.steps.count) { return finish(.unclear) }
        phase = .suggestion(route)
    }

    func prepareSuggestion(on mac: HostSessionController, edit: Bool) async {
        guard case let .suggestion(route) = phase, let request, canContinue(request, on: mac),
              currentMode == .review || currentMode == .plan, !mac.ask.services.link.isPending,
              !mac.ask.services.assistant.showOnly else { return }
        if let layout {
            guard layout.suggestion == route else { return finish(.changed) }
            return await beginLayout(layout, on: mac, edit: edit)
        }
        if let planned = request.appPlan { return await beginAppPlan(planned, for: request, edit: edit, on: mac) }
        guard let before = request.look, let window = before.window,
              !before.reading.isQuestion else { return finish(.changed) }
        phase = .looking
        let answer = await request.read(on: mac, retry: false, labels: false)
        guard canContinue(request, on: mac) else { return }
        guard case let .read(now) = answer, now.window == window, now.reading == before.reading,
              !mac.ask.services.link.isPending, !mac.ask.services.assistant.showOnly else { return finish(.changed) }
        if var series = goals {
            guard series.reserve(route.steps.count), let plan = try? AskPlan(route.steps.joined(separator: "; ")),
                  plan.steps.map(\.value) == route.steps else { return finish(.unclear) }
            reset()
            if edit {
                mode = .plan
                draftFront = request.front
                words = series.editable
                return
            }
            goals = series
            mode = .review
            currentMode = .review
            await beginSteps(plan, on: mac, requiring: request.front)
            return
        }
        reset()
        mode = .review
        draftFront = request.front
        words = route.steps.joined(separator: "; ")
        if !edit { await run(on: mac) }
    }
}

extension DesktopAsk {
    private func beginAppPlan(
        _ planned: [DesktopTalk.Planned], for request: Request, edit: Bool, on mac: HostSessionController
    ) async {
        reset()
        talk.forgetRequest()
        mode = .review
        draftFront = request.front
        words = planned.map(\.words).joined(separator: "; ")
        guard !edit else { return talk.drafted = planned }
        talk.planned = planned
        await run(on: mac)
    }

    func proposeAppPlan(_ current: Request, seeing look: ScreenLook?, on mac: HostSessionController) async -> Bool {
        let services = mac.ask.services
        guard currentMode == .review, remaining.isEmpty, number <= 1, retrying == nil, currentScope == nil,
              !services.link.isPending,
              !services.assistant.showOnly, ModelCommander.accepts(current.words) else { return false }
        let controls = look.map { SuggestedRoute.navigationNames(in: $0.reading) } ?? []
        let order = Order(
            current.words,
            front: FrontPlace(name: current.front.app.name, bundleID: current.front.app.bundleID.value),
            apps: talk.apps,
            skills: services.skills.book,
            controls: controls
        )
        guard !order.mentioned.isEmpty else { return false }
        var plan = await RuleCommander().plan(order)
        if plan == .noPlan, let model = services.model as? any DesktopPlanner, model.state == .ready {
            current.generationProvider = services.assistant.provider
            plan = await ModelCommander { try await model.steps(for: $0, options: $1) }.plan(order)
        }
        guard canContinue(current, on: mac) else { return true }
        guard case let .steps(steps) = plan else { return false }
        let planned = steps.map(DesktopTalk.Planned.init)
        current.appPlan = planned
        phase = .suggestion(SuggestedRoute(title: "Suggested plan", steps: planned.map(\.words)))
        return true
    }
}

extension DesktopAsk.Request {
    func readForPlanning(on mac: HostSessionController) async -> ScreenAnswer {
        var result = await read(on: mac, retry: false, labels: false)
        for delay in Self.readinessDelays {
            guard case .refused(.noWindow) = result else { break }
            guard permission(on: mac)(), await (try? Task.sleep(for: .milliseconds(delay))) != nil,
                  mac.ask.services.desktop.canContinue(self, on: mac), permission(on: mac)() else {
                return .refused(.changed)
            }
            result = await read(on: mac, retry: false, labels: false)
        }
        return result
    }
}
