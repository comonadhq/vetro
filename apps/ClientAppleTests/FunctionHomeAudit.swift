import Foundation
@testable import VetroClient

struct FunctionHomeAudit {
    let sources: [String: String]

    static func load(from folder: URL) throws -> Self {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" } ?? []
        return try Self(sources: Dictionary(uniqueKeysWithValues: files.map { file in
            try (file.lastPathComponent, String(contentsOf: file, encoding: .utf8))
        }))
    }

    func adding(_ text: String, to file: String) -> Self {
        Self(sources: sources.merging([file: text]) { $0 + "\n" + $1 })
    }

    func replacing(_ text: String, with next: String, in file: String) -> Self {
        Self(sources: sources.merging([file: ""]) { source, _ in source.replacing(text, with: next) })
    }

    var functionIDs: [String: String] {
        let pairs = sources.values.flatMap { source in
            source.matches(of: /static let (\w+) = VetroFunction\(\s*(?:id: "(\w+)")?/).map { match in
                (String(match.1), match.2.map(String.init) ?? "")
            }
        }
        return Dictionary(pairs) { first, _ in first }
    }

    var problems: [String] {
        let homes = homeFiles
        let functionProblems = functionIDs.flatMap { name, id -> [String] in
            let files = (homes[name] ?? []).sorted()
            guard files.count == 1 else {
                return ["\(name) has \(files.count) homes: \(files)"]
            }
            let place = VetroFunction.all.first { $0.id == id }?.place
            return place.map { $0.files.contains(files[0]) ? [] : ["\(name) is in \(files[0]), not in \($0)"] } ?? []
        }
        let started = Set(FunctionStart.all.flatMap(\.functions))
        let startProblems = functionIDs.keys.filter { !started.contains($0) }.map { "\($0) has no start call" }
        let callProblems = FunctionStart.all.compactMap { start -> String? in
            let files = uses(of: start.call).sorted()
            return files == [start.home] ? nil : "\(start.call) starts in \(files)"
        }
        return (functionProblems + startProblems + callProblems).sorted()
    }

    private static let searchRows = "WorkspaceRootView+Commands.swift"
    private static let checkCircle = "KitCheckRow.swift"

    private var homeFiles: [String: [String]] {
        var homes: [String: [String]] = [:]
        for (file, source) in sources where file != Self.searchRows {
            for mark in source.matches(of: /(?:FunctionRow|FunctionSwitch|VetroAction|tile|\.home)\(\s*\.(\w+)/) {
                homes[String(mark.1), default: []].append(file)
            }
            for tool in source.matches(of: /case \.\w+: \.function\(\.(\w+)\)/) {
                homes[String(tool.1), default: []].append(file)
            }
        }
        for start in FunctionStart.inEachRow where uses(of: start.call).contains(start.home) {
            homes[start.functions[0], default: []].append(start.home)
        }
        return homes
    }

    private func uses(of call: String) -> [String] {
        sources.filter { file, source in
            file != Self.searchRows && !(file == Self.checkCircle && call == "Toggle(") && source.contains(call)
                && !source.contains("struct \(call.prefix { $0 != "(" }):")
        }.map(\.key)
    }
}

struct FunctionStart {
    let call: String
    let home: String
    let functions: [String]

    init(_ call: String, in home: String, of functions: [String]) {
        self.call = call
        self.home = home
        self.functions = functions
    }

    static let all = inEachRow + ofASession + inThisMac + ofOneMac + inSettings

    static let inEachRow = [
        Self(
            "store.openMac(host, at: target)",
            in: "WorkspaceLobbyView.swift",
            of: ["connect"]
        ),
        Self("store.setKept(", in: "CommandsSheetView.swift", of: ["keepAsKey"]),
        Self(
            "store.openPage = .macDetailsPage(host, .microphone)",
            in: "MicrophonePageView.swift",
            of: ["useAsMicrophone"]
        )
    ]

    private static let ofASession = [
        Self(
            "ToolFanView(",
            in: "WorkspaceRootView+Workspace.swift",
            of: ["pointer", "touch", "splitView", "keyboard", "commands"]
        ),
        Self("MacKeyboardView(", in: "WorkspaceRootView+Workspace.swift", of: ["dictation"]),
        Self("store.openShortcutEditor", in: "ShortcutBarView.swift", of: ["editShortcutBar"]),
        Self("store.swapKeyboard(", in: "WorkspaceRootView+PhoneKeyboard.swift", of: ["deviceKeyboard"]),
        Self("requestBiometricMacUnlock(", in: "WorkspaceMacUnlockBannerView.swift", of: ["unlockMac"]),
        Self("setVetroDisplay(", in: "DisplayFocusSheetView.swift", of: ["vetroDisplay"]),
        Self("chooseMacTextSize(", in: "DisplayFocusSheetView.swift", of: ["textSize"]),
        Self("setOnlyThisDisplay(", in: "DisplayFocusSheetView.swift", of: ["onlyThisDisplay"]),
        Self("setBlackScreens(", in: "DisplayFocusSheetView.swift", of: ["blackScreens"]),
        Self("selectDisplay(", in: "DisplayFocusSheetView.swift", of: ["displays"]),
        Self("store.tapWindow(", in: "WindowListSection.swift", of: ["arrangeWindows"]),
        Self("store.tapOneWindow", in: "WindowPicturesCard.swift", of: ["arrangeWindows"]),
        Self("store.tapTwoWindows", in: "WindowPicturesCard.swift", of: ["arrangeWindows"]),
        Self("followFrontWindow(", in: "DisplayFocusSheetView.swift", of: ["followWindow"])
    ]

    private static let inThisMac = [
        Self("MacChoiceList(", in: "MacPanelView.swift", of: ["switchMac"]),
        Self("store.switchMac(", in: "MacPanelView.swift", of: ["switchMac"]),
        Self(
            "store.macSwitches",
            in: "MacPanelView.swift",
            of: ["macSound", "clipboardSync", "shortcutBar"]
        ),
        Self("setAudioEnabled(", in: "VetroAction.swift", of: ["macSound"]),
        Self("setClipboardSyncEnabled(", in: "VetroAction.swift", of: ["clipboardSync"]),
        Self("toggleShortcutBar(", in: "VetroAction.swift", of: ["shortcutBar"]),
        Self("setGamepad(", in: "VetroAction.swift", of: ["gamepad"]),
        Self("setPencil(", in: "VetroAction.swift", of: ["pencil"]),
        Self("setSimulatorFingers(", in: "VetroAction.swift", of: ["simulatorFingers"]),
        Self(
            "store.macAction(of:",
            in: "MacPanelView.swift",
            of: [
                "sendClipboard", "lockMac", "sleepMac", "trackingSpeed", "gamepad", "pencil", "simulatorFingers",
                "macResources", "freeUpSpace", "removeApp", "macAppUpdate"
            ]
        ),
        Self("pushClipboardToHost(", in: "VetroAction.swift", of: ["sendClipboard"]),
        Self("showingFileImporter = true", in: "WorkspaceRootView+Workspace.swift", of: ["sendFile"]),
        Self("store.openPhotoPicker(", in: "MacPanelView.swift", of: ["sendPhotos"]),
        Self("ZoomScaleControlView(", in: "MacPanelView.swift", of: ["zoom"]),
        Self("openSpeedCard(", in: "VetroAction.swift", of: ["trackingSpeed"]),
        Self("openResourceSheet(", in: "VetroAction.swift", of: ["macResources"]),
        Self("openFreeUpSpace(", in: "VetroAction.swift", of: ["freeUpSpace"]),
        Self("openRemoveAppSheet(", in: "VetroAction.swift", of: ["removeApp"]),
        Self("openHostUpdateSheet(", in: "VetroAction.swift", of: ["macAppUpdate"]),
        Self("requestLockMac(", in: "VetroAction.swift", of: ["lockMac"]),
        Self("presentSleepConfirmation(", in: "VetroAction.swift", of: ["sleepMac"]),
        Self("store.disconnect(", in: "MacPanelView.swift", of: ["endSession"])
    ]

    private static let ofOneMac = [
        Self("onOpenPairing(nil)", in: "WorkspaceLobbyView.swift", of: ["pairing"]),
        Self("ConnectionCheckSheetView(", in: "MacDetailsSections.swift", of: ["connectionCheck"]),
        Self(".cloudflareSignIn(hostname:", in: "MacDetailsSections.swift", of: ["cloudflareSignIn"]),
        Self("wakeHost(", in: "MacDetailsSections.swift", of: ["wakeMac"]),
        Self("changeIcon(", in: "MacDetailsSections.swift", of: ["macKind"]),
        Self("MacStartSection(", in: "MacDetailsSections.swift", of: ["startOfMac"]),
        Self("assignHost(", in: "MacDetailsSections.swift", of: ["deviceGroupOfMac"]),
        Self("removeHost(", in: "MacDetailsSections.swift", of: ["removeMac"])
    ]

    private static let inSettings = [
        Self("changeRemoteAccess(", in: "TailnetPageView.swift", of: ["remoteAccess"]),
        Self("perform(.signOut)", in: "TailnetPageView.swift", of: ["tailscaleAccount"]),
        Self("renameTailnetDevice(", in: "TailnetPageView.swift", of: ["deviceName"]),
        Self("createDeviceGroup(", in: "DeviceGroupsPageView.swift", of: ["deviceGroups"]),
        Self("deleteDeviceGroup(", in: "DeviceGroupsPageView.swift", of: ["deviceGroups"]),
        Self("Picker(selection: $appearanceRawValue", in: "SettingsSheetView.swift", of: ["appearance"]),
        Self("ToolbarEditorSheetView(", in: "KeyboardTrackpadSettingsView.swift", of: ["arrangeKeys"]),
        Self("$0.open = open", in: "StartSettingsView.swift", of: ["startOpen"]),
        Self("$0.setup.finger = finger", in: "StartSettingsView.swift", of: ["startFinger"]),
        Self("$0.setup.view = view", in: "StartSettingsView.swift", of: ["startView"]),
        Self("GestureGuideSheetView", in: "KeyboardTrackpadSettingsView.swift", of: ["gestures"]),
        Self("DictationLanguagesSheetView(", in: "KeyboardTrackpadSettingsView.swift", of: ["dictationLanguages"]),
        Self("store.setAutomaticKeyboard(", in: "KeyboardTrackpadSettingsView.swift", of: ["automaticKeyboard"]),
        Self("store.setLeftHanded(", in: "KeyboardTrackpadSettingsView.swift", of: ["leftHandedControls"]),
        Self("store.setKeyFeedback(", in: "KeyboardTrackpadSettingsView.swift", of: ["keyFeedback"]),
        Self(
            "store.setPrivacy(",
            in: "PrivacySettingsView.swift",
            of: ["privacyLevel", "appLock", "confirmWindowButtons"]
        ),
        Self("setAlerts(", in: "AlertsSettingsView.swift", of: ["macAlerts"]),
        Self("ClientLegalLinks.settingsHelpLinks", in: "HelpSettingsView.swift", of: ["getHelp"]),
        Self("store.purchasePersonal(", in: "PersonalUpgradeSheetView.swift", of: ["vetroPlan"]),
        Self("store.restorePurchases(", in: "PersonalUpgradeSheetView.swift", of: ["restorePurchases"]),
        Self("ClientLegalLinks.planSettingsLinks", in: "PlanSettingsView.swift", of: ["legalTexts"]),
        Self("forwarder.counters", in: "DiagnosticsSettingsView.swift", of: ["inputCheck"]),
        Self("trace.setEnabled(", in: "DiagnosticsSettingsView.swift", of: ["recordTiming"]),
        Self("action: onOpenThirdPartyNotices", in: "AboutSettingsView.swift", of: ["licenses"]),
        Self("Toggle(", in: "FunctionRows.swift", of: [])
    ]
}

private extension FunctionPlace {
    var files: Set<String> {
        switch self {
        case .controls: ["ToolFanView.swift"]
        case .commands: ["CommandsSheetView.swift"]
        case .windows: ["DisplayFocusSheetView.swift", "MacTextSizePicker.swift"]
        case .thisMac: ["MacPanelView.swift", "VetroAction.swift"]
        case .macKeyboard: ["MacKeyboardView.swift", "WorkspaceRootView+PhoneKeyboard.swift"]
        case .shortcutBar: ["ShortcutBarView.swift"]
        case .macPicture: ["WorkspaceMacUnlockBannerView.swift"]
        case .firstScreen: ["WorkspaceLobbyView.swift", "MicrophonePageView.swift"]
        case .macDetails: ["MacDetailsSections.swift", "MacStartSection.swift"]
        case .paymentPage: ["PersonalUpgradeSheetView.swift"]
        case let .settings(page): [page.file]
        }
    }
}

private extension SettingsDestination {
    var file: String {
        switch self {
        case .tailscale: "TailnetPageView.swift"
        case .deviceGroups: "DeviceGroupsPageView.swift"
        case .alerts: "AlertsSettingsView.swift"
        case .appearance: "SettingsSheetView.swift"
        case .help: "HelpSettingsView.swift"
        case .start, .startScreen: "StartSettingsView.swift"
        case .keyboardTrackpad: "KeyboardTrackpadSettingsView.swift"
        case .privacy: "PrivacySettingsView.swift"
        case .plan: "PlanSettingsView.swift"
        case .diagnostics: "DiagnosticsSettingsView.swift"
        case .about: "AboutSettingsView.swift"
        }
    }
}
