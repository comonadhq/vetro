import AskEngine
import Commander
import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    private static let pressWords = [
        "Preview", "press Preview", "Click Preview", "Preview then Search", "Type “Test” into Search",
        "Fill the Search field with Test", "Open Notes", "Put this window on the left half", "Scroll down",
        "Visit example.org in Safari", "Move travel receipts into a folder called Expenses", "undo that",
        "menu Preview", "yes", "do it"
    ]

    @Test("The words alone choose how Vetro answers, and nothing is pressed [control:ask-words-choose]", arguments: [
        ("Which switches are on?", DesktopAsk.Mode.explore), ("How many buttons?", .explore),
        ("What can I do here?", .explore), ("Where is Search?", .explore), ("Read this window", .read),
        ("Show colors and shapes", .read), ("Which task is due first?", .read), ("menu Preview", .menus),
        ("Preview", .review)
    ])
    func wordsChooseTheRoute(words: String, route: DesktopAsk.Mode) async throws {
        for onlyPoints in [false, true] {
            let menus = route == .menus ? FakeMenus([FakeItem("File", items: [FakeItem("Preview")])]) : nil
            let mac = try makeMac(menus: menus)
            mac.turnAsk(true)
            mac.showAskTargetsOnly(onlyPoints)
            let desktop = mac.ask.services.desktop
            desktop.words = words
            await desktop.find(on: mac)
            switch (route, desktop.phase) {
            case (.explore, .choose): #expect(desktop.currentMode == .explore)
            case (.read, .readConsent): #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
            case (.menus, .menus): #expect(onlyPoints)
            case (.menus, .menuReview), (.review, .review): #expect(!onlyPoints)
            case (.review, .show): #expect(onlyPoints)
            default: Issue.record("\(words) gave \(desktop.phase)")
            }
            #expect(windows.pressed.isEmpty && menus?.pressed.isEmpty != false)
            desktop.reset()
            #expect(desktop.mode == .review)
        }
    }

    @Test(
        "No word moves a request from Explore, Read, Menus or Show to a press [control:ask-words-never-press]",
        arguments: [DesktopAsk.Mode.explore, .read, .menus, .show]
    )
    func wordsNeverPress(mode: DesktopAsk.Mode) async throws {
        for words in Self.pressWords {
            let menus = mode == .menus ? FakeMenus([FakeItem("File", items: [FakeItem("Preview")])]) : nil
            let mac = try makeMac(menus: menus)
            mac.turnAsk(true)
            mac.ask.services.preferences.approval = .destructive
            let desktop = mac.ask.services.desktop
            desktop.mode = mode
            desktop.words = words
            await desktop.find(on: mac, trusted: true)
            #expect(desktop.currentMode == mode || desktop.phase == .idle, "\(mode) \(words)")
            switch desktop.phase {
            case .idle, .choose, .show, .readConsent, .menus, .ended: break
            default: Issue.record("\(mode) \(words) gave \(desktop.phase)")
            }
            await desktop.approve(on: mac)
            await desktop.approveMenu(on: mac)
            #expect(windows.pressed.isEmpty && menus?.pressed.isEmpty != false, "\(mode) \(words)")
            #expect(windows.state.withLock { $0.typed }.isEmpty, "\(mode) \(words)")
            desktop.reset()
        }
    }

    @Test("A miss offers the other ways as verbs, and each goes back to the one field [control:ask-verbs]")
    func missOffersVerbs() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        for verb in [DesktopAsk.Alternative.explore, .read, .menus] {
            desktop.words = "press Missing"
            await desktop.find(on: mac)
            #expect(desktop.alternatives(on: mac) == [.explore, .read, .menus])
            if verb == .explore {
                try requestImage(mac, name: "verbs", height: 330, expected: [
                    "Edit Request", "Show Me Where It Is", "Read This Window", "Search the Menus"
                ])
            }
            await desktop.take(verb, on: mac)
            switch (verb, desktop.phase) {
            case (.explore, .choose):
                #expect(desktop.currentMode == .explore && desktop.words.isEmpty)
            case (.read, .readConsent):
                #expect(desktop.currentMode == .read && desktop.words == "Missing")
            case (.menus, .menus), (.menus, .ended):
                #expect(desktop.currentMode == .menus)
            default: Issue.record("\(verb) gave \(desktop.phase)")
            }
            await desktop.approve(on: mac)
            #expect(windows.pressed.isEmpty)
            desktop.reset()
            #expect(desktop.mode == .review && desktop.alternatives(on: mac).isEmpty)
        }
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
    }

    @Test("A verb needs the same app in front, and a plan needs a model [control:ask-verbs-guard]")
    func verbsNeedTheirPlace() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = "press Missing"
        await desktop.find(on: mac)
        await desktop.take(.plan, on: mac)
        #expect(desktop.phase == .ended(.nothingFound))
        front.front = nil
        await desktop.take(.explore, on: mac)
        #expect(desktop.phase == .idle && desktop.words.isEmpty && desktop.mode == .review)
        #expect(windows.pressed.isEmpty)
    }

    @Test("A plan after a miss holds the whole request, also its later apps [control:ask-verbs-plan]", arguments: [
        ("Missing thing then switch to Photos and fit the image to the window", 2),
        ("switch to Photos and fit the image to the window", 1)
    ])
    func planHoldsTheWholeRequest(words: String, goals: Int) async throws {
        let photos = OpenAppProcess(
            processID: 71,
            launchDate: .distantPast,
            name: "Photos",
            bundleID: "com.example.photos",
            bundlePath: "/Applications/Photos.app"
        )
        let mac = try makeMac(model: PlanModel(["Preview"]), applications: DesktopApplications(
            running: { [photos] }, activate: { _, _ in false }, isFrontmost: { _ in true }
        ))
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.words = words
        await desktop.find(on: mac)
        guard case .ended = desktop.phase else {
            Issue.record("Expected a miss, got \(desktop.phase)")
            return
        }
        #expect(!desktop.alternatives(on: mac).contains(.plan))
        mac.ask.services.assistant.select(.builtIn)
        try #require(desktop.alternatives(on: mac).contains(.plan), "\(desktop.phase) \(desktop.words)")
        await desktop.take(.plan, on: mac)
        #expect(desktop.currentMode == .plan)
        #expect(desktop.goals?.goals.count ?? 1 == goals)
        if goals == 1 {
            guard case let .bringForward(app) = desktop.phase else {
                Issue.record("Expected the review of the switch, got \(desktop.phase)")
                return
            }
            #expect(app.name == "Photos")
        }
        #expect(windows.pressed.isEmpty)
    }

    @Test("A menu name with no exact match keeps the words and offers the search [control:ask-verbs-menu]")
    func missedMenuOffersTheSearch() async throws {
        let menus = FakeMenus([FakeItem("File", items: [FakeItem("Export as PDF")])])
        let mac = try makeMac(menus: menus)
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = "menu Export"
        await desktop.find(on: mac)
        #expect(desktop.phase == .ended(.nothingFound) && desktop.words == "menu Export")
        try #require(desktop.alternatives(on: mac).contains(.menus))
        await desktop.take(.menus, on: mac)
        guard case let .menus(matches) = desktop.phase else {
            Issue.record("Expected menu results, got \(desktop.phase)")
            return
        }
        #expect(matches.rows.map(\.command.title) == ["Export as PDF"])
        #expect(menus.pressed.isEmpty)
        desktop.reset()
    }

    @Test("Each reading asks again before it reads one word [control:ask-read-each-time]")
    func readingAsksEachTime() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        for _ in 1 ... 2 {
            desktop.words = "Read this window"
            await desktop.find(on: mac)
            #expect(desktop.phase == .readConsent)
            #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
            desktop.reset()
        }
    }

    @Test("The empty field shows six examples in two groups and no mode [control:ask-one-field]")
    func emptyFieldShowsExamples() throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let view = DesktopRequestView(mac: mac, desktop: mac.ask.services.desktop)
        let words = [
            "Open Notes and Calendar side by side", "Put this window on the left half", "Move travel receipts",
            "Where is Search?", "Which task is due first?", "Read this window"
        ]
        let text = try visibleText(of: view.frame(width: 650), expecting: words)
        #expect(text.showsAll, "\(text)")
        for name in ["Review & Act", "Show Me", "Explore", "Menus"] {
            #expect(text.lacks(name), "\(name)")
        }
        mac.ask.services.panel.bar.options = true
        try requestImage(mac, name: "examples", height: 560, expected: ["Do", "Find"] + words)
        mac.showAskTargetsOnly(true)
        let points = try visibleText(of: view.frame(width: 650), expecting: ["Where is Search?", "you click"])
        #expect(points.showsAll && points.lacks("left half"), "\(points)")
    }

    @Test("The first example fits the app in front when a skill of it needs no words [control:ask-examples]")
    func examplesFitTheApp() {
        let usual = DesktopExamples(front: nil, skills: SkillBook.builtIn, onlyPoints: false)
        #expect(usual.doing.count == 3 && usual.finding.count == 3)
        for (app, words) in [
            ("com.apple.Notes", "Start a note"), ("com.apple.iCal", "Show my day"),
            ("com.example.letter", "Open Notes and Calendar side by side")
        ] {
            let shown = DesktopExamples(front: app, skills: SkillBook.builtIn, onlyPoints: false)
            #expect(shown.doing.first?.words == words)
            #expect(shown.doing.count == 3 && shown.doing.dropFirst() == usual.doing.dropFirst())
        }
        #expect(DesktopExamples(front: nil, skills: [], onlyPoints: true).doing.isEmpty)
    }
}
