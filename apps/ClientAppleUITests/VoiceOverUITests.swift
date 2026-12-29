import XCTest

// [control:client-voiceover-audit]
@MainActor
final class VoiceOverUITests: XCTestCase {
    private static let screenArgument = "--vetro-ui-test-screen"
    private static let textSizeArgument = "-UIPreferredContentSizeCategoryName"
    private static let defaultTextSize = "UICTContentSizeCategoryL"
    private static let minTargetPoints = 43.99

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testSplitSessionVoiceOverElementsAndAudit() throws {
        let app = launch("workspace-split", extraArguments: ["--vetro-ui-test-unlabeled-button"])

        let videoSurface = app.otherElements["workspace.videoSurface"]
        XCTAssertTrue(videoSurface.waitForExistence(timeout: 10), "Video surface VoiceOver element missing")
        XCTAssertEqual(videoSurface.label, "Studio Mac screen")
        XCTAssertEqual(videoSurface.value as? String, "Pointer")

        let trackpad = app.otherElements["workspace.trackpadSurface"]
        XCTAssertTrue(trackpad.waitForExistence(timeout: 10), "Trackpad VoiceOver element missing")
        XCTAssertEqual(trackpad.label, "Trackpad")

        XCTAssertEqual(app.buttons["workspace.toolButton"].label, "Vetro Controls")
        XCTAssertEqual(app.buttons["workspace.toolButton"].value as? String, "Pointer")
        XCTAssertEqual(app.buttons["workspace.key.dictation"].label, "Start Dictation")
        XCTAssertTrue(app.buttons["Space"].exists)
        XCTAssertTrue(app.buttons["Return"].exists)
        XCTAssertTrue(app.buttons["Function Keys"].exists)
        XCTAssertTrue(app.buttons[AuditFixture.unlabeledButton].exists)

        let plantedIssues = try performStrictAudit(
            on: app,
            screen: "workspace-split",
            plantedElement: AuditFixture.unlabeledButton
        )
        XCTAssertTrue(
            plantedIssues.contains(.sufficientElementDescription),
            "Negative control expected performAccessibilityAudit to catch the unlabeled button"
        )
    }

