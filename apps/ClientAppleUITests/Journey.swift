import XCTest

enum TextSize: String {
    case usual = "UICTContentSizeCategoryL"
    case large = "UICTContentSizeCategoryXXXL"
    case largest = "UICTContentSizeCategoryAccessibilityXXXL"
}

/// A notification of the system changes the app that runs, with no second launch.
func postNotice(_ name: String) {
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        CFNotificationName("uk.co.comonad.vetro.ui-test-\(name)" as CFString),
        nil,
        nil,
        true
    )
}

/// `waitForExistence` looks for the first time after one second. This looks at once, and then each 50 ms.
@MainActor
func holds(within seconds: TimeInterval = 10, _ isTrue: () -> Bool) -> Bool {
    let end = ProcessInfo.processInfo.systemUptime + seconds
    while !isTrue() {
        guard ProcessInfo.processInfo.systemUptime < end else {
            return false
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    }
    return true
}

extension XCTestCase {
    func requireFullRun() throws {
        try XCTSkipUnless(FullRun.isOn, "The full run has this test. Set TEST_RUNNER_VETRO_FULL_TESTS=1.")
    }

    @MainActor
    func requirePhone() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "The run on an iPhone has this test.")
    }

    @MainActor
    func requirePad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "The run on an iPad has this test.")
    }
}

extension XCUIApplication {
    static func showing(
        _ screen: String,
        _ arguments: [String] = [],
        textSize: TextSize = .usual,
        isStill: Bool = true
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--vetro-ui-test-screen", screen, "-UIPreferredContentSizeCategoryName", textSize.rawValue
        ] + (isStill ? ["--vetro-ui-test-still"] : []) + arguments
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].appears(within: 20), "\(screen) did not appear")
        return app
    }

    /// A notification of the system changes the screen in the app that runs. The address of the screen does
    /// the same with a start of three seconds, so it is the second way.
    func go(to screen: String) throws {
        let marker = otherElements["vetro.screen.\(screen)"]
        postNotice("screen.\(screen)")
        if marker.appears(within: 2) {
            activate()
        } else {
            try open(XCTUnwrap(URL(string: "vetro://ui-test-screen/\(screen)")))
        }
        XCTAssertTrue(marker.appears(within: 20), "\(screen) did not appear")
    }

    func text(containing words: String) -> XCUIElement {
        descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    func button(startingWith words: String) -> XCUIElement {
        buttons.matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch
    }

    func tap(_ name: String) {
        let button = buttons[name].firstMatch
        XCTAssertTrue(button.appears(), "no \(name) button")
        button.tap()
    }

    func useVetroControls(_ name: String) {
        tap("workspace.toolButton")
        let row = buttons[name].firstMatch
        XCTAssertTrue(row.appears(), "no \(name) in Vetro Controls")
        if row.isHittable {
            row.tapCenter()
        } else {
            row.tap()
        }
    }
}

extension XCUIElement {
    func appears(within seconds: TimeInterval = 10) -> Bool {
        holds(within: seconds) { exists }
    }

    func disappears(within seconds: TimeInterval = 10) -> Bool {
        holds(within: seconds) { !exists }
    }

    func takesTaps(within seconds: TimeInterval = 10) -> Bool {
        holds(within: seconds) { exists && isHittable }
    }

    func hasLabel(_ text: String, within seconds: TimeInterval = 10) -> Bool {
        holds(within: seconds) { exists && label == text }
    }

    func hasValue(_ text: String, within seconds: TimeInterval = 10) -> Bool {
        holds(within: seconds) { exists && value as? String == text }
    }

    /// An answer counts 700 ms after its page opened, and a first tap on a badge at rest only opens it.
    func taps(until isOver: () -> Bool) -> Bool {
        holds {
            if isOver() {
                return true
            }
            if exists, isHittable {
                tap()
            }
            return isOver()
        }
    }

    func tapCenter() {
        coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    func scrollsIntoReach(in app: XCUIApplication) -> Bool {
        guard appears() else {
            return false
        }
        for _ in 0 ..< 8 where !isHittable {
            app.swipeUp()
        }
        return isHittable
    }
}
