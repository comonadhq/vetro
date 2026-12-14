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

    func testTrackpadSessionVoiceOverElementsAndAudit() throws {
        let app = launch("workspace-trackpad")

        let videoSurface = app.otherElements["workspace.videoSurface"]
        XCTAssertTrue(videoSurface.waitForExistence(timeout: 10), "Video surface VoiceOver element missing")
        XCTAssertEqual(videoSurface.label, "Studio Mac screen")

        let trackpad = app.otherElements["workspace.trackpadSurface"]
        XCTAssertTrue(trackpad.waitForExistence(timeout: 10), "Trackpad VoiceOver element missing")
        XCTAssertEqual(trackpad.label, "Trackpad")

        XCTAssertEqual(app.buttons["workspace.disconnectButton"].label, "Disconnect")
        XCTAssertTrue(app.buttons["workspace.statusPillButton"].label.contains("Studio Mac"))
        XCTAssertEqual(app.buttons["workspace.macMenuButton"].label, "Mac")
        XCTAssertEqual(app.buttons["workspace.inputSwitch"].label, "Input")
        XCTAssertEqual(app.buttons["workspace.zoomButton"].label, "Zoom")
        XCTAssertEqual(app.buttons["workspace.deckDictationButton"].label, "Start Dictation")
        XCTAssertEqual(app.buttons["workspace.displayFocusButton"].label, "Display & Focus")
        XCTAssertEqual(app.buttons["workspace.hideDeckButton"].label, "Hide Trackpad")
        XCTAssertEqual(app.buttons["workspace.moreButton"].label, "More")

        try performStrictAudit(on: app, screen: "workspace-trackpad")
    }

    func testKeyboardSessionVoiceOverElementsAndAudit() throws {
        let app = launch("workspace-keyboard")

        let videoSurface = app.otherElements["workspace.videoSurface"]
        XCTAssertTrue(videoSurface.waitForExistence(timeout: 10))
        XCTAssertEqual(videoSurface.label, "Studio Mac screen")
        XCTAssertEqual(app.buttons["workspace.hideDeckButton"].label, "Hide Keyboard")
        XCTAssertTrue(app.buttons["Space"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Return"].exists)
        XCTAssertTrue(app.buttons["Function Keys"].exists)

        try performStrictAudit(on: app, screen: "workspace-keyboard")
    }

    func testFullScreenAndFullScreenTrackpadVoiceOverAudit() throws {
        let fullScreenApp = launch("workspace-fullscreen")
        XCTAssertTrue(fullScreenApp.otherElements["workspace.videoSurface"].waitForExistence(timeout: 10))
        let trackpadModeButton = fullScreenApp.buttons["workspace.fullScreenTrackpadButton"]
        XCTAssertTrue(trackpadModeButton.waitForExistence(timeout: 10))
        XCTAssertEqual(trackpadModeButton.label, "Trackpad Mode")
        XCTAssertEqual(trackpadModeButton.value as? String, "Off")
        XCTAssertEqual(fullScreenApp.buttons["workspace.disconnectButton"].label, "Disconnect")
        XCTAssertTrue(fullScreenApp.buttons["workspace.showDeckButton"].exists)
        XCTAssertEqual(fullScreenApp.buttons["workspace.moreButton"].label, "More")
        try performStrictAudit(on: fullScreenApp, screen: "workspace-fullscreen")

        trackpadModeButton.tap()
        XCTAssertEqual(trackpadModeButton.value as? String, "On")
        try performStrictAudit(on: fullScreenApp, screen: "workspace-fullscreen-trackpad")
    }

    func testViewOnlyAndForcedReadOnlySessionVoiceOverAudit() throws {
        let viewOnlyTrackpad = launch(
            "workspace-trackpad",
            extraArguments: ["--vetro-ui-test-view-only", "--vetro-ui-test-shortcut-bar"]
        )
        XCTAssertTrue(viewOnlyTrackpad.otherElements["workspace.videoSurface"].waitForExistence(timeout: 10))
        XCTAssertTrue(viewOnlyTrackpad.otherElements["workspace.trackpadSurface"].exists)
        XCTAssertTrue(viewOnlyTrackpad.buttons["workspace.statusPillButton"].label.contains("View-Only"))
        XCTAssertFalse(viewOnlyTrackpad.buttons["workspace.deckDictationButton"].isEnabled)
        XCTAssertFalse(viewOnlyTrackpad.buttons["workspace.pushClipboardButton"].isEnabled)
        try performStrictAudit(on: viewOnlyTrackpad, screen: "workspace-trackpad-view-only")

        let viewOnlyKeyboard = launch("workspace-keyboard", extraArguments: ["--vetro-ui-test-view-only"])
        XCTAssertTrue(viewOnlyKeyboard.buttons["workspace.statusPillButton"].label.contains("View-Only"))
        try performStrictAudit(on: viewOnlyKeyboard, screen: "workspace-keyboard-view-only")

        let viewOnlyFullScreen = launch("workspace-fullscreen", extraArguments: ["--vetro-ui-test-view-only"])
        XCTAssertTrue(viewOnlyFullScreen.buttons["workspace.fullScreenTrackpadButton"].waitForExistence(timeout: 10))
        try performStrictAudit(on: viewOnlyFullScreen, screen: "workspace-fullscreen-view-only")

        let readOnlyTrackpad = launch("workspace-trackpad", extraArguments: ["--vetro-ui-test-read-only"])
        XCTAssertTrue(readOnlyTrackpad.buttons["workspace.readOnlyBadgeButton"].waitForExistence(timeout: 10))
        XCTAssertFalse(readOnlyTrackpad.buttons["workspace.deckDictationButton"].isEnabled)
        try performStrictAudit(on: readOnlyTrackpad, screen: "workspace-trackpad-read-only")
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
            "workspace-trackpad",
            extraArguments: ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR"]
        )

        XCTAssertTrue(app.otherElements["workspace.videoSurface"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["workspace.disconnectButton"].label, "Déconnecter")
        XCTAssertEqual(app.buttons["workspace.macMenuButton"].label, "Mac")
        XCTAssertEqual(app.buttons["workspace.inputSwitch"].label, "Saisie")
        XCTAssertEqual(app.buttons["workspace.deckDictationButton"].label, "Lancer la dictée")
        XCTAssertEqual(app.buttons["workspace.hideDeckButton"].label, "Masquer le trackpad")
        XCTAssertEqual(app.buttons["workspace.moreButton"].label, "Plus")

        try performStrictAudit(on: app, screen: "workspace-trackpad-fr")
    }

    func testUnlabeledButtonFailsAccessibilityAuditNegativeControl() throws {
        let app = launch("workspace-trackpad", extraArguments: ["--vetro-ui-test-unlabeled-button"])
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

    private func performStrictAudit(on app: XCUIApplication, screen: String) throws {
        var issues: [String] = []
        try app.performAccessibilityAudit(for: Self.auditTypes) { issue in
            issues.append("\(issue.auditType.rawValue): \(issue.compactDescription) [\(issue.detailedDescription)]")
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
