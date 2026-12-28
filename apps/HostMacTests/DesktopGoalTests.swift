import AskEngine
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    enum PlanRecovery: CaseIterable { case revise, editMiss, findMiss }

    @Test("Editing or finding a missed step preserves the later app goal", arguments: PlanRecovery.allCases)
    func recoverSeries(_ choice: PlanRecovery) async throws {
        let mac = try makeMac(model: StageModel())
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        let next = "switch to Photos and fit the image to the window"
        ask.mode = .plan
        ask.words = "Show a preview then " + next
        await ask.find(on: mac)
        await ask.acceptSuggestion(on: mac)
        guard case .review = ask.phase else {
            Issue.record("Preview did not reach review")
            return
        }
        if choice == .revise {
            ask.revise(on: mac)
        } else {
            ask.finish(.nothingFound)
            try #require(ask.canEdit)
            if choice == .findMiss {
                await ask.findInWindow(on: mac)
                #expect(ask.phase == .readConsent && ask.words == "Preview")
                #expect(ask.goals?.later.map(\.value) == [next])
                #expect(ask.remaining.map(\.value) == [next])
                #expect(windows.pressed.isEmpty)
                return
            }
            ask.edit(on: mac)
        }
        #expect(ask.mode == .plan && ask.phase == .idle)
        #expect(GoalSeries.parse(ask.words)?.map(\.value) == ["Preview", next])
        #expect(windows.pressed.isEmpty)
    }

    enum GoalSwitch: CaseIterable { case accepted, stopped, guided, excluded, changedModel, missing, alreadyActive }

    @Test(
        "An app named in a goal gets its own review before planning in its window",
        arguments: GoalSwitch.allCases
    )
    func goalSwitch(_ change: GoalSwitch) async throws {
        let target = try FrontApp(
            processID: FakeJobWindows.processID + 1,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.photos"), name: "Photos"),
            opensWebPages: false
        )
        let app = OpenAppProcess(
            processID: target.processID,
            launchDate: Date(),
            name: "Photos",
            bundleID: target.app.bundleID.value,
            bundlePath: "/System/Applications/Photos.app"
        )
        let apps = DesktopApplications(
            running: { change == .missing ? [] : [app] },
            activate: { [front, windows] _, choice in
                guard choice == app else { return false }
                Task { @MainActor in
                    windows.show([.window("Album", [.button("Zoom to Fit")])])
                    front.front = target
                }
                return true
            },
            isFrontmost: { _ in true }
        )
        let mac = try makeMac(model: PlanModel(["Zoom to Fit"]), applications: apps)
        mac.turnAsk(true)
        let options = mac.ask.services
        options.assistant.select(.builtIn)
        let ask = options.desktop
        defer { ask.reset() }
        ask.mode = .plan
        ask.words = "Switch to Photos then fit the image to the window"
        if change == .alreadyActive {
            front.front = target
            windows.show([.window("Album", [.button("Zoom to Fit")])])
        }
        await ask.find(on: mac)
        if change != .alreadyActive, change != .missing {
            try #require(ask.phase == .bringForward(.running(app)))
            try #require(ask.request?.look == nil)
            try reviewGoalApp(change, on: mac)
        }
        await ask.approveAppChange(on: mac)
        #expect(windows.pressed.isEmpty)
        if change == .accepted || change == .alreadyActive {
            try #require(front.front == target)
            guard case let .suggestion(route) = ask.phase else { Issue.record("No plan in the new app")
                return
            }
            #expect(route.steps == ["Zoom to Fit"] && ask.request?.look?.windowTitle == "Album")
        } else {
            #expect(front.front?.app.name == "Letter" && !ask.isBusy)
        }
    }

    @Test("Opening a new tab for a goal stays in the current app")
    func tabGoal() async throws {
        let mac = try makeMac(model: PlanModel(["New Tab", "Center the window"]))
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        windows.show([.window("Pages", [.button("New Tab")])])
        ask.mode = .plan
        ask.words = "Open a new tab and center the window"
        await ask.find(on: mac)
        guard case let .suggestion(route) = ask.phase else {
            Issue.record("The tab was treated as an app name")
            return
        }
        #expect(route.steps == ["New Tab", "Center window"] && windows.pressed.isEmpty)
    }

    private func reviewGoalApp(_ change: GoalSwitch, on mac: HostSessionController) throws {
        let options = mac.ask.services
        switch change {
        case .accepted:
            try requestImage(mac, name: "goal-switch", height: 375, expected: [
                "Switch to Photos", "fit the image to the window", "Stop"
            ])
        case .stopped: options.desktop.cancel()
        case .guided: options.preferences.guided["com.example.photos"] = "Photos"
        case .excluded: options.preferences.blocked["com.example.photos"] = "Photos"
        case .changedModel: options.assistant.select(.exact)
        case .alreadyActive, .missing: Issue.record("Unexpected switch")
        }
    }

    @Test("Plans use the navigation controls in this app and reject duplicates and guarded names")
    func navigationGoal() async throws {
        let mac = try makeMac(model: PlanModel(["Quick Look", "Zoom to Fit"]))
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        windows.show([.window("Documents", [
            .button("Quick Look"), .button("Zoom to Fit"), .button("Send"), .button("Next Month"),
            .button("Next Month"), .button("Unrecognized"), .button("Zoom to Fit; Menu Delete")
        ])])
        ask.mode = .plan
        ask.words = "Preview this file and fit it to the window"
        await ask.find(on: mac)
        let look = try #require(ask.request?.look)
        let options = SuggestedRoute.options(in: look.reading).map(\.title)
        #expect(!options.contains("Next Month") && !options.contains("Send") && !options.contains("Unrecognized"))
        #expect(!options.contains { $0.contains(";") })
        guard case let .suggestion(route) = ask.phase else {
            Issue.record("Missing native commands")
            return
        }
        #expect(route.steps == ["Quick Look", "Zoom to Fit"])
        await ask.acceptSuggestion(on: mac)
        guard case let .review(item, .press, _) = ask.phase else {
            Issue.record("No preview for the first step")
            return
        }
        #expect(item.name == "Quick Look" && ask.remaining.first?.value == "Zoom to Fit" && windows.pressed.isEmpty)
    }

    @Test("A goal starts at the plan and each change needs its own review")
    func reviewedGoal() async throws {
        let plan = PlanModel(["Preview", "Read visible text in this window"])
        let mac = try makeMac(model: plan)
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.mode = .plan
        ask.words = "Show a preview then read the visible text"
        await ask.find(on: mac)
        guard case let .suggestion(route) = ask.phase else {
            Issue.record("Missing suggested steps \(ask.phase)")
            return
        }
        #expect(route.steps == ["Preview", "Read this window"])
        try requestImage(mac, name: "goal", height: 392, expected: [
            "Suggested plan", "Preview", "Read this window", "Review Suggestion", "Edit Steps", "Stop"
        ])
        await ask.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        await ask.acceptSuggestion(on: mac)
        #expect(ask.mode == .review && ask.remaining.map(\.value) == ["Read this window"])
        #expect(windows.pressed.isEmpty)
        await ask.approve(on: mac)
        #expect(windows.pressed == ["Preview"])
        await ask.next(on: mac)
        #expect(ask.phase == .readConsent)
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
    }

    @Test("Editing a plan checks the window before returning the whole draft", arguments: [true, false])
    func changeGoal(_ replace: Bool) async throws {
        let mac = try makeMac(model: PlanModel(["Preview", "Center the window"]))
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.mode = .plan
        ask.words = "Show the preview in a centered window"
        await ask.find(on: mac)
        if replace { windows.show([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])]) }
        await ask.prepareSuggestion(on: mac, edit: true)
        if replace {
            #expect(ask.phase == .ended(.changed))
        } else {
            #expect(ask.phase == .idle && ask.mode == .review)
            #expect(ask.words == "Preview; Center window")
        }
        #expect(windows.pressed.isEmpty)
    }

    @Test("An invented action, disagreement, repetition or opposite direction gives no plan", arguments: [
        ["Send"], ["Zoom In"], ["Preview", "Preview"], ["Scroll up", "Scroll down"],
        ["Preview", "Menu Send"], ["Preview; Search"], ["Type “Buy” into Search"],
        ["Center the window", "Place the window on the right"], ["No matching plan"], []
    ])
    func refusedPlans(_ names: [String]) async throws {
        let mac = try makeMac(model: PlanModel(names))
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.mode = .plan
        ask.words = "Help me look at this document"
        await ask.find(on: mac)
        #expect(ask.phase == .ended(.unclear) && ask.canEdit)
        await ask.acceptSuggestion(on: mac)
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.typed.isEmpty })
    }

    @Test("The order of options cannot determine the plan")
    func disagreeingPlan() async throws {
        let mac = try makeMac(model: PlanModel(["Preview"], disagree: true))
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.mode = .plan
        for request in ["Type “Call John”", "Download this", "Send an email", "Do not click Preview"] {
            ask.words = request
            #expect(!ask.canStart)
        }
        ask.words = "Make it easier to read"
        await ask.find(on: mac)
        #expect(ask.phase == .ended(.unclear))
    }

    @Test(
        "The local planner places a window and asks to read it without executing the plan",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_EXPLANATIONS"] == "1")
    )
    func liveGoal() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.builtIn)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.mode = .plan
        ask.words = "Center this window and read the visible text"
        await ask.find(on: mac)
        guard case let .suggestion(route) = ask.phase else {
            Issue.record("No plan \(ask.phase)")
            return
        }
        #expect(route.steps == ["Center window", "Read this window"])
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
    }
}

