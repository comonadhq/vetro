import XCTest

extension XCUIApplication {
    var systemKeyboardTop: CGFloat {
        [otherElements["SystemInputAssistantView"], keyboards.firstMatch]
            .filter(\.exists)
            .map(\.frame.minY)
            .min() ?? .infinity
    }
}

extension XCUIAccessibilityAuditType {
    static let vetro: Self = [.sufficientElementDescription, .trait, .hitRegion, .elementDetection]
}

enum AuditFixture {
    static let sheetArguments = [
        "--vetro-ui-test-black-picture", "--vetro-ui-test-full-picture", "--vetro-ui-test-unlabeled-sheet-button"
    ]
    static let unlabeledButton = "vetro.uiTest.unlabeledButton"
}

@MainActor
extension XCTestCase {
    func audit(
        _ screen: String,
        in app: XCUIApplication,
        buttons: [String: String?] = [:],
        types: XCUIAccessibilityAuditType = .vetro
    ) throws {
        try app.go(to: screen)
        for (identifier, label) in buttons {
            let button = app.buttons[identifier].firstMatch
            XCTAssertTrue(button.appears(), "\(screen): \(identifier)")
            XCTAssertFalse(button.label.isEmpty, "\(screen): \(identifier)")
            if let label {
                XCTAssertEqual(button.label, label, screen)
            }
        }
        try performStrictAudit(
            on: app,
            screen: screen,
            types: types,
            systemKeyboardTop: app.systemKeyboardTop.nextDown
        )
    }

    func performSheetAudit(
        on app: XCUIApplication,
        screen: String,
        systemKeyboardTop: CGFloat = .infinity
    ) throws {
        XCTAssertTrue(app.buttons[AuditFixture.unlabeledButton].appears())
        let plantedIssues = try performStrictAudit(
            on: app,
            screen: screen,
            plantedElement: AuditFixture.unlabeledButton,
            systemKeyboardTop: systemKeyboardTop
        )
        XCTAssertTrue(
            plantedIssues.contains(.sufficientElementDescription),
            "The audit missed the button with no name in \(screen)"
        )
    }

    @discardableResult
    func performStrictAudit(
        on app: XCUIApplication,
        screen: String,
        types: XCUIAccessibilityAuditType = .vetro,
        plantedElement: String? = nil,
        systemKeyboardTop: CGFloat = .infinity
    ) throws -> [XCUIAccessibilityAuditType] {
        var plantedIssues: [XCUIAccessibilityAuditType] = []
        var issues: [String] = []
        try app.performAccessibilityAudit(for: types) { issue in
            if let plantedElement, issue.element?.identifier == plantedElement {
                plantedIssues.append(issue.auditType)
                return true
            }
            if let element = issue.element, element.frame.minY > systemKeyboardTop {
                return true
            }
            let place = issue.element.map { "\($0.label) at \($0.frame)" } ?? issue.detailedDescription
            issues.append("\(issue.auditType.rawValue): \(issue.compactDescription) [\(place)]")
            return true
        }
        XCTAssertTrue(
            issues.isEmpty,
            "Accessibility audit failed on \(screen) with \(issues.count) issue(s):\n"
                + issues.joined(separator: "\n")
        )
        return plantedIssues
    }
}
