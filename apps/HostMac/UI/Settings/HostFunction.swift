import SwiftUI

struct HostFunction: Identifiable, Sendable {
    let id: String
    let pane: HostSettingsPane
    let title: String
    let sentence: String
    var words: [String] = []
}

extension HostFunction: Equatable {
    static func == (first: Self, second: Self) -> Bool {
        first.id == second.id
    }
}

extension HostFunction {
    static let all = remoteAccess + devices + ask + approvals + general + permissions

    private static let remoteAccess = [
        sharing, viewOnly, stayAwake, copyAddress, tailscaleAccount, macName, allowOthers, cloudflareTunnel, quickTunnel
    ]
    private static let devices = [pairDevice, revokeDevice]
    private static let ask = [
        screenSteps, askApproval, askMicrophone, askShortcut, askSkippedApps, askAssistants, askAdvanced
    ]
    private static let approvals = [phoneApproval, phoneAlerts, unlockWithIPhone, agentCommands]
    private static let general = [macAppUpdate, updateChannel, startWithMac, blackScreens, sessionEnd, licenses]
    private static let permissions = [
        screenRecording, accessibility, localNetwork, microphone, appManagement, fullDiskAccess, gestureShortcuts
    ]

    static let sharing = HostFunction(
        id: "sharing",
        pane: .remoteAccess,
        title: "Sharing",
        sentence: "Lets your paired phones connect to this Mac.",
        words: ["Start Sharing", "Stop Sharing", "Hosting"]
    )
    static let viewOnly = HostFunction(
        id: "viewOnly",
        pane: .remoteAccess,
        title: "View-Only",
        sentence: "Phones can watch this Mac but can’t control it.",
        words: ["Control", "Input"]
    )
    static let stayAwake = HostFunction(
        id: "stayAwake",
        pane: .remoteAccess,
        title: "Stay Awake for Your Phone",
        sentence: "While this Mac has power, it doesn’t fall asleep by itself, so your phone can reach it. The screen "
            + "still turns off, and the lock still works. On a MacBook, leave the lid open.",
        words: ["Sleep", "Awake", "Power", "Energy"]
    )
    static let copyAddress = HostFunction(
        id: "copyAddress",
        pane: .remoteAccess,
        title: "Remote Address",
        sentence: "The address of this Mac in Tailscale.",
        words: ["Copy"]
    )
    static let tailscaleAccount = HostFunction(
        id: "tailscaleAccount",
        pane: .remoteAccess,
        title: "Tailscale Account",
        sentence: "Signs this Mac in or out.",
        words: ["Sign In", "Sign Out", "VPN", "Tailnet"]
    )
    static let macName = HostFunction(
        id: "macName",
        pane: .remoteAccess,
        title: "Mac Name",
        sentence: "Sets the name that Tailscale shows for this Mac.",
        words: ["Rename"]
    )
    static let allowOthers = HostFunction(
        id: "allowOthers",
        pane: .remoteAccess,
        title: "Allow Other People",
        sentence: "People and tagged devices that you name can also connect through Tailscale.",
        words: ["Access", "Tags"]
    )
    static let cloudflareTunnel = HostFunction(
        id: "cloudflareTunnel",
        pane: .remoteAccess,
        title: "Cloudflare Tunnel",
        sentence: "Gives this Mac an address on your own domain.",
        words: ["Domain", "Sign In", "Cloudflare Access"]
    )
    static let quickTunnel = HostFunction(
        id: "quickTunnel",
        pane: .remoteAccess,
        title: "Quick Tunnel",
        sentence: "Gives this Mac a web address for now, and you approve each new device.",
        words: ["Cloudflare", "Temporary Address"]
    )
    static let pairDevice = HostFunction(
        id: "pairDevice",
        pane: .devices,
        title: "Pair Device",
        sentence: "Adds an iPhone or iPad with one code.",
        words: ["QR Code", "Pairing", "Add"]
    )
    static let revokeDevice = HostFunction(
        id: "revokeDevice",
        pane: .devices,
        title: "Paired Devices",
        sentence: "Lists each paired device. A removed device must pair again.",
        words: ["Revoke", "Remove", "iPhone", "iPad"]
    )
    static let phoneApproval = HostFunction(
        id: "phoneApproval",
        pane: .approvals,
        title: "Ask on Your Phone",
        sentence: "This Mac asks for one exact thing, and only your answer on the phone lets it happen.",
        words: ["Approve", "Face ID", "Touch ID", "Test Request"]
    )
    static let phoneAlerts = HostFunction(
        id: "phoneAlerts",
        pane: .approvals,
        title: "Alert My Phone",
        sentence: "Your phone tells you that this Mac needs an answer, also when Vetro is closed there.",
        words: ["Notifications", "iCloud"]
    )
    static let unlockWithIPhone = HostFunction(
        id: "unlockWithIPhone",
        pane: .approvals,
        title: "Unlock With iPhone",
        sentence: "Unlocks this Mac after Face ID or Touch ID on your iPhone.",
        words: [
            "Lock Screen", "Password", "Biometrics", "Face ID", "Touch ID", "Lock Screen and Passwords",
            "Fill Mac Password Prompts"
        ]
    )
    static let agentCommands = HostFunction(
        id: "agentCommands",
        pane: .approvals,
        title: "Commands of Claude Code",
        sentence: "Your phone shows each command that Claude Code asks for, and only your answer lets it run.",
        words: ["Coding Agent", "Terminal", "Hook"]
    )
    static let macAppUpdate = HostFunction(
        id: "macAppUpdate",
        pane: .general,
        title: "Updates",
        sentence: "Looks for a new version of Vetro for Mac.",
        words: ["Check Now", "Version", "Sparkle"]
    )
    static let updateChannel = HostFunction(
        id: "updateChannel",
        pane: .general,
        title: "Update Channel",
        sentence: "Chooses early or finished versions of Vetro for Mac.",
        words: ["Beta", "Stable"]
    )
    static let startWithMac = HostFunction(
        id: "startWithMac",
        pane: .general,
        title: "Start With the Mac",
        sentence: "Opens Vetro after you sign in.",
        words: ["Login Items", "Launch"]
    )
    static let blackScreens = HostFunction(
        id: "blackScreens",
        pane: .general,
        title: "Black Screens in a Session",
        sentence: "During a Session, the screens of this Mac show black, so nobody near it can read them. "
            + "Their light stays on. "
            + "A key, a click or a move of the pointer on this Mac brings the picture back.",
        words: ["Privacy", "Dark Screen", "Hide"]
    )
    static let sessionEnd = HostFunction(
        id: "sessionEnd",
        pane: .general,
        title: "When a Session Ends",
        sentence: "Locks the Mac, or locks it and puts it to sleep, after the last phone leaves.",
        words: ["Lock the Mac", "Sleep the Mac"]
    )
    static let licenses = HostFunction(
        id: "licenses",
        pane: .general,
        title: "Open-Source Licenses",
        sentence: "Lists the code that Vetro uses.",
        words: ["Licences", "Third-Party", "Notices", "Privacy Policy", "Terms of Use"]
    )
    static let screenRecording = HostFunction(
        id: "screenRecording",
        pane: .permissions,
        title: "Screen & System Audio Recording",
        sentence: "Shows this Mac on your iPhone or iPad. macOS can ask about it again from time to time.",
        words: ["Privacy", "Screen Recording"]
    )
    static let accessibility = HostFunction(
        id: "accessibility",
        pane: .permissions,
        title: "Accessibility",
        sentence: "Sends your taps and keys to this Mac, and finds the menu commands that you search.",
        words: ["Privacy", "Control"]
    )
    static let localNetwork = HostFunction(
        id: "localNetwork",
        pane: .permissions,
        title: "Local Network",
        sentence: "Lets your phone find this Mac on your Wi-Fi.",
        words: ["Privacy", "Wi-Fi", "Bonjour"]
    )
    static let microphone = HostFunction(
        id: "microphone",
        pane: .permissions,
        title: "Microphone",
        sentence: "Lets you talk to Ask on this Mac. It is on only after your click, and your speech stays here.",
        words: ["Privacy", "Voice", "Talk", "Dictation"]
    )
    static let appManagement = HostFunction(
        id: "appManagement",
        pane: .permissions,
        title: "App Management",
        sentence: "Lets your phone move a Mac app to the Trash.",
        words: ["Privacy", "Remove App"]
    )
    static let fullDiskAccess = HostFunction(
        id: "fullDiskAccess",
        pane: .permissions,
        title: "Full Disk Access",
        sentence: "Free Up Space then also finds the Trash, old installers and large files.",
        words: ["Privacy", "Free Up Space", "Trash"]
    )
    static let gestureShortcuts = HostFunction(
        id: "gestureShortcuts",
        pane: .permissions,
        title: "Gesture Shortcuts",
        sentence: "Checks that the Mac shortcuts match your finger swipes.",
        words: ["Gestures", "Swipes", "Mission Control", "Spaces", "App Exposé", "Show Desktop"]
    )
}