private struct PlanModel: DesktopPlanner {
    let state = AskModelState.ready
    let planned: [String]
    let disagree: Bool

    init(_ steps: [String], disagree: Bool = false) {
        planned = steps
        self.disagree = disagree
    }

    func pick(from _: [String], for _: String, in _: String) async throws(AskModelFailure) -> String? { nil }

    func steps(for _: String, options: [String]) async throws -> [String] {
        #expect(!options.contains("Send"))
        return disagree && options.first != "Preview" ? ["Scroll up"] : planned
    }
}

extension DesktopAskTests {
    enum GoalChange: CaseIterable { case proceed, stop, guided, differentApp, edit, paused, model, stale }

    @Test("Each app in a plan gets its own goal, live window and separate approval", arguments: GoalChange.allCases)
    func seriesOfGoals(_ change: GoalChange) async throws {
        try await runSeries(change, provider: nil)
    }

    @Test(
        "Local models plan each window of a two-app request separately",
        .enabled(
            if: ProcessInfo.processInfo.environment["VETRO_TEST_EXPLANATIONS"] == "1"
                && ProcessInfo.processInfo.environment["VETRO_TEST_DOWNLOADED_ANSWERS"] == "1"
        ),
        arguments: [AskProvider.builtIn, .downloaded]
    )
    func liveSeries(_ provider: AskProvider) async throws {
        try await runSeries(.proceed, provider: provider)
    }

