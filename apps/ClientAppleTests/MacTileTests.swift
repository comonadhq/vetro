import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("The tiles of This Mac", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct MacTileTests {
    @Test("Groups preserve the reading order and distribute a short row across the width")
    func groupLayout() {
        let groups = MacTile.Group.allCases.map { group in MacTile.allCases.filter { $0.group == group } }
        #expect(groups.flatMap { $0 } == MacTile.allCases)
        #expect(groups[1] == [.lockMac, .sleepMac])
        let grid = MacTileGrid(minWidth: 92)
        #expect(grid.columns(in: 400, items: 3) == 3)
        #expect(grid.columns(in: 400, items: 6) == 3)
        #expect(grid.columns(in: 400, items: 2) == 2)
        #expect(grid.columns(in: 45, items: 5) == 1)
    }

    @Test("Each tile has its place in the one list, and each function of This Mac has a home [control:mac-tiles-order]")
    func eachTileHasItsPlace() {
        #expect(MacTile.allCases == [
            .sendClipboard, .sendPhotos, .sendFile,
            .lockMac, .sleepMac,
            .zoom, .trackingSpeed, .gamepad, .pencil, .simulatorFingers,
            .macResources, .freeUpSpace, .removeApp,
            .macAppUpdate, .macDetails, .settings
        ])
        let elsewhere: [VetroFunction] = [.switchMac, .macSound, .clipboardSync, .shortcutBar, .endSession]
        let functions = MacTile.allCases.compactMap(\.function)
        #expect(Set(functions.map(\.id)).count == functions.count)
        #expect(Set((functions + elsewhere).map(\.id)) == Set(VetroFunction.thisMac.map(\.id)))
    }

    @Test(
        "A tile that this device or this Mac cannot have stays out [control:mac-tiles-shown]",
        arguments: [true, false]
    )
    func missingTilesStayOut(isPhone: Bool) async throws {
        let store = try await makeDisplayFocusClientFixture(isPhone: isPhone).store
        let always = MacTile.allCases.filter { ![.pencil, .simulatorFingers].contains($0) }
        #expect(store.macTiles(hasMacDetails: true) == (isPhone ? always : MacTile.allCases.filter {
            $0 != .simulatorFingers
        }))
        #expect(!store.macTiles(hasMacDetails: false).contains(.macDetails))
        store.shownFunction = .simulatorFingers
        #expect(store.macTiles(hasMacDetails: true).contains(.simulatorFingers))
        for tile in store.macTiles(hasMacDetails: true) where ![.sendPhotos, .sendFile, .zoom].contains(tile) {
            #expect(store.macAction(of: tile)?.function == tile.function, "\(tile)")
        }
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "A mode that cannot start stays off with its reason, and a mode that is on goes off [control:mac-tiles-blocked]"
    )
    func blockedModeOnlyGoesOff() async throws {
        let store = try await makeDisplayFocusClientFixture(features: .v1Baseline.subtracting(.gamepad)).store
        let facts = store.functionFacts
        let mode = try #require(store.macAction(of: .gamepad))
        #expect(!mode.isReady(facts))
        #expect(VetroAction(.gamepad, isOn: true) {}.isReady(facts))
        #expect(VetroAction(.lockMac) {}.isReady(facts))
        #expect(FunctionBlock.notes(on: store.notedInThisMac, facts: facts) == [
            "Gamepad: Vetro on the Mac is too old for this. Update Vetro on the Mac."
        ])
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "The first use of each mode shows its sentence one time [control:mode-hint-once]",
        arguments: MacMode.allCases
    )
    func modeShowsItsHintOnce(mode: MacMode) async throws {
        let defaults = try #require(UserDefaults(suiteName: "vetro.mode-hint.\(UUID().uuidString)"))
        defaults.set(true, forKey: TouchGestureGuidePreference.dismissedStorageKey)
        let phone = try await makeDisplayFocusClientFixture(
            features: .v1Baseline,
            productivityConfig: ClientProductivityConfiguration(gestureGuideDefaults: defaults),
            isPhone: false
        )
        let store = phone.store
        try await phone.transport.enqueueInbound(.control(.device(.simulatorState(.ready))))
        try await waitForClientCondition(label: "the Simulator") { store.simulatorState == .ready }
        func start() async throws {
            try await #require(store.macModes.first { $0.function == mode.function }).run()
        }
        try await start()
        let card = GuideCard.hint(.mode(mode))
        #expect(store.visibleGuideCard == card)
        #expect(store.openMessages.contains { $0.id.kind == .guide })
        #expect(card.shownSentence(for: .touch, needsKeyboard: false, rules: .content).key == mode.function.sentence
            .key)
        #expect(store.guideCardDidShow(card))
        store.closeGuideCard()

        try await start()
        try await start()
        #expect(store.works(mode))
        #expect(store.visibleGuideCard == nil)
        #expect(ToolHintPreference.load(from: defaults) == [.mode(mode)])
        await store.disconnect(reason: "test complete")
    }

    @Test("The gamepad ends no step of the practice, and its hint follows the last card [control:mode-hint-practice]")
    func gamepadLeavesThePractice() async throws {
        let defaults = try #require(UserDefaults(suiteName: "vetro.mode-practice.\(UUID().uuidString)"))
        let store = try await makeDisplayFocusClientFixture(
            features: .v1Baseline,
            productivityConfig: ClientProductivityConfiguration(gestureGuideDefaults: defaults)
        ).store
        let before = try #require(store.visibleGuideCard)
        store.setGamepad(isOn: true)
        #expect(store.visibleGuideCard == nil)
        store.useGamepad { $0.controller = GamepadState(buttons: .b) }
        store.useGamepad { $0.controller = .neutral }
        await store.sendQueueTail?.value
        #expect(store.touchAndToolbar.practice?.done.isEmpty == true)
        store.setGamepad(isOn: false)
        #expect(store.visibleGuideCard == before)

        store.touchAndToolbar.hasEndedPractice = true
        #expect(store.visibleGuideCard == .practice(.finished))
        store.setGamepad(isOn: true)
        #expect(store.visibleGuideCard == .hint(.mode(.gamepad)))
        store.closeGuideCard()
        #expect(store.visibleGuideCard == nil)
        store.setGamepad(isOn: false)
        #expect(store.visibleGuideCard == nil)
        await store.disconnect(reason: "test complete")
    }

    @Test("The lower edge of a page that goes on cuts a row, and not between two rows [control:page-cut]")
    func lowerEdgeCutsARow() {
        let tiles = (0 ..< 6).map { PageRow(top: CGFloat($0) * 80, bottom: CGFloat($0) * 80 + 70) }
        let sentences = (0 ..< 3).map { PageRow(top: 480 + CGFloat($0) * 260, bottom: 730 + CGFloat($0) * 260) }
        let rows = Set(tiles + sentences)
        for highest in stride(from: CGFloat(80), through: 1250, by: 1) {
            let height = PageCut.height(upTo: highest, rows: rows)
            #expect(height <= highest && highest - height <= 58)
            #expect(rows.contains { $0.isCutWell(at: height) }, "\(highest) gives \(height)")
        }
        #expect(PageCut.height(upTo: 200, rows: []) == 200)
        #expect(PageCut.height(upTo: 200, rows: [PageRow(top: 190, bottom: 260)]) == 200)
        let tooLow = PageCut.height(upTo: 160, rows: rows)
        #expect(tooLow == 132.5)
        #expect(PageCut.height(upTo: 160, atLeast: tooLow, rows: rows) == tooLow)
        #expect(PageCut.height(upTo: 160, atLeast: tooLow + 1, rows: rows) == 160)
    }
}
