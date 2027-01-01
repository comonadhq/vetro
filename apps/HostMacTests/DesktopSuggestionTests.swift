import CoreGraphics
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    @Test("A missing suggestion can be found without rewriting the plan")
    func missingSuggestion() async throws {
        let mac = try makeMac(model: FixedAnswer("Search (text field)"))
        mac.ask.services.assistant.select(.builtIn)
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "See the draft then Search"
        await ask.find(on: mac)
        guard case let .choose(suggestions, .model) = ask.phase else {
            Issue.record("Expected suggestions, saw \(ask.phase)")
            return
        }
        #expect(suggestions.map(\.name) == ["Search"])
        await ask.browseControls(on: mac)
        guard case let .choose(controls, .exactName) = ask.phase else {
            Issue.record("Missing controls")
            return
        }
        let matches = DesktopAsk.matchingControls(controls, filter: "  réVI  ")
        #expect(matches.map(\.name) == ["Preview"])
        #expect(DesktopAsk.matchingControls(controls, filter: "other").isEmpty)
        #expect(DesktopAsk.matchingControls(controls, filter: "") == controls)
        let preview = try #require(matches.first)
        await ask.approve(on: mac)
        ask.choose(preview, on: mac)
        #expect(ask.phase == .review(preview, .press, .exactName))
        #expect(ask.words == "See the draft")
        #expect(ask.remaining.map(\.value) == ["Search"])
        #expect(windows.pressed.isEmpty)
        await ask.approve(on: mac)
        #expect(windows.pressed == ["Preview"])
        await ask.next(on: mac)
        guard case let .text(field, _) = ask.phase else {
            Issue.record("Lost the next step")
            return
        }
        #expect(field.name == "Search")
    }

    @Test("Searching from a suggestion checks that the same document is still in front", arguments: 0 ... 3)
    func changedSuggestions(_ change: Int) async throws {
        let mac = try makeMac(model: FixedAnswer("Preview (button)"))
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "See the draft then Search"
        await ask.find(on: mac)
        #expect(ask.canBrowseControls)
        switch change {
        case 0: windows.show([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        case 1: windows.edit("AXWindow") { $0.title = "Other letter" }
        case 2: windows.open(.window("Question", isModal: true, [.button("Preview").placed(x: 100, y: 100)]))
        default: ask.cancel()
        }
        await ask.browseControls(on: mac)
        #expect(!ask.isBusy && ask.remaining.isEmpty)
        #expect(windows.pressed.isEmpty)
    }

    @Test("Searching other controls keeps guidance and guarded actions read only", arguments: [true, false])
    func guardedChoices(_ guided: Bool) async throws {
        let mac = try makeMac(model: FixedAnswer("Search (text field)"))
        mac.turnAsk(true)
        mac.ask.services.preferences.advanced = true
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.mode = guided ? .show : .review
        ask.words = "See the draft"
        await ask.find(on: mac)
        await ask.browseControls(on: mac)
        guard case let .choose(controls, .exactName) = ask.phase else {
            Issue.record("No alternatives")
            return
        }
        let item = try #require(controls.first { $0.name == (guided ? "Preview" : "Send") })
        ask.choose(item, on: mac)
        #expect(ask.phase == .show(item, .exactName))
        #expect(!ask.canOfferPress(item, on: mac))
        await ask.approve(on: mac)
        #expect(windows.pressed.isEmpty)
    }

    @Test("Searching for a draft destination only offers fields from the fresh reading")
    func otherFields() async throws {
        let mac = try makeMac(model: FixedAnswer("Search (text field)"))
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Please type “Meeting at noon” for me"
        await ask.find(on: mac)
        #expect(ask.canBrowseControls)
        windows.changeFirst([.window("Letter", [
            .button("Preview").placed(x: 100, y: 100),
            FakePart(role: "AXTextField", title: "Notes").placed(x: 100, y: 200)
        ])])
        await ask.browseControls(on: mac)
        guard case let .choose(controls, .exactName) = ask.phase else {
            Issue.record("No draft destinations")
            return
        }
        #expect(controls.map(\.name) == ["Notes"])
        let field = try #require(controls.first)
        ask.choose(field, on: mac)
        #expect(ask.phase == .review(field, .type("Meeting at noon"), .exactName))
        #expect(windows.state.withLock { $0.typed.isEmpty })
        windows.edit("AXWindow") { $0.title = "Changed" }
        await ask.approve(on: mac)
        #expect(windows.state.withLock { $0.typed.isEmpty })
    }

    @Test("Editing a suggested action keeps later steps", arguments: [true, false])
    func editChoice(_ search: Bool) async throws {
        let mac = try makeMac(model: FixedAnswer("Preview (button)"))
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "See the draft then Search"
        await ask.find(on: mac)
        if search { await ask.browseControls(on: mac) }
        ask.revise(on: mac)
        #expect(ask.phase == .idle)
        #expect(try ask.preview.get().steps.map(\.value) == ["See the draft", "Search"])
        #expect(windows.pressed.isEmpty)
    }
}

extension DesktopAskTests {
    @Test("A tag names the proposed gesture and stays next to a small control at the screen edge")
    func tags() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Preview"
        await ask.find(on: mac)
        #expect(ask.highlightLabel == "Press")
        let options = mac.ask.services.preferences
        options.pointer = .tag
        options.tint = .violet
        let screen = CGRect(x: -900, y: 0, width: 900, height: 700)
        for atTop in [true, false] {
            let target = CGRect(x: -898, y: atTop ? 678 : 32, width: 14, height: 14)
            let tag = DesktopHighlight(
                target: target,
                visible: screen,
                style: options.pointer,
                tint: options.tint,
                label: ask.highlightLabel
            )
            #expect(tag.below == atTop && tag.frame.contains(target) && tag.frame.midX == target.midX)
            #expect(atTop ? tag.frame.minY < target.minY - 24 : tag.frame.maxY > target.maxY + 24)
        }
    }
}
