import XCTest

// [control:client-voiceover-audit]
@MainActor
final class VoiceOverUITests: XCTestCase {
    private static let minTargetPoints = 43.99

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    // [control:held-voiceover] [control:dictation-in-controls]
    func testASessionPassesTheAudit() throws {
        try requireFullRun()
        try requirePhone()
        try checkThatTheAuditFindsAButtonWithNoName()
        let app = XCUIApplication.showing("workspace-full-touch")
        try audit("workspace-full-touch", in: app, buttons: ["workspace.toolButton": "Vetro Controls"])
        XCTAssertTrue(app.otherElements["workspace.videoSurface"].hasValue("Touch"))
        XCTAssertFalse(app.otherElements["workspace.trackpadSurface"].exists)
        let dictation = app.buttons["workspace.dictate"]
        app.tap("workspace.toolButton")
        XCTAssertTrue(dictation.hasLabel("Dictation"))
        XCTAssertTrue(dictation.isEnabled)
        try audit("workspace-full-keyboard", in: app, buttons: ["Space": nil])
        let fan = ["workspace.disconnectButton": "End Session"]
        try audit("workspace-fan", in: app, buttons: fan, types: .vetro.subtracting(.elementDetection))
        XCTAssertEqual(
            app.buttons["workspace.disconnectButton"].value as? String,
            "Studio Mac · Connected on this network"
        )
        XCTAssertFalse(dictation.exists, "the keyboard has its own microphone")
        try checkTheCards(in: app)

        for screen in ["workspace-held", "workspace-held-offline"] {
            try audit(screen, in: app, buttons: ["workspace.showMacs": nil])
            for control in ["workspace.videoSurface", "workspace.trackpadSurface", "workspace.toolButton"] {
                XCTAssertFalse(app.descendants(matching: .any)[control].exists, "\(control) shows on \(screen)")
            }
        }
    }

    // [control:mac-ways-voice] [control:mac-ways-voice-states]
    func testTheMacsAndTheirPagesPassTheAudit() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("lobby")
        try checkTheListOfTheMacs(in: app)
        try checkTheCardsOfAMac(in: app)

        try app.go(to: "mac-details")
        let reach = "Tailscale, Sign in to Tailscale to reach Studio Mac from here."
        XCTAssertTrue(app.buttons[reach].appears())
        XCTAssertTrue(app.buttons["Sign In to Tailscale"].isHittable)
        try performStrictAudit(on: app, screen: "mac-details")
        try app.go(to: "tailnet-join-card")
        let ready = app.staticTexts["Use Studio Mac from anywhere, Ready on Wi-Fi and cellular"]
        XCTAssertTrue(ready.appears())
        XCTAssertFalse(ready.isSelected)
        XCTAssertTrue(app.buttons["Use Another Account"].exists)
        try performStrictAudit(on: app, screen: "tailnet-join-card")

