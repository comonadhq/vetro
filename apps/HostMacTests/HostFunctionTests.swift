import Testing
@testable import VetroHost

@MainActor
@Suite("Each function has one place on the Mac app")
struct HostFunctionTests {
    @Test("A search finds each function, and the route opens its pane at its row [control:host-function-search]")
    func searchOpensThePaneAtTheRow() {
        for function in HostFunction.all {
            #expect(HostFunction.matching(function.title).first == function, "\(function.id)")
            let route = HostSettingsRoute(function)
            #expect(route.pane == function.pane)
            #expect(route.shown == function)
        }
        #expect(HostFunction.matching("view-only").map(\.id) == ["viewOnly"])
        #expect(HostFunction.matching("unlock").map(\.id) == ["unlockWithIPhone"])
        #expect(HostFunction.matching("unlock").map(\.pane) == [.approvals])
        for (word, id) in [
            ("Gestures", "gestureShortcuts"), ("Cloudflare Access", "cloudflareTunnel"),
            ("Tailnet", "tailscaleAccount"), ("Privacy Policy", "licenses"), ("Terms of Use", "licenses")
        ] {
            #expect(HostFunction.matching(word).map(\.id) == [id])
        }
        #expect(HostFunction.matching("Face ID").map(\.id) == [
            "phoneApproval",
            "unlockWithIPhone"
        ])
        #expect(HostFunction.matching("watch").isEmpty)
        #expect(HostFunction.matching("  ").isEmpty)
    }

    @Test("The window and the panel hold no internal word [control:host-internal-names]")
    func windowHoldsNoInternalWord() throws {
        let window = try HostSources.load()
        let texts = try HostSources.load(from: "HostMac/State").files.filter {
            ["HostRemoteSetupState.swift", "HostConnectStatus.swift", "HostErrorNotice.swift"].contains($0.key)
        }
        let updates = try HostSources.load(from: "HostMac/Updates")
        let ask = try HostSources.load(from: "HostMac/Ask")
        for sources in [window, HostSources(files: texts), updates, ask] {
            #expect(sources.internalWords.isEmpty, "\(sources.internalWords)")
        }
        let planted = window.adding("Text(\"No Client can connect on your tailnet.\")", to: "DevicesPane.swift")
        #expect(planted.internalWords == ["DevicesPane.swift: No Client can connect on your tailnet."])
        for text in ["Look in the Data Protection Keychain.", "An on-device check.", "Reversible steps wait."] {
            let added = window.adding("Text(\"\(text)\")", to: "AskVoiceprintRows.swift")
            #expect(added.internalWords == ["AskVoiceprintRows.swift: \(text)"])
        }
    }

    @Test("Each switch of Ask that shows its name has a sentence under it [control:host-switch-sentence]")
    func switchOfAskHasASentence() throws {
        let window = try HostSources.load()
        #expect(window.switchesWithNoSentence.isEmpty, "\(window.switchesWithNoSentence)")
        let planted = window.adding("Toggle(\n    \"Draw\", isOn: $draws)", to: "DesktopLinkView.swift")
        #expect(planted.switchesWithNoSentence == ["DesktopLinkView.swift: Draw"])
    }
}
