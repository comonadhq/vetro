import AgentHook
import SwiftUI
import Testing
@testable import VetroHost

@MainActor
@Suite("Ask says that it is in beta, and it gives the steps for each assistant")
struct AskAssistantsTests {
    private let setup = DesktopToolSetup(bundle: "/Applications/Vetro for Mac.app")

    @Test("The page has the command, the check and the way out of an assistant [control:ask-assistant-steps]")
    func pageHasTheSteps() throws {
        let mac = makeRemoteSetupHost(hostTailnet: nil)
        for (client, expected) in [
            (DesktopClient.codex, ["codex mcp add vetro", "codex mcp list", "codex mcp remove vetro"]),
            (.claude, ["claude mcp add --scope user vetro", "claude mcp remove", "allowedTools"]),
            (.openCode, ["opencode mcp add", "opencode mcp list", "opencode.json", "This needs OpenCode 2"]),
            (.cursor, ["Vetro adds one entry to the settings of Cursor", "Add or Remove for Me"])
        ] {
            let page = AskAssistantsSheet(mac: mac, setup: setup, client: client)
            let text = try visibleText(
                of: page,
                size: CGSize(width: 640, height: 640),
                expecting: expected + [
                    "Start a New Session and Ask", "Turn on Ask Vetro in Settings first", "waits 2 minutes",
                    "Allow proposals for actions", "can go to the AI service", "a question in Terminal"
                ]
            )
            #expect(text.showsAll, "\(client) \(text)")
        }
    }

    @Test("Each start of Ask on the Mac says Beta and what it means [control:ask-beta-mark]")
    func startsSayBeta() throws {
        let mac = makeRemoteSetupHost(hostTailnet: nil)
        let views: [(AnyView, CGSize)] = [
            (AnyView(AskPane(controller: mac)), CGSize(width: 620, height: 700)),
            (AnyView(AskConsentSheet(controller: mac)), CGSize(width: 560, height: 700)),
            (AnyView(DesktopTurnOnCard(mac: mac)), CGSize(width: 560, height: 700))
        ]
        for (view, size) in views {
            let text = try visibleText(of: view, size: size, expecting: ["Beta", "It can choose the wrong control"])
            #expect(text.showsAll, "\(text)")
        }
    }
}