        let sentence = app.staticTexts["ways.sentence"]
        try app.go(to: "connection-check")
        XCTAssertTrue(sentence.hasLabel("Opens from here with Wi-Fi"))
        let tailscale = app.buttons["ways.tailscale"]
        XCTAssertTrue(tailscale.hasValue("Collapsed"))
        XCTAssertFalse(app.buttons["Use This Way Now"].exists)
        tailscale.tap()
        XCTAssertTrue(app.text(containing: "studio-vetro.tail1a2b3.ts.net").appears())
        XCTAssertTrue(tailscale.hasValue("Expanded"))
        XCTAssertGreaterThanOrEqual(app.buttons["Use This Way Now"].frame.height, Self.minTargetPoints)
        try performStrictAudit(on: app, screen: "connection-check")
        try app.go(to: "mac-ways-asleep")
        XCTAssertTrue(sentence.hasLabel("This Mac is asleep. Vetro checks it only when you ask."))
        XCTAssertTrue(app.buttons["Check Again"].isEnabled)
        try performStrictAudit(on: app, screen: "mac-ways-asleep")
        try app.go(to: "mac-ways-away")
        XCTAssertTrue(sentence.hasLabel("Opens from here with Tailscale"))
        XCTAssertTrue(app.buttons["ways.wifi"].label.contains("Away from its Wi-Fi"))
        try performStrictAudit(on: app, screen: "mac-ways-away")
    }

    // [control:windows-fit-first] [control:widget-control-names]
    func testThePagesPassTheAudit() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("gesture-list")
        for (screen, title) in [
            ("gesture-list", "Gestures"), ("mac-resources", "Mac Resources"), ("settings-start", "When Vetro Opens"),
            ("settings-device-groups", "Device Groups"), ("mac-update", "Update Vetro on this Mac"),
            ("display-focus-refused", "Windows"), ("display-focus-view-only", "Windows")
        ] {
            try app.go(to: screen)
            XCTAssertTrue(app.staticTexts[title].firstMatch.appears(), screen)
            try performStrictAudit(on: app, screen: screen)
        }
        try checkTheGesturesAndTheKeys(in: app)
        try checkWindows(in: app)
        try audit("free-up-space", in: app, buttons: ["cleanup.main": nil])
        XCTAssertGreaterThanOrEqual(app.buttons["cleanup.main"].frame.height, Self.minTargetPoints)
        XCTAssertGreaterThan(app.switches.count, 1)
        for name in ["group", "result", "too-old"] {
            try audit("free-up-space-\(name)", in: app)
        }
        for (screen, name) in [
            ("lend-microphone", "Stop"), ("lend-microphone-ask-off", "Cancel"), ("lend-microphone-hand", "Stop"),
            ("lend-microphone-words", "Stop"), ("lend-microphone-locked", "Talk Again"),
            ("lend-microphone-refused", "Talk Again")
        ] {
            try app.go(to: screen)
            XCTAssertTrue(app.buttons["microphone.button"].hasLabel(name), screen)
            XCTAssertEqual(app.buttons["Open Settings"].exists, screen == "lend-microphone-refused", screen)
            try performStrictAudit(on: app, screen: screen)
        }
        for (screen, refreshCount) in [("mac-status-widgets", 4), ("mac-status-widgets-more", 7)] {
            try audit(screen, in: app, buttons: ["Refresh": nil], types: .sufficientElementDescription)
            XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Refresh'")).count, refreshCount, screen)
            XCTAssertEqual(app.buttons.count, refreshCount, screen)
            XCTAssertEqual(app.links.matching(NSPredicate(format: "label == 'Clean'")).count, 2, screen)
        }
        for (screen, button) in [
            ("send-photos", "photos.cancel"), ("send-photos-result", "photos.done"),
            ("clipboard-large-image", "Send as File")
        ] {
            try audit(screen, in: app, buttons: [button: nil])
        }
    }

    func testTheSheetsOfASessionPassTheAudit() throws {
        try requireFullRun()
        try requirePhone()
        let panel = XCUIApplication.showing("workspace-mac-panel", AuditFixture.sheetArguments)
        openFully(panel)
        try performSheetAudit(on: panel, screen: "workspace-mac-panel")
        let black = XCUIApplication.showing("workspace-mac-panel-black-screens", AuditFixture.sheetArguments)
        XCTAssertTrue(black.buttons["workspace.showPicture"].hasLabel("Show Picture"))
        XCTAssertTrue(black.staticTexts["The screens of this Mac show black."].exists)
        openFully(black)
        try performSheetAudit(on: black, screen: "workspace-mac-panel-black-screens")
        let care = XCUIApplication.showing("workspace-mac-care", AuditFixture.sheetArguments)
        XCTAssertTrue(care.button(startingWith: "Free Up Space").appears())
        try performSheetAudit(on: care, screen: "workspace-mac-care")

        let commands = XCUIApplication.showing("workspace-commands", AuditFixture.sheetArguments)
        let rows = commands.buttons.matching(identifier: "commands.row")
        XCTAssertTrue(rows.firstMatch.appears())
        XCTAssertEqual(rows.element(boundBy: 0).label, "Save, File, Command S")
        XCTAssertEqual(rows.element(boundBy: 1).label, "Save As…, File, Option Shift Command S")
        XCTAssertEqual(rows.element(boundBy: 3).label, "Last Saved, File ▸ Revert To · Not available now")
        XCTAssertFalse(rows.element(boundBy: 3).isEnabled)
        let keep = commands.buttons.matching(identifier: "commands.keep")
        XCTAssertEqual(keep.element(boundBy: 0).label, "Remove Key")
        XCTAssertEqual(keep.element(boundBy: 2).label, "Keep as Key")
        try performSheetAudit(
            on: commands,
            screen: "workspace-commands",
            systemKeyboardTop: commands.searchFields["commands.searchField"].frame.maxY
        )

        let gamepad = XCUIApplication.showing("workspace-gamepad", AuditFixture.sheetArguments)
        gamepad.useVetroControls("Touch the Mac Picture")
        XCTAssertTrue(gamepad.descendants(matching: .any)["gamepad.a"].disappears())
        gamepad.useVetroControls("Gamepad Settings")
        XCTAssertTrue(gamepad.staticTexts["Keys on the Mac"].appears())
        try performSheetAudit(on: gamepad, screen: "workspace-gamepad-settings")
    }
}

