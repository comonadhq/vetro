import Foundation
import Testing
@testable import VetroHost

@MainActor
@Suite("Each function has one place on the Mac app")
struct HostFunctionTests {
    @Test("Each function has one mark in its pane, and its start call is in one file [control:host-function-one-home]")
    func eachFunctionHasOnePlace() throws {
        let sources = try HostSources.load()
        #expect(sources.problems.isEmpty, "\(sources.problems)")
        #expect(Set(HostFunction.all.map(\.id)).count == HostFunction.all.count)
        #expect(Set(HostFunction.all.map(\.title)).count == HostFunction.all.count)

        let secondHome = sources.adding("row.home(.viewOnly)", to: "HostMenuBarView.swift")
        #expect(secondHome.problems == [
            "viewOnly is in [\"HostMenuBarView.swift\", \"RemoteAccessPane.swift\"], not in one file of remoteAccess"
        ])
        let secondStart = sources.adding("controller.setViewOnly(true)", to: "HostMenuBarView.swift")
        #expect(secondStart
            .problems == ["setViewOnly( starts in [\"HostMenuBarView.swift\", \"RemoteAccessPane.swift\"]"])
        let secondStop = sources.adding("controller.turnSharingOff()", to: "HostMenuBarView.swift")
        #expect(secondStop.problems.count == 1)
        let noPermissionHome = sources.replacing(".home(permission.function)", with: "", in: "PermissionsPane.swift")
        #expect(noPermissionHome.problems.count == HostPermission.allCases.count)
        let noHome = sources.replacing(".home(.licenses)", with: "", in: "GeneralPane.swift")
        #expect(noHome.problems == ["licenses is in [], not in one file of general"])
    }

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
        for (word, id) in [
            ("Gestures", "gestureShortcuts"), ("Cloudflare Access", "cloudflareTunnel"),
            ("Tailnet", "tailscaleAccount")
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

    @Test("Pair Device opens over Devices from each link [control:host-pair-route]")
    func pairDeviceOpensOverDevices() {
        #expect(HostSettingsRoute.pairDevice.pane == .devices)
        #expect(HostSettingsRoute.pairDevice.isPairDevicePresented)
        #expect(!HostSettingsRoute(.pairDevice).isPairDevicePresented)
    }

    @Test("The menu bar panel only starts sharing and answers a device [control:host-menu-links]")
    func menuBarPanelChangesNoSetting() throws {
        let panel = try #require(HostSources.load().files["HostMenuBarView.swift"])
        #expect(!panel.contains("Toggle("))
        for call in HostSources.startCalls.keys {
            #expect(!panel.contains(call), "\(call)")
        }
        #expect(!panel.contains("turnSharingOff("))
        #expect(panel.contains("HostSettingsRoute(.viewOnly)"))
        #expect(panel.contains("PairingApprovalCard("))
    }

    @Test("Each error text of the Mac app has a next step and no raw value [control:host-problem-text]")
    func eachErrorHasANextStep() throws {
        let sources = try HostSources.load(from: "HostMac")
        let messages = sources.files.values.flatMap { source in
            source.matches(of: /HostErrorNotice\(\s*area: \.\w+,\s*message: "([^"]*)"/).map { String($0.1) }
        }
        #expect(messages.count >= 11)
        let startup = [LaunchAtStartupError.registrationFailed("raw"), .unregistrationFailed("raw")].map(\.userMessage)
        #expect(!startup.contains { $0.contains("raw") })
        for message in messages + startup + HostKeychainProblem.allCases.map(\.message) {
            #expect(!message.contains("\\("), "\(message)")
            #expect(message.matches(of: /[.!?](?:\s|$)/).count == 2, "\(message)")
        }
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

struct HostSources {
    static let startCalls: [String: Set<String>] = [
        "turnSharingOff(": ["RemoteAccessPane.swift"],
        "turnSharingOn(": ["HostConnectStatusView.swift"],
        "performRemoteSetupAction(.startHosting": [
            "RemoteAccessPane.swift", "PairDeviceSheet.swift", "SetupWaysPage.swift"
        ],
        "setLaunchAtStartup(": ["GeneralPane.swift"],
        "setStaysAwake(": ["RemoteAccessPane.swift", "SetupWaysPage.swift"],
        "selectTailscalePolicyMode(": ["TailscaleAccessGroup.swift"],
        "applyTailscalePeerPolicyDraft(": ["TailscaleAccessGroup.swift"],
        "startCloudflareNamedTunnel(": ["CloudflareSetupSheet.swift"],
        "startSavedCloudflareTunnel(": ["HostCloudflareSectionView.swift"],
        "turnTunnelOff(": ["HostCloudflareSectionView.swift"],
        "applyCloudflareAccessPolicy(": ["CloudflareSetupSheet.swift"],
        "setViewOnly(": ["RemoteAccessPane.swift"],
        "setAllowsOtherTailnetPeers(": ["TailscaleAccessGroup.swift"],
        "renameTailnetNode(": ["RemoteAccessPane.swift"],
        "confirmTailnetSignOut(": ["TailnetGroup.swift"],
        "setQuickTunnelEnabled(": ["CloudflareSetupSheet.swift"],
        "signInToCloudflare(": ["CloudflareSetupSheet.swift"],
        "revokePeer(": ["DevicesPane.swift"],
        "sendTestApproval(": ["ApprovalsPane.swift"],
        "controller.turnAlerts": ["ApprovalsPane.swift"],
        "turnAsk(": ["AskPane.swift"],
        "previewAgentHook(": ["AgentHookSection.swift"],
        "turnOffAgentHook(": ["AgentHookSection.swift"],
        "checkForUpdates(": ["GeneralPane.swift"],
        "setIncludesBetaUpdates(": ["GeneralPane.swift"],
        "setSessionEndAction(": ["SessionEndSection.swift"],
        "setStartsWithBlackScreens(": ["BlackScreensSection.swift"],
        "disableRemoteUnlock(": ["RemoteUnlockSection.swift"],
        "enableRemoteUnlock(": ["RemoteUnlockSection.swift"]
    ]

    let files: [String: String]

    static func load(from folder: String = "HostMac/UI") throws -> Self {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let files = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" } ?? []
        return try Self(files: Dictionary(files.map { file in
            try (file.lastPathComponent, String(contentsOf: file, encoding: .utf8))
        }) { $0 + $1 })
    }

    func adding(_ text: String, to file: String) -> Self {
        Self(files: files.merging([file: text]) { $0 + "\n" + $1 })
    }

    func replacing(_ text: String, with next: String, in file: String) -> Self {
        Self(files: files.merging([file: ""]) { source, _ in source.replacing(text, with: next) })
    }

    var problems: [String] {
        var homes: [String: [String]] = [:]
        for (file, source) in files {
            for mark in source.matches(of: /\.home\(\.(\w+)\)/) {
                homes[String(mark.1), default: []].append(file)
            }
        }
        if files["PermissionsPane.swift"]?.contains(".home(permission.function)") == true {
            for permission in HostPermission.allCases {
                homes[permission.function.id, default: []].append("PermissionsPane.swift")
            }
        }
        let marks = HostFunction.all.compactMap { function -> String? in
            let found = (homes[function.id] ?? []).sorted()
            let isRight = found.count == 1 && function.pane.files.contains(found[0])
            return isRight ? nil : "\(function.id) is in \(found), not in one file of \(function.pane.rawValue)"
        }
        let starts = Self.startCalls.compactMap { call, home -> String? in
            let found = files.filter { $0.value.contains(call) }.map(\.key).sorted()
            return Set(found) == home ? nil : "\(call) starts in \(found)"
        }
        return (marks + starts).sorted()
    }
}

extension HostSources {
    var internalWords: [String] {
        let words = #/
            \b(?:[Tt]ailnet|Client|cloudflared|handshake|payload|endpoint|app\ bundle|API\ token|feed\ URL
            |Data\ Protection\ Keychain|on-device|[Rr]eversible\ steps)\b
        /#
        return files.flatMap { file, source in
            source.split(separator: "\n").filter { !$0.contains("words: [") }
                .flatMap { $0.matches(of: /"((?:[^"\\]|\\.)*)"/) }
                .map { String($0.1) }
                .filter { $0.contains(" ") && $0.firstMatch(of: words) != nil }
                .map { "\(file): \($0)" }
        }
        .sorted()
    }
}

extension HostSources {
    var switchesWithNoSentence: [String] {
        files.filter { $0.key.hasPrefix("Ask") || $0.key.hasPrefix("Desktop") }.flatMap { file, source in
            source.matches(of: /Toggle\(\s*"((?:[^"\\]|\\.)*)"/).compactMap { found -> String? in
                let rest = source[found.range.upperBound...]
                let own = rest.firstRange(of: "Toggle(").map { rest[..<$0.lowerBound] } ?? rest
                return own.contains(".labelsHidden()") ? nil : "\(file): \(found.1)"
            }
        }
        .sorted()
    }
}

private extension HostSettingsPane {
    var files: Set<String> {
        switch self {
        case .remoteAccess:
            [
                "RemoteAccessPane.swift", "TailnetGroup.swift", "TailscaleAccessGroup.swift",
                "HostCloudflareSectionView.swift", "CloudflareSetupSheet.swift"
            ]
        case .devices: ["DevicesPane.swift"]
        case .ask: ["AskPane.swift"]
        case .approvals: ["ApprovalsPane.swift", "RemoteUnlockSection.swift", "AgentHookSection.swift"]
        case .general: ["GeneralPane.swift", "BlackScreensSection.swift", "SessionEndSection.swift"]
        case .permissions: ["PermissionsPane.swift", "MicrophoneAccessRow.swift"]
        }
    }
}