    func testFanNamesEachToolAndChangesTheModel() throws {
        let app = launch("workspace-fan")
        XCTAssertFalse(app.buttons["workspace.display.1"].exists)

        let names = [
            "pointer": "Pointer",
            "touch": "Touch",
            "split": "Split View",
            "keyboard": "Keyboard",
            "commands": "Commands",
            "windows": "Windows",
            "mac": "This Mac"
        ]
        for (tool, name) in names {
            let blade = app.buttons["workspace.tool.\(tool)"]
            XCTAssertTrue(blade.waitForExistence(timeout: 10), "no \(name) tool")
            XCTAssertEqual(blade.label, name)
        }
        XCTAssertTrue(app.buttons["workspace.tool.pointer"].isSelected)
        XCTAssertFalse(app.buttons["workspace.tool.touch"].isSelected)
        try performStrictAudit(on: app, screen: "workspace-fan", types: .vetro.subtracting(.elementDetection))

        tapCenter(of: app.buttons["workspace.tool.touch"])
        let toolButton = app.buttons["workspace.toolButton"]
        XCTAssertTrue(toolButton.waitForExistence(timeout: 5))
        XCTAssertEqual(toolButton.value as? String, "Touch")
        XCTAssertFalse(app.buttons["workspace.tool.pointer"].exists)

        toolButton.tap()
        let mac = app.buttons["workspace.tool.mac"]
        XCTAssertTrue(mac.waitForExistence(timeout: 5))
        let list = app.scrollViews.containing(.button, identifier: "workspace.tool.mac").firstMatch
        if list.exists, !list.frame.contains(mac.frame) { list.swipeUp() }
        tapCenter(of: mac)
        XCTAssertTrue(app.buttons["workspace.disconnectButton"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["workspace.disconnectButton"].label, "End Session")
        XCTAssertTrue(app.buttons["workspace.disconnectButton"].isHittable)
        for name in ["Mac Sound", "Clipboard Sync", "Shortcut Bar"] {
            let row = app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            XCTAssertTrue(row.exists, "no \(name) switch")
        }

        let panel = launch("workspace-mac-panel", extraArguments: AuditFixture.sheetArguments)
        expandSheet(in: panel)
        try performSheetAudit(on: panel, screen: "workspace-mac-panel")
    }

    func testBlackScreensLineVoiceOverAudit() throws {
        let app = launch("workspace-mac-panel-black-screens", extraArguments: AuditFixture.sheetArguments)
        let button = app.buttons["workspace.showPicture"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        XCTAssertEqual(button.label, "Show Picture")
        XCTAssertTrue(app.staticTexts["The screens of this Mac show black."].exists)
        expandSheet(in: app)
        XCTAssertGreaterThanOrEqual(button.frame.height, Self.minTargetPoints)
        try performSheetAudit(on: app, screen: "workspace-mac-panel-black-screens")
    }

    func testCommandsNamesEachRowAndItsKey() throws {
        let app = launch("workspace-commands", extraArguments: AuditFixture.sheetArguments)
        let rows = app.buttons.matching(identifier: "commands.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(rows.element(boundBy: 0).label, "Save, File, Command S")
        XCTAssertEqual(rows.element(boundBy: 1).label, "Save As…, File, Option Shift Command S")
        XCTAssertEqual(rows.element(boundBy: 3).label, "Last Saved, File ▸ Revert To · Not available now")
        XCTAssertFalse(rows.element(boundBy: 3).isEnabled)

        let keep = app.buttons.matching(identifier: "commands.keep")
        XCTAssertEqual(keep.element(boundBy: 0).label, "Remove Key")
        XCTAssertEqual(keep.element(boundBy: 2).label, "Keep as Key")
        try performSheetAudit(
            on: app,
            screen: "workspace-commands",
            systemKeyboardTop: app.searchFields["commands.searchField"].frame.maxY
        )
    }

    func testKeptCommandsHaveTheirNamesAndTheirState() throws {
        let app = launch("workspace-commands-start")
        let rows = app.buttons.matching(identifier: "commands.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(rows.element(boundBy: 0).label, "Save, File, Command S")
        XCTAssertEqual(
            rows.element(boundBy: 1).label,
            "Save As…, File · Not available now, Option Shift Command S"
        )
        XCTAssertFalse(rows.element(boundBy: 1).isEnabled)

        let bar = launch("workspace-split", extraArguments: ["--vetro-ui-test-kept-command"])
        let kept = bar.buttons.matching(identifier: "workspace.keptCommand")
        XCTAssertTrue(kept.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(kept.element(boundBy: 0).label, "Save, File")
        XCTAssertEqual(kept.element(boundBy: 1).label, "Save As…, File")
        try performStrictAudit(on: bar, screen: "workspace-split-kept-command")
    }

    func testFullSessionVoiceOverAudit() throws {
        let app = launch("workspace-full-touch")
        let videoSurface = app.otherElements["workspace.videoSurface"]
        XCTAssertTrue(videoSurface.waitForExistence(timeout: 10))
        XCTAssertEqual(videoSurface.value as? String, "Touch")
        XCTAssertFalse(app.otherElements["workspace.trackpadSurface"].exists)
        try performStrictAudit(on: app, screen: "workspace-full-touch")

        try show("workspace-full-keyboard", in: app)
        XCTAssertTrue(app.buttons["Space"].waitForExistence(timeout: 10))
        try performStrictAudit(on: app, screen: "workspace-full-keyboard")
    }

    func testEndedSessionAndLockedMacNameTheCauseAndTheStep() throws {
        let app = launch("lobby-asleep")
        let ended = app.descendants(matching: .any)["lobby.sessionEnd"]
        XCTAssertTrue(ended.waitForExistence(timeout: 10))
        XCTAssertEqual(ended.label, "Studio Mac went to sleep.")
        XCTAssertEqual(ended.value as? String, "Wake it from here. This works on the network of the Mac.")
        XCTAssertEqual(app.buttons["lobby.sessionEnd.action"].label, "Wake Mac")
        try performStrictAudit(on: app, screen: "lobby-asleep")

        try show("workspace-locked", in: app)
        let locked = app.descendants(matching: .any)["workspace.inputBlockBanner"]
        XCTAssertTrue(locked.waitForExistence(timeout: 5))
        XCTAssertEqual(locked.label, "The Mac is locked.")
        XCTAssertEqual(
            locked.value as? String,
            UIDevice.current.userInterfaceIdiom == .pad
                ? "To unlock it with Vetro, use an iPhone."
                : "Turn on Unlock With iPhone in Vetro for Mac."
        )

        try show("lobby-waiting", in: app)
        let waiting = app.descendants(matching: .any)["lobby.reconnection"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 5))
        XCTAssertEqual(waiting.label, "This device has no network.")
        let mac = app.buttons.matching(identifier: "lobby.mac").firstMatch
        XCTAssertEqual(mac.label, "Studio Mac, This device has no network.")
        for button in ["lobby.reconnection.cancel", "lobby.settingsButton", "lobby.addMacButton"] {
            XCTAssertTrue(app.buttons[button].isHittable, button)
        }
        try performStrictAudit(on: app, screen: "lobby-waiting")
    }

    func testCardOfALostConnectionSaysWhatFollowsAndCloses() throws {
        let app = launch("lobby-no-network")
        let ended = app.descendants(matching: .any)["lobby.sessionEnd"]
        XCTAssertTrue(ended.waitForExistence(timeout: 10))
        XCTAssertEqual(ended.label, "Studio Mac")
        XCTAssertEqual(
            ended.value as? String,
            "The connection failed. Check the network, then try again. Vetro tries again when the network changes."
        )
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertEqual(app.buttons["lobby.sessionEnd.action"].label, "Connect Again")
        }
        try performStrictAudit(on: app, screen: "lobby-no-network")

        let close = app.buttons["lobby.sessionEnd.close"]
        XCTAssertEqual(close.label, "Close")
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(ended.waitForNonExistence(timeout: 5))
    }

    func testViewOnlyAndForcedReadOnlySessionVoiceOverAudit() throws {
        let viewOnly = launch(
            "workspace-split",
            extraArguments: ["--vetro-ui-test-view-only", "--vetro-ui-test-shortcut-bar"]
        )
        let toolButton = viewOnly.buttons["workspace.toolButton"]
        XCTAssertTrue(toolButton.waitForExistence(timeout: 10))
        XCTAssertEqual(toolButton.value as? String, "View-Only is on.")
        XCTAssertFalse(viewOnly.buttons["workspace.key.dictation"].isEnabled)
        XCTAssertTrue(viewOnly.buttons["workspace.shortcut.copy"].isEnabled)
        let message = viewOnly.descendants(matching: .any)["workspace.inputBlockBanner"]
        XCTAssertEqual(message.label, "View-Only is on.")
        try performStrictAudit(on: viewOnly, screen: "workspace-split-view-only")
        XCTAssertTrue(message.exists, "The message left during the audit")
    }

    func testTailnetCardReadsReadyOnceAndKeepsTheAccountActions() throws {
        let app = launch("tailnet-join-card")
        let ready = app.staticTexts["Reach Studio Mac from anywhere, Ready on Wi-Fi and cellular"]
        XCTAssertTrue(ready.exists)
        XCTAssertFalse(ready.isSelected)
        XCTAssertTrue(app.buttons["Sign in to your tailnet"].exists)
        XCTAssertTrue(app.buttons["Use another account"].exists)
        try performStrictAudit(on: app, screen: "tailnet-join-card")
    }

    func testMacDetailsReadsTheReachInstructionsAndKeepsSignInSeparate() throws {
        let app = launch("mac-details")
        XCTAssertTrue(app.staticTexts["Studio Mac"].waitForExistence(timeout: 10))
        let instructions = "Reach Studio Mac from anywhere, "
            + "Sign in one time on this device to use the Tailscale network of Studio Mac."
        XCTAssertTrue(app.staticTexts[instructions].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Sign in to your tailnet"].isHittable)
        try performStrictAudit(on: app, screen: "mac-details")
    }

    func testPracticeAndSessionSheetsVoiceOverAudit() throws {
        let app = launch("workspace-practice")
        let skip = app.buttons["workspace.guideCard.close"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        XCTAssertEqual(skip.label, "Skip Practice")
        XCTAssertGreaterThanOrEqual(skip.frame.height, Self.minTargetPoints)
        let step = app.descendants(matching: .any)["workspace.guideCard.text"]
        XCTAssertEqual(step.label, "Slide one finger to move the pointer on your Mac.")
        XCTAssertEqual(step.value as? String, "1 of 5")
        try performStrictAudit(on: app, screen: "workspace-practice")

        try show("gesture-list", in: app)
        XCTAssertTrue(app.staticTexts["Gestures"].waitForExistence(timeout: 10))
        try performStrictAudit(on: app, screen: "gesture-list")

        try show("display-focus", in: app)
        XCTAssertTrue(app.staticTexts["Windows"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.switches["function.vetroDisplay"].label, "Vetro Display")
        for (size, name) in [("large", "Large"), ("standard", "Standard"), ("moreSpace", "More Space")] {
            let option = app.buttons["windows.textSize.\(size)"]
            XCTAssertEqual(option.label, name)
            XCTAssertEqual(option.isSelected, size == "large")
            XCTAssertGreaterThanOrEqual(option.frame.height, Self.minTargetPoints)
        }
        try performStrictAudit(on: app, screen: "display-focus")

        try show("mac-resources", in: app)
        XCTAssertTrue(app.staticTexts["Mac Resources"].waitForExistence(timeout: 10))
        try performStrictAudit(on: app, screen: "mac-resources")

        try show("lobby", in: app)
        if UIDevice.current.userInterfaceIdiom == .phone {
            let details = app.buttons["Details for Studio Mac"]
            XCTAssertTrue(details.waitForExistence(timeout: 10))
            XCTAssertGreaterThanOrEqual(min(details.frame.width, details.frame.height), Self.minTargetPoints)
        }
        try performStrictAudit(on: app, screen: "lobby")

        try show("connection-check", in: app)
        let connect = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Connect via")).firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(connect.frame.height, Self.minTargetPoints)
        try performStrictAudit(on: app, screen: "connection-check")

        try show("settings-start", in: app)
        XCTAssertTrue(app.staticTexts["When Vetro Opens"].waitForExistence(timeout: 10))
        try performStrictAudit(on: app, screen: "settings-start")

        try show("settings-device-groups", in: app)
        XCTAssertTrue(app.staticTexts["Device Groups"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["Name"].exists)
        try performStrictAudit(on: app, screen: "settings-device-groups")

        try show("mac-update", in: app)
        XCTAssertTrue(app.staticTexts["Mac App Update"].waitForExistence(timeout: 10))
        try performStrictAudit(on: app, screen: "mac-update")
    }

    func testFrenchSessionLaunchRendersLocalizedTextAndPassesAudit() throws {
        let app = launch(
            "workspace-split",
            extraArguments: ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR"]
        )

        XCTAssertTrue(app.otherElements["workspace.videoSurface"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["workspace.toolButton"].label, "Commandes Vetro")
        XCTAssertEqual(app.buttons["workspace.key.dictation"].label, "Lancer la dictée")

        try performStrictAudit(on: app, screen: "workspace-split-fr")
    }

    private func tapCenter(of rotatedElement: XCUIElement) {
        rotatedElement.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func expandSheet(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["workspace.disconnectButton"].waitForExistence(timeout: 5))
        let grabber = app.buttons["Sheet Grabber"]
        if grabber.exists {
            grabber.tap()
        }
    }

    private func show(_ screen: String, in app: XCUIApplication) throws {
        try app.open(XCTUnwrap(URL(string: "vetro://ui-test-screen/\(screen)")))
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
    }

    private func launch(
        _ screen: String,
        extraArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [Self.screenArgument, screen, Self.textSizeArgument, Self.defaultTextSize]
        app.launchArguments += extraArguments
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}

extension VoiceOverUITests {
    func testOpenControlsHideTheMacKeysFromAccessibility() {
        let app = launch("workspace-fan")
        let keys = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "workspace.key."))
        let picture = app.otherElements["workspace.videoSurface"]
        let trackpad = app.otherElements["workspace.trackpadSurface"]
        XCTAssertTrue(app.buttons["workspace.tool.touch"].waitForExistence(timeout: 10))
        let split = app.buttons["workspace.tool.split"].isEnabled
        XCTAssertEqual(keys.count, 0)
        XCTAssertFalse(picture.exists)
        XCTAssertFalse(trackpad.exists)
        app.buttons["workspace.toolButton"].tap()
        XCTAssertTrue(keys.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(picture.waitForExistence(timeout: 5))
        XCTAssertTrue(split ? trackpad.waitForExistence(timeout: 5) : !trackpad.exists)
    }

    func testReconnectingMacHasOneStatusAndACancelButton() {
        let app = launch("lobby-reconnecting")
        let status = app.descendants(matching: .any).matching(identifier: "lobby.reconnection")
        XCTAssertTrue(status.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(status.count, 1)
        XCTAssertTrue(status.firstMatch.label.contains("Studio Mac"))
        XCTAssertEqual(status.firstMatch.value as? String, "Attempt 2 of 5")
        XCTAssertTrue(app.buttons["lobby.reconnection.cancel"].isHittable)
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertTrue(app.buttons["Details for Studio Mac"].isHittable)
            XCTAssertFalse(app.buttons.matching(identifier: "lobby.mac").allElementsBoundByIndex.contains {
                $0.label.hasPrefix("Studio Mac, Checking")
            })
        } else {
            let connect = app.buttons["lobby.connect"]
            XCTAssertFalse(connect.exists)
            let cancel = app.buttons["lobby.reconnection.cancel"]
            XCTAssertGreaterThanOrEqual(cancel.frame.height, Self.minTargetPoints)
            let macs = app.buttons.matching(identifier: "lobby.mac")
            macs.matching(NSPredicate(format: "label BEGINSWITH %@", "MacBook Pro")).firstMatch.tap()
            XCTAssertTrue(connect.waitForExistence(timeout: 5))
            XCTAssertTrue(connect.isEnabled)
            XCTAssertFalse(cancel.exists)
            macs.matching(NSPredicate(format: "label BEGINSWITH %@", "Studio Mac")).firstMatch.tap()
            XCTAssertTrue(cancel.waitForExistence(timeout: 5))
            XCTAssertFalse(connect.exists)
            cancel.tap()
            XCTAssertTrue(connect.waitForExistence(timeout: 5))
            XCTAssertFalse(status.firstMatch.exists)
        }
    }

    func testNotificationHistoryFromConnectedMac() {
        let app = launch("workspace-mac-panel", extraArguments: ["--vetro-ui-test-notifications"])
        let bell = app.buttons["notifications.open"]
        XCTAssertTrue(bell.waitForExistence(timeout: 5))
        XCTAssertEqual(bell.value as? String, "Unread")
        bell.tap()
        XCTAssertTrue(app.navigationBars["Notifications"].waitForExistence(timeout: 5))
        let clear = app.buttons["notifications.clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 4))
        clear.tap()
        let confirm = app.buttons["Clear History"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["No notifications yet"].waitForExistence(timeout: 4))
        app.buttons["Done"].tap()
        XCTAssertTrue(bell.waitForExistence(timeout: 4))
        XCTAssertNotEqual(bell.value as? String, "Unread")
    }

    func testCommandSearchOpensAnEditableAskDraft() {
        let app = launch("workspace-commands")
        let request = app.buttons["commands.ask"]
        XCTAssertTrue(request.waitForExistence(timeout: 5))
        XCTAssertTrue(request.isHittable)
        XCTAssertLessThanOrEqual(request.frame.maxY, app.searchFields["commands.searchField"].frame.minY)
        XCTAssertTrue(app.buttons.matching(identifier: "commands.row").firstMatch.isHittable)
        request.tap()
        let editor = app.descendants(matching: .any)["ask.draft"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 4))
        XCTAssertEqual(editor.value as? String, "sa")
        let action = app.buttons["ask.start"]
        XCTAssertTrue(action.waitForExistence(timeout: 4))
        XCTAssertEqual(action.label, "Find This on the Screen")
        app.segmentedControls["ask.mode"].buttons["Show Me"].tap()
        XCTAssertEqual(action.label, "Show Me")
        XCTAssertFalse(app.buttons["approval.approve"].exists)
    }

    func testVetroControlsOfferTheOtherDisplay() {
        let app = launch("workspace-split", extraArguments: ["--vetro-ui-test-two-displays"])
        let controls = app.buttons["workspace.toolButton"]
        XCTAssertTrue(controls.waitForExistence(timeout: 5))
        controls.tap()
        let current = app.buttons["workspace.display.1"]
        let other = app.buttons["workspace.display.2"]
        XCTAssertTrue(current.waitForExistence(timeout: 4))
        XCTAssertTrue(current.isSelected)
        XCTAssertEqual(other.label, "Built-in Display")
        XCTAssertGreaterThanOrEqual(other.frame.height, Self.minTargetPoints)
        other.tap()
        XCTAssertTrue(other.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.buttons["workspace.tool.windows"].exists)
    }

    func testFreeUpSpaceVoiceOverAudit() throws {
        let app = launch("free-up-space")
        XCTAssertTrue(app.buttons["cleanup.main"].waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(app.buttons["cleanup.main"].frame.height, Self.minTargetPoints)
        XCTAssertGreaterThan(app.switches.count, 1)
        try performStrictAudit(on: app, screen: "free-up-space")
        for name in ["group", "result", "too-old"] {
            try show("free-up-space-\(name)", in: app)
            try performStrictAudit(on: app, screen: "free-up-space-\(name)")
        }
    }

    func testWindowsSheetVoiceOverAudit() throws {
        let app = launch("display-focus-two")
        XCTAssertTrue(app.buttons["windows.two"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["windows.two"].isSelected)
        XCTAssertEqual(app.buttons["windows.two"].value as? String, "Notes and Mail")
        XCTAssertEqual(app.buttons["windows.half.0"].label, "Left half")
        XCTAssertEqual(app.buttons["windows.half.1"].label, "Right half")
        XCTAssertTrue(app.buttons["Downloads, Finder, Bring Here"].exists)
        try performStrictAudit(on: app, screen: "display-focus-two")
        for name in ["refused", "view-only", "old-mac", "black-screens"] {
            try show("display-focus-\(name)", in: app)
            XCTAssertTrue(app.staticTexts["Windows"].waitForExistence(timeout: 10))
            try performStrictAudit(on: app, screen: "display-focus-\(name)")
        }
    }

    func testVoiceOverReadsRefreshAndCleanInTheStatusWidget() throws {
        for (screen, refreshCount, cleanCount) in [("mac-status-widgets", 4, 2), ("mac-status-widgets-more", 7, 2)] {
            let app = launch(screen)
            let refresh = app.buttons.matching(NSPredicate(format: "label == 'Refresh'"))
            XCTAssertTrue(refresh.firstMatch.waitForExistence(timeout: 10))
            XCTAssertEqual(refresh.count, refreshCount, "\(screen) [control:widget-control-names]")
            XCTAssertEqual(app.buttons.count, refreshCount, screen)
            XCTAssertEqual(app.links.matching(NSPredicate(format: "label == 'Clean'")).count, cleanCount, screen)
            try performStrictAudit(on: app, screen: screen, types: .sufficientElementDescription)
        }
    }

    func testPhotosAndImagesVoiceOverAudit() throws {
        let app = launch("send-photos")
        XCTAssertTrue(app.buttons["photos.cancel"].waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(app.buttons["photos.cancel"].frame.height, Self.minTargetPoints)
        try performStrictAudit(on: app, screen: "send-photos")
        try show("send-photos-result", in: app)
        XCTAssertTrue(app.buttons["photos.done"].waitForExistence(timeout: 10))
        try performStrictAudit(on: app, screen: "send-photos-result")
        try show("clipboard-large-image", in: app)
        XCTAssertTrue(app.buttons["Send as File"].waitForExistence(timeout: 10))
        try performStrictAudit(on: app, screen: "clipboard-large-image")
    }
}