extension VoiceOverUITests {
    private func checkThatTheAuditFindsAButtonWithNoName() throws {
        let app = XCUIApplication.showing("workspace-split", ["--vetro-ui-test-unlabeled-button"])
        XCTAssertTrue(app.buttons["workspace.key.dictation"].hasLabel("Start Dictation"))
        for key in ["Space", "Return", "Function Keys"] {
            XCTAssertTrue(app.buttons[key].exists, key)
        }
        XCTAssertTrue(app.buttons[AuditFixture.unlabeledButton].appears())
        let plantedIssues = try performStrictAudit(
            on: app,
            screen: "workspace-split",
            plantedElement: AuditFixture.unlabeledButton
        )
        XCTAssertTrue(plantedIssues.contains(.sufficientElementDescription), "The audit missed a button with no name")
    }

    // [control:fit-pill-hit] [control:fit-message-undo]
    private func checkTheCards(in app: XCUIApplication) throws {
        try audit("workspace-practice", in: app, buttons: ["workspace.guideCard.close": "Skip Practice"])
        let step = app.descendants(matching: .any)["workspace.guideCard.text"]
        XCTAssertEqual(step.label, "Slide one finger to move the pointer.")
        XCTAssertEqual(step.value as? String, "1 of 5")
        try audit("workspace-fit-offer", in: app, buttons: ["workspace.fitPill": "Fit to iPhone"])
        let pill = app.buttons["workspace.fitPill"]
        XCTAssertTrue(pill.isHittable)
        XCTAssertGreaterThanOrEqual(pill.frame.height, Self.minTargetPoints)
        XCTAssertFalse(pill.frame.intersects(app.buttons["workspace.toolButton"].frame))
        XCTAssertFalse(pill.frame.intersects(app.buttons["workspace.zoomButton"].frame))
        try audit("workspace-fitted", in: app, buttons: ["workspace.fitUndo": "Undo"])
        XCTAssertTrue(app.buttons["workspace.fitUndo"].isHittable)
        XCTAssertFalse(app.buttons["workspace.fitUndo"].frame.intersects(app.buttons["workspace.toolButton"].frame))
        for (screen, button) in [
            ("clipboard-ready", "workspace.pasteOnTheMac"), ("workspace-command-sent", "Dismiss")
        ] {
            try audit(screen, in: app, buttons: [button: nil], types: .sufficientElementDescription)
        }
    }

    // [control:first-screen-voice] [control:first-screen-checking]
    private func checkTheListOfTheMacs(in app: XCUIApplication) throws {
        let macs = app.buttons.matching(identifier: "lobby.mac")
        try app.go(to: "lobby")
        XCTAssertTrue(holds {
            macs.allElementsBoundByIndex.map(\.label)
                == ["Studio Mac, Ready", "MacBook Pro, Asleep, Battery 82%, Charging"]
        })
        for name in ["Studio Mac", "MacBook Pro"] {
            let size = app.buttons["Details for \(name)"].frame.size
            XCTAssertGreaterThanOrEqual(min(size.width, size.height), Self.minTargetPoints, name)
        }
        try performStrictAudit(on: app, screen: "lobby")

        try app.go(to: "lobby-checking")
        XCTAssertTrue(holds {
            Set(macs.allElementsBoundByIndex.map(\.label)) == ["Studio Mac, Checking", "MacBook Pro, Checking"]
        })
        XCTAssertEqual(macs.count, 2)
        XCTAssertFalse(app.staticTexts["Contacting Tailscale"].exists)
        XCTAssertFalse(app.activityIndicators.firstMatch.exists)
        XCTAssertFalse(app.buttons["Retry"].exists)
    }

