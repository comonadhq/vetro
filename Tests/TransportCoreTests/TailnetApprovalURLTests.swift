import CoreProtocol
import Testing
@testable import TransportCore

struct ApprovalURLRow: Sendable, CustomTestStringConvertible {
    let label: String
    let text: String
    let rejection: TailnetApprovalURLRejection?

    var testDescription: String {
        label
    }

    static func passes(_ label: String, _ text: String) -> Self {
        Self(label: label, text: text, rejection: nil)
    }

    static func fails(_ label: String, _ text: String, _ rejection: TailnetApprovalURLRejection) -> Self {
        Self(label: label, text: text, rejection: rejection)
    }
}

@Suite("Tailnet Approval URL Check")
struct TailnetApprovalURLTests {
    @Test("Only https login.tailscale.com /a/<code> passes [control:approval-url-allowlist]", arguments: [
        ApprovalURLRow.passes("approval code", "https://login.tailscale.com/a/1a2b3c4d5e6f"),
        .passes("2048 bytes", approvalURL(byteCount: ControlMessage.maxSignInURLBytes)),
        .fails("over 2048 bytes", approvalURL(byteCount: ControlMessage.maxSignInURLBytes + 1), .tooLong),
        .fails("http", "http://login.tailscale.com/a/1a2b3c4d5e6f", .notHTTPS),
        .fails("longer host", "https://login.tailscale.com.evil.example/a/1a2b3c4d5e6f", .wrongHost),
        .fails("lookalike host", "https://l\u{043E}gin.tailscale.com/a/1a2b3c4d5e6f", .wrongHost),
        .fails("user info", "https://login.tailscale.com@evil.example/a/1a2b3c4d5e6f", .hasUserInfo),
        .fails("port", "https://login.tailscale.com:8443/a/1a2b3c4d5e6f", .hasPort),
        .fails("admin path", "https://login.tailscale.com/admin/settings/keys", .wrongPath),
        .fails(
            "next_url query",
            "https://login.tailscale.com/a/1a2b3c4d5e6f?next_url=https://evil.example",
            .hasQuery
        ),
        .fails("fragment", "https://login.tailscale.com/a/1a2b3c4d5e6f#next", .hasFragment),
        .fails("empty code", "https://login.tailscale.com/a/", .emptyCode),
        .fails("dot segments in the code", "https://login.tailscale.com/a/../admin/settings/keys", .invalidCode),
        .fails("backslash path", "https://login.tailscale.com\\a\\1a2b3c4d5e6f", .malformed),
        .fails("empty port", "https://login.tailscale.com:/a/1a2b3c4d5e6f", .malformed)
    ])
    func approvalURLAllowlist(row: ApprovalURLRow) {
        let expected: Result<String, TailnetApprovalURLRejection> = row.rejection.map { .failure($0) }
            ?? .success(row.text)
        #expect(checkSignInApprovalURL(row.text).map(\.url.absoluteString) == expected)
    }

    @Test("Repeated sign-in checks preserve the URL or first rejection [control:sign-in-validation-order]", arguments: [
        ApprovalURLRow.passes("code", "https://login.tailscale.com/a/code_1-A"),
        .fails("local", "file:///a/test", .notHTTPS),
        .fails("wrong host before query", "https://example.org/a/test?source=other", .wrongHost)
    ])
    func signInValidationOrder(row: ApprovalURLRow) {
        typealias CheckedPage = Result<TailnetApprovalURL, TailnetApprovalURLRejection>
        let input = Result<String, TailnetApprovalURLRejection>.success(row.text)
        let checked = checkSignInApprovalURL(row.text)
        let recheck: (TailnetApprovalURL) -> CheckedPage = { checkSignInApprovalURL($0.url.absoluteString) }
        #expect(input.flatMap(checkSignInApprovalURL) == checked)
        #expect(checked.flatMap(CheckedPage.success) == checked)
        let driverFirst = input.flatMap(checkSignInApprovalURL).flatMap(recheck)
        let together = input.flatMap { checkSignInApprovalURL($0).flatMap(recheck) }
        #expect(driverFirst == together)
        let expected: Result<String, TailnetApprovalURLRejection> = row.rejection.map { .failure($0) }
            ?? .success(row.text)
        #expect(together.map(\.url.absoluteString) == expected)
    }

    private static func approvalURL(byteCount: Int) -> String {
        let prefix = "https://login.tailscale.com/a/"
        return prefix + String(repeating: "c", count: byteCount - prefix.utf8.count)
    }
}
