import Foundation
import Testing

@Suite("Copper buttons of both apps")
struct ConsentButtonTests {
    struct Row: Sendable, CustomTestStringConvertible {
        let file: String
        let label: String

        var testDescription: String {
            "\(file) \(label)"
        }
    }

    private static let consent = [
        Row(file: "ClientApple/UI/Approvals/ApprovalPanelView.swift", label: "return KitPrimaryButton("),
        Row(file: "ClientApple/UI/Approvals/ApprovalStripView.swift", label: "biometry.verifyingButtonTitle"),
        Row(file: "ClientApple/UI/Approvals/ApprovalStripView.swift", label: "store.approveInline("),
        Row(file: "ClientApple/UI/PasswordInputBarView.swift", label: "Text(\"Mac Password\")"),
        Row(file: "ClientApple/UI/WorkspaceMacUnlockBannerView.swift", label: "Text(\"Unlock\")"),
        Row(file: "HostMac/UI/BiometricReconfirmPanel.swift", label: "Button(\"Allow\""),
        Row(file: "HostMac/UI/DesktopApproveButton.swift", label: "struct DesktopApproveStyle"),
        Row(file: "HostMac/UI/DesktopAskView.swift", label: "Button(\"Find Row\")"),
        Row(file: "HostMac/UI/DesktopAskView.swift", label: "Button(\"Find Page Controls\")"),
        Row(file: "HostMac/UI/DesktopClientView.swift", label: "\"Add Vetro\""),
        Row(file: "HostMac/UI/DesktopFilingView.swift", label: "\"Create & Move"),
        Row(file: "HostMac/UI/DesktopInspectionView.swift", label: "\"Read Text Again\""),
        Row(file: "HostMac/UI/DesktopLinkView.swift", label: "Button(\"Connect to"),
        Row(file: "HostMac/UI/DesktopLinkView.swift", label: "\"Share 1 Control Name\""),
        Row(file: "HostMac/UI/DesktopReadingConsent.swift", label: "desktop.confirmReading("),
        Row(file: "HostMac/UI/DesktopSkillRecorderView.swift", label: "Button(\"Save Skill\")"),
        Row(file: "HostMac/UI/DesktopToolPanel.swift", label: "link.reviewExtra("),
        Row(file: "HostMac/UI/DesktopWindowPreview.swift", label: "Button(\"Move Window\""),
        Row(file: "HostMac/UI/PairingApprovalRow.swift", label: "Button(accept)"),
        Row(file: "HostMac/UI/Settings/AgentHookSection.swift", label: "Button(\"Turn On\")"),
        Row(file: "HostMac/UI/Settings/AskConsent.swift", label: "Button(\"Turn On and Talk\")"),
        Row(file: "HostMac/UI/Settings/AskConsent.swift", label: "Button(\"Turn On\")"),
        Row(file: "HostMac/UI/Settings/DesktopApprovalRow.swift", label: "Button(\"Ask Less Often\")"),
        Row(file: "HostMac/UI/Settings/DesktopSkillRows.swift", label: "Button(\"Add Skill\""),
        Row(file: "HostMac/UI/Settings/RemoteUnlockSection.swift", label: "Button(\"Save Password\")"),
        Row(file: "HostMac/UI/SignInApprovalPanel.swift", label: "Button(\"Open Sign-In Page\"")
    ]

    private static let navigation = [
        Row(file: "ClientApple/UI/Approvals/ApprovalPanelView.swift", label: "title: \"Confirm on Mac\""),
        Row(file: "ClientApple/UI/Approvals/ApprovalStripView.swift", label: "requestBiometricReconfirm()"),
        Row(file: "HostMac/UI/Settings/AskSection.swift", label: "Button(\"Turn On...\")"),
        Row(file: "HostMac/UI/Setup/SetupCodePages.swift", label: "Button(\"Show the Code\")")
    ]

    @Test(
        "Copper is on each button that lets the Mac act or gives a right [control:consent-buttons]",
        arguments: consent
    )
    func consentButton(row: Row) throws {
        #expect(try Self.roles(after: row) == "consent")
    }

    @Test("A button that only goes to the next page has no Copper [control:navigation-buttons]", arguments: navigation)
    func navigationButton(row: Row) throws {
        #expect(try Self.roles(after: row) != "consent")
    }

    @Test("A new Copper button gets its row in the table [control:consent-buttons-count]")
    func eachConsentButtonHasItsRow() throws {
        var found: [String: Int] = [:]
        for app in ["ClientApple/UI", "HostMac/UI"] {
            let names = try FileManager.default.subpathsOfDirectory(atPath: Self.apps.appending(path: app).path)
            for name in names where name.hasSuffix(".swift") && !name.hasPrefix("Kit/") {
                let source = try String(contentsOf: Self.apps.appending(path: "\(app)/\(name)"), encoding: .utf8)
                let count = source.matches(of: Self.fill).filter { $0.role == "consent" }.count
                if count > 0 { found["\(app)/\(name)"] = count }
            }
        }

        #expect(found == Dictionary(grouping: Self.consent, by: \.file).mapValues(\.count))
    }

    private static var fill: Regex<(Substring, role: Substring)> {
        /(?:\.kit\(\.|background\(KitButtonFill\.|role: \.)(?<role>consent|prominent|action)(?!\w)/
    }

    private static var apps: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private static func roles(after row: Row) throws -> String {
        let source = try String(contentsOf: apps.appending(path: row.file), encoding: .utf8)
        let label = try #require(source.range(of: row.label), "\(row)")
        let next = try #require(source[label.upperBound...].firstMatch(of: fill), "\(row)")
        return String(next.role)
    }
}
