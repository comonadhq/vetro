import XCTest

// [control:client-voiceover-audit]
@MainActor
final class VoiceOverUITests: XCTestCase {
    private static let screenArgument = "--vetro-ui-test-screen"
    private static let textSizeArgument = "-UIPreferredContentSizeCategoryName"
    private static let defaultTextSize = "UICTContentSizeCategoryL"
    private static let auditTypes: XCUIAccessibilityAuditType = [
        .sufficientElementDescription,
        .trait,
        .hitRegion,
        .elementDetection
    ]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testSplitSessionVoiceOverElementsAndAudit() throws {
        let app = launch("workspace-split")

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

        try performStrictAudit(on: app, screen: "workspace-split")
    }

    func testFanNamesEachToolAndChangesTheModel() throws {
        let app = launch("workspace-fan")

        let names = [
            "pointer": "Pointer",
            "touch": "Touch",
            "split": "Split View",
            "keyboard": "Keyboard",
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
        try performStrictAudit(on: app, screen: "workspace-fan", types: Self.auditTypes.subtracting(.elementDetection))

        tapCenter(of: app.buttons["workspace.tool.touch"])
        let toolButton = app.buttons["workspace.toolButton"]
        XCTAssertTrue(toolButton.waitForExistence(timeout: 5))
        XCTAssertEqual(toolButton.value as? String, "Touch")
        XCTAssertFalse(app.buttons["workspace.tool.pointer"].exists)

        toolButton.tap()
        XCTAssertTrue(app.buttons["workspace.tool.mac"].waitForExistence(timeout: 5))
        tapCenter(of: app.buttons["workspace.tool.mac"])
        XCTAssertTrue(app.buttons["workspace.disconnectButton"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["workspace.disconnectButton"].label, "End Session")
        expandSheet(in: app)
        try performStrictAudit(on: app, screen: "workspace-mac-panel")
    }

    func testFullSessionVoiceOverAudit() throws {
        let touch = launch("workspace-full-touch")
        let videoSurface = touch.otherElements["workspace.videoSurface"]
        XCTAssertTrue(videoSurface.waitForExistence(timeout: 10))
        XCTAssertEqual(videoSurface.value as? String, "Touch")
        XCTAssertFalse(touch.otherElements["workspace.trackpadSurface"].exists)
        try performStrictAudit(on: touch, screen: "workspace-full-touch")

        let keyboard = launch("workspace-full-keyboard")
        XCTAssertTrue(keyboard.buttons["Space"].waitForExistence(timeout: 10))
        try performStrictAudit(on: keyboard, screen: "workspace-full-keyboard")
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
        XCTAssertFalse(viewOnly.buttons["workspace.pushClipboardButton"].isEnabled)
        XCTAssertTrue(viewOnly.buttons["workspace.shortcut.copy"].isEnabled)
        try performStrictAudit(on: viewOnly, screen: "workspace-split-view-only")

        let readOnly = launch("workspace-mac-panel", extraArguments: ["--vetro-ui-test-read-only"])
        XCTAssertTrue(readOnly.buttons["workspace.readOnlyBadgeButton"].waitForExistence(timeout: 10))
        expandSheet(in: readOnly)
        try performStrictAudit(on: readOnly, screen: "workspace-mac-panel-read-only")
    }

    func testGestureGuideAndSessionSheetsVoiceOverAudit() throws {
        let guide = launch("gesture-guide")
        XCTAssertTrue(guide.staticTexts["Touch Gestures"].waitForExistence(timeout: 10))
        XCTAssertTrue(guide.buttons["gestureGuide.dismissButton"].exists)
        try performStrictAudit(on: guide, screen: "gesture-guide")

        let displayFocus = launch("display-focus")
        XCTAssertTrue(displayFocus.staticTexts["Display & Focus"].waitForExistence(timeout: 10))
        try performStrictAudit(on: displayFocus, screen: "display-focus")

        let resources = launch("mac-resources")
        XCTAssertTrue(resources.staticTexts["Mac Resources"].waitForExistence(timeout: 10))
        try performStrictAudit(on: resources, screen: "mac-resources")

        let macUpdate = launch("mac-update")
        XCTAssertTrue(macUpdate.staticTexts["Mac App Update"].waitForExistence(timeout: 10))
        try performStrictAudit(on: macUpdate, screen: "mac-update")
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

    func testUnlabeledButtonFailsAccessibilityAuditNegativeControl() throws {
        let app = launch("workspace-split", extraArguments: ["--vetro-ui-test-unlabeled-button"])
        XCTAssertTrue(app.buttons["vetro.uiTest.unlabeledButton"].waitForExistence(timeout: 10))

        var capturedDescriptionIssue = false
        try app.performAccessibilityAudit(for: .sufficientElementDescription) { _ in
            capturedDescriptionIssue = true
            return true
        }
        XCTAssertTrue(
            capturedDescriptionIssue,
            "Negative control expected performAccessibilityAudit to catch the unlabeled button"
        )
    }

    private func tapCenter(of rotatedElement: XCUIElement) {
        rotatedElement.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func expandSheet(in app: XCUIApplication) {
        let grabber = app.buttons["Sheet Grabber"]
        XCTAssertTrue(grabber.waitForExistence(timeout: 5))
        grabber.tap()
        XCTAssertTrue(app.buttons["workspace.disconnectButton"].waitForExistence(timeout: 5))
    }

    private func performStrictAudit(
        on app: XCUIApplication,
        screen: String,
        types: XCUIAccessibilityAuditType = auditTypes
    ) throws {
        var issues: [String] = []
        try app.performAccessibilityAudit(for: types) { issue in
            let place = issue.element.map { "\($0.label) at \($0.frame)" } ?? "no element"
            issues.append("\(issue.auditType.rawValue): \(issue.compactDescription) [\(place)]")
            return true
        }
        XCTAssertTrue(
            issues.isEmpty,
            "Accessibility audit failed on \(screen) with \(issues.count) issue(s):\n"
                + issues.joined(separator: "\n")
        )
    }

    private func launch(
        _ screen: String,
        extraArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            Self.screenArgument,
            screen,
            Self.textSizeArgument,
            Self.defaultTextSize
        ] + extraArguments
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
