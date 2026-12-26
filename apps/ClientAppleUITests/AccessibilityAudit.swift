import XCTest

extension XCUIAccessibilityAuditType {
    static let vetro: Self = [.sufficientElementDescription, .trait, .hitRegion, .elementDetection]
}

@MainActor
extension XCTestCase {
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
