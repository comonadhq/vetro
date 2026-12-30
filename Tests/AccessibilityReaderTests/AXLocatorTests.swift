import AskEngine
import CoreGraphics
import CoreProtocol
import Testing
@testable import AccessibilityReader

@Suite("AXLocator deterministic scoring")
struct AXLocatorTests {
    private func frontApp() throws -> FrontApp {
        try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.editor"), name: "Editor"),
            opensWebPages: false
        )
    }

    @Test("AXLocator matches shifted controls via identifier, AXHelp, and ancestor path [prop:voice-ax-locator]")
    func identifierHelpAndShiftedPosition() async throws {
        let initialButton = FakePart(
            role: "AXButton",
            title: "Export",
            identifier: "toolbar-export-btn",
            axHelp: "Export the current document",
            frame: CGRect(x: 40, y: 40, width: 80, height: 24)
        )
        let toolbar = FakePart(role: "AXToolbar", parts: [initialButton])
        let windowFrame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let windows = FakeJobWindows([FakePart(role: "AXWindow", title: "Draft", frame: windowFrame, parts: [toolbar])])
        let reader = AccessibilityReader(port: windows)
        let app = try frontApp()
        guard case let .read(before) = await reader.readScreen(app, includeWindowTitle: true) else {
            Issue.record("Expected initial screen read")
            return
        }
        let targetControl = try #require(before.reading.controls.first)
        let locator = try #require(before.locator(for: targetControl))
        #expect(locator.identifier == "toolbar-export-btn")
        #expect(locator.help == "Export the current document")
        #expect(locator.ancestorRoles == ["AXWindow", "AXToolbar"])
        #expect(locator.normalizedPosition != nil)

        let shiftedButton = FakePart(
            role: "AXButton",
            title: "Export…",
            identifier: "toolbar-export-btn",
            axHelp: "Export the current document",
            frame: CGRect(x: 240, y: 40, width: 90, height: 24)
        )
        let otherButton = FakePart(
            role: "AXButton",
            title: "Export",
            identifier: "footer-export-btn",
            frame: CGRect(x: 40, y: 520, width: 80, height: 24)
        )
        let movedToolbar = FakePart(role: "AXToolbar", parts: [shiftedButton])
        let footer = FakePart(role: "AXGroup", parts: [otherButton])
        windows.changeFirst([
            FakePart(role: "AXWindow", title: "Draft", frame: windowFrame, parts: [movedToolbar, footer])
        ])
        guard case let .read(after) = await reader.readScreen(app, includeWindowTitle: true) else {
            Issue.record("Expected post-shift screen read")
            return
        }
        guard case let .unique(matched, score) = after.match(locator) else {
            Issue.record("Expected unique match for identifier-backed shifted button")
            return
        }
        #expect(matched.name == "Export…")
        #expect(score >= AXLocatorMatcher.relocationScore)
        #expect(after.relocated(targetControl, from: before)?.name == "Export…")
    }

    @Test("Identifier-backed relocation handles same-frame rename and occupied original frame [prop:voice-ax-locator]")
    func identifierRelocationSameFrameAndOccupiedFrame() async throws {
        let windowFrame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let origFrame = CGRect(x: 40, y: 40, width: 80, height: 24)
        func draftWindow(_ buttons: [FakePart]) -> FakePart {
            FakePart(
                role: "AXWindow",
                title: "Draft",
                frame: windowFrame,
                parts: [FakePart(role: "AXToolbar", parts: buttons)]
            )
        }
        let initial = FakePart(role: "AXButton", title: "Export", identifier: "toolbar-export-btn", frame: origFrame)
        let windows = FakeJobWindows([draftWindow([initial])])
        let reader = AccessibilityReader(port: windows)
        let app = try frontApp()
        guard case let .read(before) = await reader.readScreen(app, includeWindowTitle: true) else {
            Issue.record("Expected initial screen read")
            return
        }
        let target = try #require(before.reading.controls.first)

        let renamedSame = FakePart(
            role: "AXButton", title: "Export…", identifier: "toolbar-export-btn", frame: origFrame
        )
        windows.changeFirst([draftWindow([renamedSame])])
        guard case let .read(afterRename) = await reader.readScreen(app, includeWindowTitle: true) else {
            Issue.record("Expected rename read")
            return
        }
        #expect(afterRename.relocated(target, from: before)?.name == "Export…")

        let replacement = FakePart(role: "AXButton", title: "Export", identifier: "other-export-btn", frame: origFrame)
        let moved = FakePart(
            role: "AXButton",
            title: "Export…",
            identifier: "toolbar-export-btn",
            frame: CGRect(x: 240, y: 40, width: 90, height: 24)
        )
        windows.changeFirst([draftWindow([replacement, moved])])
        guard case let .read(afterOccupied) = await reader.readScreen(app, includeWindowTitle: true) else {
            Issue.record("Expected occupied-frame read")
            return
        }
        let found = try #require(afterOccupied.relocated(target, from: before))
        #expect(found.name == "Export…" && afterOccupied.frame(of: found)?.minX == 240)

        let unidentified = FakePart(role: "AXButton", title: "Export", frame: origFrame)
        let farRenamed = FakePart(
            role: "AXButton",
            title: "Publish",
            identifier: "toolbar-export-btn",
            frame: CGRect(x: 600, y: 400, width: 90, height: 24)
        )
        windows.changeFirst([draftWindow([unidentified, farRenamed])])
        guard case let .read(afterUnidentifiedTie) = await reader.readScreen(app, includeWindowTitle: true) else {
            Issue.record("Expected unidentified-tie read")
            return
        }
        let filtered = try #require(afterUnidentifiedTie.relocated(target, from: before))
        #expect(filtered.name == "Publish" && afterUnidentifiedTie.frame(of: filtered)?.minX == 600)
    }

    @Test("Identifier-backed relocation handles same-frame rename from AXDescription [prop:voice-ax-locator]")
    func identifierRelocationDescriptionRename() async throws {
        let windowFrame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let origFrame = CGRect(x: 40, y: 40, width: 80, height: 24)
        func draftWindow(_ button: FakePart) -> FakePart {
            FakePart(
                role: "AXWindow",
                title: "Draft",
                frame: windowFrame,
                parts: [FakePart(role: "AXToolbar", parts: [button])]
            )
        }
        let beforeBtn = FakePart(
            role: "AXButton", description: "Export", identifier: "desc-export-btn", frame: origFrame
        )
        let windows = FakeJobWindows([draftWindow(beforeBtn)])
        let reader = AccessibilityReader(port: windows)
        let app = try frontApp()
        guard case let .read(before) = await reader.readScreen(app, includeWindowTitle: true) else {
            Issue.record("Expected initial read")
            return
        }
        let target = try #require(before.reading.controls.first)
        let afterBtn = FakePart(
            role: "AXButton", description: "Export…", identifier: "desc-export-btn", frame: origFrame
        )
        windows.changeFirst([draftWindow(afterBtn)])
        guard case let .read(after) = await reader.readScreen(app, includeWindowTitle: true) else {
            Issue.record("Expected post-rename read")
            return
        }
        #expect(after.relocated(target, from: before)?.name == "Export…")
    }

    @Test("AXLocator breaks ties using ancestor path and refuses ambiguous ties [prop:voice-ax-locator]")
    func ancestorTieBreakAndAmbiguity() {
        let wanted = AXLocator(
            role: "AXButton",
            title: "Details",
            ancestorRoles: ["AXWindow", "AXToolbar"],
            normalizedPosition: .init(x: 0.2, y: 0.1)
        )
        let toolbarMatch = AXLocator(
            role: "AXButton",
            title: "Details",
            ancestorRoles: ["AXWindow", "AXToolbar"],
            normalizedPosition: .init(x: 0.21, y: 0.1)
        )
        let sidebarMatch = AXLocator(
            role: "AXButton",
            title: "Details",
            ancestorRoles: ["AXWindow", "AXSplitGroup", "AXOutline"],
            normalizedPosition: .init(x: 0.8, y: 0.7)
        )
        let toolbarScore = AXLocatorMatcher.score(locator: wanted, against: toolbarMatch)
        let sidebarScore = AXLocatorMatcher.score(locator: wanted, against: sidebarMatch)
        #expect((toolbarScore ?? 0) >= (sidebarScore ?? 0) + AXLocatorMatcher.tieMargin)

        let conflictingID = AXLocator(
            role: "AXButton",
            identifier: "btn-b",
            title: "Details",
            ancestorRoles: ["AXWindow", "AXToolbar"],
            normalizedPosition: .init(x: 0.2, y: 0.1)
        )
        let wantedWithID = AXLocator(
            role: "AXButton",
            identifier: "btn-a",
            title: "Details",
            ancestorRoles: ["AXWindow", "AXToolbar"],
            normalizedPosition: .init(x: 0.2, y: 0.1)
        )
        #expect(AXLocatorMatcher.score(locator: wantedWithID, against: conflictingID) == nil)
    }

    @Test("AXLocator refuses role/subrole mismatches and close ties [prop:voice-ax-locator]")
    func roleMismatchAndAmbiguousScreenMatch() async throws {
        let windowFrame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let first = FakePart(role: "AXButton", title: "Open", frame: CGRect(x: 100, y: 100, width: 80, height: 24))
        let second = FakePart(role: "AXButton", title: "Open", frame: CGRect(x: 105, y: 102, width: 80, height: 24))
        let group = FakePart(role: "AXGroup", parts: [first, second])
        let windows = FakeJobWindows([FakePart(role: "AXWindow", title: "List", frame: windowFrame, parts: [group])])
        let reader = AccessibilityReader(port: windows)
        let app = try frontApp()
        guard case let .read(look) = await reader.readScreen(app, includeWindowTitle: true) else {
            Issue.record("Expected screen read")
            return
        }
        let query = AXLocator(
            role: "AXButton",
            title: "Open",
            ancestorRoles: ["AXWindow", "AXGroup"],
            normalizedPosition: .init(x: 0.18, y: 0.19)
        )
        guard case let .ambiguous(tied, _) = look.match(query) else {
            Issue.record("Expected ambiguous result for near-identical siblings")
            return
        }
        #expect(tied.count == 2)

        let wrongRole = AXLocator(role: "AXCheckBox", title: "Open", ancestorRoles: ["AXWindow", "AXGroup"])
        #expect(look.match(wrongRole) == .none)
    }
}
