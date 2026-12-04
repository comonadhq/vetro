import Testing
import VetroTailnet

@Suite("VetroTailnet Go library link")
struct VetroTailnetTests {
    @Test("The linked Go library reports the pinned tailscale.com module")
    func linkedLibraryReportsPinnedTailscaleModule() {
        #expect(linkedTailnetVersion() == "tailscale.com@v1.106.3")
    }
}