    private func checkTheCardsOfAMac(in app: XCUIApplication) throws {
        let ended = app.descendants(matching: .any)["lobby.sessionEnd"]
        try audit("lobby-asleep", in: app, buttons: ["lobby.sessionEnd.action": "Wake Mac"])
        XCTAssertEqual(ended.label, "Studio Mac went to sleep.")
        XCTAssertEqual(ended.value as? String, "Wake it from here. This works on the network of the Mac.")

        try audit("lobby-no-network", in: app, buttons: [
            "lobby.sessionEnd.action": "Connect Again", "lobby.sessionEnd.close": "Close"
        ])
        XCTAssertEqual(
            ended.value as? String,
            "The connection failed. Check the network, then try again. Vetro tries again when the network changes."
        )
        app.tap("lobby.sessionEnd.close")
        XCTAssertTrue(ended.disappears())

        let status = app.descendants(matching: .any).matching(identifier: "lobby.reconnection")
        try audit("lobby-waiting", in: app, buttons: ["lobby.reconnection.cancel": nil])
        XCTAssertEqual(status.firstMatch.label, "This device has no network.")
        for button in ["lobby.reconnection.cancel", "lobby.settingsButton", "lobby.addMacButton"] {
            XCTAssertTrue(app.buttons[button].isHittable, button)
        }
        try app.go(to: "lobby-reconnecting")
        XCTAssertTrue(status.firstMatch.hasValue("Still looking. Your windows on the Mac stay open."))
        XCTAssertEqual(status.count, 1)
        XCTAssertTrue(app.buttons["lobby.reconnection.cancel"].isHittable)
        XCTAssertTrue(app.buttons["Details for Studio Mac"].isHittable)
    }

    // [control:gesture-list-opens]
    private func checkTheGesturesAndTheKeys(in app: XCUIApplication) throws {
        try app.go(to: "settings-keyboard-trackpad")
        for (row, content) in [("Gestures", "Scroll"), ("Arrange Keys", "Reset Keys to Defaults")] {
            let button = app.button(startingWith: row)
            XCTAssertTrue(button.takesTaps(), row)
            button.tap()
            let element = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH %@", content)).firstMatch
            XCTAssertTrue(element.appears(), "\(row) shows no \(content)")
            app.buttons.matching(identifier: "Close").allElementsBoundByIndex.last?.tap()
            XCTAssertTrue(element.disappears())
        }
    }

    private func checkWindows(in app: XCUIApplication) throws {
        let fit = app.switches["function.vetroDisplay"]
        try app.go(to: "display-focus-off")
        XCTAssertTrue(fit.hasValue("0"))
        XCTAssertEqual(fit.label, "Fit to iPhone")
        XCTAssertLessThan(fit.frame.maxY, app.buttons["windows.one"].frame.minY)
        XCTAssertFalse(app.buttons["windows.textSize.large"].exists)
        try performStrictAudit(on: app, screen: "display-focus-off")

        try audit("display-focus", in: app, buttons: [
            "windows.textSize.large": "Large",
            "windows.textSize.standard": "Standard",
            "windows.textSize.moreSpace": "More Space"
        ])
        for size in ["large", "standard", "moreSpace"] {
            let option = app.buttons["windows.textSize.\(size)"]
            XCTAssertEqual(option.isSelected, size == "large")
            XCTAssertGreaterThanOrEqual(option.frame.height, Self.minTargetPoints)
        }

        try audit("display-focus-two", in: app, buttons: [
            "windows.two": nil, "windows.half.0": "Left half", "windows.half.1": "Right half",
            "Downloads, Finder, Bring Here": nil
        ])
        XCTAssertTrue(app.buttons["windows.two"].isSelected)
        XCTAssertEqual(app.buttons["windows.two"].value as? String, "Notes and Mail")
    }

    private func openFully(_ app: XCUIApplication) {
        XCTAssertTrue(app.scrollViews["workspace.macPanel"].appears())
        let grabber = app.buttons["Sheet Grabber"]
        if grabber.exists {
            grabber.tap()
        }
    }
}