extension HostFunction {
    static let screenSteps = HostFunction(
        id: "screenSteps",
        pane: .ask,
        title: "Ask Vetro",
        sentence: "You say or type what you want, and this Mac finds the step.",
        words: ["Find a Step on the Screen", "Set Up Ask on This Mac", "Button", "Assistant", "Request", "Beta"]
    )
    static let askApproval = HostFunction(
        id: "askApproval",
        pane: .ask,
        title: "Ask for Approval",
        sentence: "Says when Vetro asks before a step.",
        words: ["Every Step", "Destructive Steps Only"]
    )
    static let askMicrophone = HostFunction(
        id: "askMicrophone",
        pane: .ask,
        title: "Microphone and Language",
        sentence: "Chooses what Vetro hears you with, and the language that you speak.",
        words: ["Voice, Pointer & Privacy", "Customize", "Dictation Language", "iPhone as the Microphone"]
    )
    static let askShortcut = HostFunction(
        id: "askShortcut",
        pane: .ask,
        title: "Shortcut",
        sentence: "Opens Ask from any app with one key.",
        words: ["Ask Vetro Shortcut", "Key", "Pause and Type"]
    )
    static let askSkippedApps = HostFunction(
        id: "askSkippedApps",
        pane: .ask,
        title: "Apps That Ask Skips",
        sentence: "Lists the apps where Ask reads nothing, and the apps where it only points.",
        words: [
            "Excluded Apps", "Exclude an App", "App Access", "Show Me Only", "Use Show Me in an App",
            "Skip These Apps", "Only Point in These Apps"
        ]
    )
    static let askAssistants = HostFunction(
        id: "askAssistants",
        pane: .ask,
        title: "Connect an Assistant",
        sentence: "Lets Codex, OpenCode or another assistant on this Mac look at one app and propose steps.",
        words: [
            "Codex", "OpenCode", "Claude Code", "Cursor", "Visual Studio Code", "Manage MCP Apps", "Local MCP Apps",
            "Local Tools", "Connect Local Tool"
        ]
    )
    static let askAdvanced = HostFunction(
        id: "askAdvanced",
        pane: .ask,
        title: "Advanced",
        sentence: "Holds the models, the voice, the highlight, skills and history of Ask.",
        words: [
            "Understanding", "Look for the Next Step", "After 30 Quiet Seconds", "Setup Guide", "Style",
            "Offer a Review for More Buttons", "Use the Pointer With the Shortcut", "Your Corrections",
            "Find Corrections With 3 Phrases", "Words That Vetro Hears Wrong", "Your Voice",
            "Command Model", "Exact Names Only", "Apple Intelligence", "Qwen 3", "Qwen Vision", "Download",
            "Check for Model Updates Daily", "Read Button Labels in the Picture", "Show Only",
            "Only Point, Never Press",
            "Suggestion Threshold", "Prepare the Model at Startup", "Test on This Mac", "Measure Response Time",
            "Offer a Review for More Native Buttons", "Action Review", "Preview the Next Step Automatically",
            "After 30 Seconds of Inactivity", "Speech Engine", "Dictate With", "Whisper Base", "Listen",
            "Have a Conversation", "Hold to Talk", "Hey Vetro", "Preview Requests After Dictation",
            "Use Names in the Front Window", "Reduce Echo With Voice Processing", "Speak Answers", "Spoken Replies",
            "Voice of the Answers", "Speed", "Speech Corrections", "Phrase Calibration", "Speaker Verification",
            "Voiceprint", "Highlight", "Color", "Line Width", "Glide Between Controls",
            "Use Pointer Position With the Ask Shortcut", "Skills",
            "Record a Skill", "Built In", "Added by You", "Add Skill", "History", "Keep Local Activity"
        ]
    )
}

