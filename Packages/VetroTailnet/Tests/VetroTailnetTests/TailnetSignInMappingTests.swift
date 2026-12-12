import Foundation
import NetworkAdapters
import Testing
import TransportCore
import VetroTailnet
@testable import TailnetLive

@Suite("Tailnet library sign-in pages")
struct TailnetSignInMappingTests {
    @Test(
        "The driver rejects invalid sign-in pages without disclosing the URL [control:driver-pinned-sign-in]",
        arguments: [
            ("http://login.tailscale.com/a/test", TailnetApprovalURLRejection.notHTTPS),
            ("file:///a/test", .notHTTPS),
            ("https://example.org/a/test?source=other", .wrongHost),
            ("https://login.tailscale.com/admin/machines", .wrongPath),
            ("https://login.tailscale.com/a/test?source=other", .hasQuery)
        ]
    )
    func rejectsInvalidReply(_ text: String, firstRejection: TailnetApprovalURLRejection) throws {
        let reply = try status(text)
        #expect(throws: TailnetDriverError(invalidReply: "an invalid sign-in URL (\(firstRejection))")) {
            _ = try TailnetNodeStatus(reply)
        }
    }

    @Test("A missing page stays absent and a pinned page keeps its exact code")
    func acceptsMissingOrPinnedPage() throws {
        let text = "https://login.tailscale.com/a/valid_1-A"
        #expect(try TailnetNodeStatus(status(nil)).signInURL == nil)
        #expect(try TailnetNodeStatus(status(text)).signInURL?.absoluteString == text)
    }

    private func status(_ url: String?) throws -> TailnetLibraryStatus {
        let data = try JSONEncoder().encode(url)
        let page = try #require(String(data: data, encoding: .utf8))
        let json = #"{"backendState":"NeedsLogin","signInURL":\#(page),"peers":[]}"#
        return try JSONDecoder().decode(TailnetLibraryStatus.self, from: Data(json.utf8))
    }
}