    private func runSeries(_ change: GoalChange, provider: AskProvider?) async throws {
        let target = try FrontApp(
            processID: FakeJobWindows.processID + 1,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.photos"), name: "Photos"),
            opensWebPages: false
        )
        let photo = OpenAppProcess(
            processID: target.processID,
            launchDate: Date(),
            name: "Photos",
            bundleID: target.app.bundleID.value,
            bundlePath: "/System/Applications/Photos.app"
        )
        let apps = DesktopApplications(
            running: { [photo] },
            activate: { [front, windows] _, choice in
                guard choice == photo else { return false }
                Task { @MainActor in
                    windows.show([.window("Gallery", [.button("Zoom to Fit").placed(x: 100, y: 100)])])
                    front.front = target
                }
                return true
            },
            isFrontmost: { _ in true }
        )
        let name = "Vetro.Goals.Sample.\(UUID().uuidString)"
        let defaults = provider == .downloaded ? UserDefaults(suiteName: name) : nil
        defer { defaults?.removePersistentDomain(forName: name) }
        let mac = try makeMac(model: provider == nil ? StageModel() : nil, askDefaults: defaults, applications: apps)
        mac.turnAsk(true)
        mac.ask.services.assistant.select(provider ?? .builtIn)
        defer { mac.ask.services.assistant.select(.exact) }
        try #require(mac.ask.services.assistant.provider == (provider ?? .builtIn))
        try await verifyGoals(change, target: target, photo: photo, mac: mac, screens: provider == nil)
    }

    private func verifyGoals(
        _ change: GoalChange, target: FrontApp, photo: OpenAppProcess, mac: HostSessionController, screens: Bool
    ) async throws {
        let services = mac.ask.services
        let ask = services.desktop
        defer { ask.reset() }
        ask.mode = .plan
        let future = "switch to Photos and fit the image to the window"
        let goal = "Show a preview then " + future
        ask.words = goal
        await ask.find(on: mac)
        guard case let .suggestion(first) = ask.phase else { Issue.record("Missing first plan \(ask.phase)")
            return
        }
        #expect(first.steps == ["Preview"] && front.front?.app.name == "Letter")
        #expect(windows.pressed.isEmpty)
        if change == .edit {
            #expect(ask.goals?.index == 0 && ask.goals?.goals.count == 2)
            try requestImage(mac, name: "goals", height: 495, expected: [
                "Plan after this window", "Review Suggestion", "Edit Goals", "Photos", "fit the image to the window",
                "Stop"
            ])
            await ask.prepareSuggestion(on: mac, edit: true)
            #expect(ask.mode == .plan && ask.words == goal && ask.phase == .idle)
            return
        }
        if change == .stale { windows.show([.window("Replacement")]) }
        await ask.acceptSuggestion(on: mac)
        if change == .stale {
            #expect(ask.phase == .ended(.changed) && ask.remaining.isEmpty)
            return
        }
        try #require(ask.remaining.map(\.value) == [future])
        if change == .proceed, screens {
            try requestImage(mac, name: "goals-review", height: 465, expected: [
                "Approve Step", "Preview", "Up next", "Photos", "Stop"
            ])
        }
        await ask.approve(on: mac)
        try #require(windows.pressed == ["Preview"])
        if change == .proceed, screens {
            try requestImage(mac, name: "goals-next", height: 372, expected: ["Photos", "Continue", "Stop"])
        }
        if change == .differentApp { front.front = target }
        if change == .guided { services.preferences.guided[photo.bundleID ?? ""] = "Photos" }
        if change == .model { services.assistant.select(.exact) }
        await ask.next(on: mac)
        try await finishSeries(change, on: mac, app: photo, screens: screens)
    }