extension HostFunction {
    static func matching(_ query: String, leavingOut missing: [Self] = []) -> [Self] {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else {
            return []
        }
        let phrase = words.joined(separator: " ")
        let found = all.filter { function in
            guard !missing.contains(function) else {
                return false
            }
            let names = [function.title] + function.words
            return words.allSatisfy { word in names.contains { $0.localizedStandardContains(word) } }
        }
        let rank = { (function: Self) in
            if function.title.localizedCaseInsensitiveCompare(phrase) == .orderedSame { return 0 }
            if function.title.localizedStandardContains(phrase) { return 1 }
            return function.words.contains { $0.localizedStandardContains(phrase) } ? 2 : 3
        }
        return (0 ... 3).flatMap { place in found.filter { rank($0) == place } }
    }
}

extension EnvironmentValues {
    @Entry var shownHostFunction = Binding<HostFunction?>.constant(nil)
}

extension View {
    func home(_ function: HostFunction) -> some View {
        modifier(HostFunctionHome(function: function))
    }
}

private struct HostFunctionHome: ViewModifier {
    let function: HostFunction

    @Environment(\.shownHostFunction) private var shown
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var hasVoiceOver: Bool
    @State private var isMarked = false

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: KitRadius.outer)
                    .fill(KitTint.blue.color.opacity(isMarked ? 0.18 : 0))
                    .allowsHitTesting(false)
            }
            .accessibilityFocused($hasVoiceOver)
            .id(function.id)
            .task(id: shown.wrappedValue) {
                guard shown.wrappedValue == function else {
                    return
                }
                mark(true)
                try? await Task.sleep(for: .milliseconds(500))
                hasVoiceOver = !Task.isCancelled
                try? await Task.sleep(for: .seconds(1))
                mark(false)
                if shown.wrappedValue == function {
                    shown.wrappedValue = nil
                }
            }
    }

    private func mark(_ isOn: Bool) {
        withAnimation(KitMotion.quick.animation(reduceMotion: reduceMotion)) {
            isMarked = isOn
        }
    }
}