    @Test("A staged plan preserves app boundaries, rejects unsafe clauses and shares one step limit")
    func goalBoundaries() throws {
        let full = "Open Notes and center this window, then switch to Photos and zoom in; open Calendar and show today"
        var series = try #require(GoalSeries(full, provider: .builtIn))
        #expect(series.goals.map(\.value) == [
            "Open Notes and center this window", "switch to Photos and zoom in", "open Calendar and show today"
        ])
        let first = series.reserve(8) && series.advance()
        let second = series.reserve(8) && series.advance()
        let overflow = series.reserve(2)
        let last = series.reserve(1) && !series.advance()
        #expect(first && second && last && !overflow)
        for invalid in [
            "Center then switch to Photos", "Read then open Mail and send this", "Preview; click Send",
            "Center then switch to Calendar and do not click Today", "Preview then open Notes and type “Hi”"
        ] {
            #expect(GoalSeries.parse(invalid) == nil)
        }
        #expect(GoalSeries.parse("Center this window and open a new tab")?.count == 1)
        #expect(GoalSeries.parse("Open Photos then zoom in and open the sidebar")?.count == 1)
    }

    private func finishSeries(
        _ change: GoalChange, on mac: HostSessionController, app: OpenAppProcess, screens: Bool
    ) async throws {
        let ask = mac.ask.services.desktop
        if [.differentApp, .guided, .model].contains(change) {
            #expect(!ask.isBusy && ask.remaining.isEmpty)
            #expect(windows.pressed == ["Preview"])
            return
        }
        try #require(ask.phase == .bringForward(.running(app)) && ask.request?.look == nil)
        #expect(ask.goals?.index == 1 && ask.goals?.later.isEmpty == true)
        if change == .proceed, screens {
            #expect(ask.request?.destinationGoal?.command == "switch to Photos")
            try requestImage(mac, name: "goals-switch", height: 411, expected: [
                "Plan in Photos after switching", "fit the image to the window", "Review app switch", "Stop"
            ])
        }
        if change == .stop {
            ask.cancel()
            await ask.approveAppChange(on: mac)
            #expect(ask.phase == .ended(.stopped) && ask.remaining.isEmpty && front.front?.app.name == "Letter")
            return
        }
        if change == .paused {
            ask.pause(on: mac)
            await ask.resume(on: mac)
            #expect(ask.phase == .bringForward(.running(app)))
        }
        await ask.approveAppChange(on: mac)
        guard case let .suggestion(second) = ask.phase else { Issue.record("Missing second plan \(ask.phase)")
            return
        }
        #expect(second.steps == ["Zoom to Fit"] && ask.request?.look?.windowTitle == "Gallery")
        #expect(windows.pressed == ["Preview"])
        if change == .proceed, screens {
            try requestImage(mac, name: "goals-fit", height: 420, expected: [
                "Zoom to Fit", "Review Suggestion", "Edit Goals", "Stop"
            ])
        }
        await ask.acceptSuggestion(on: mac)
        #expect(windows.pressed == ["Preview"])
        if change == .proceed, screens {
            try requestImage(mac, name: "goals-final", height: 381, expected: [
                "Zoom to Fit", "Approve Step", "Stop"
            ])
        }
        await ask.approve(on: mac)
        #expect(windows.pressed == ["Preview", "Zoom to Fit"] && ask.remaining.isEmpty && !ask.isBusy)
    }
}

private struct StageModel: DesktopPlanner {
    let state = AskModelState.ready
    func pick(from _: [String], for _: String, in _: String) async throws(AskModelFailure) -> String? { nil }

    func steps(for goal: String, options: [String]) async throws -> [String] {
        switch goal {
        case "Show a preview" where options.contains("Preview"): ["Preview"]
        case "fit the image to the window" where options.contains("Zoom to Fit"): ["Zoom to Fit"]
        default: []
        }
    }
}
