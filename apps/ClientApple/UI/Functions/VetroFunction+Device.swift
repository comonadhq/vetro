import Foundation

extension VetroFunction {
    static let ofOneMac = [
        connect, pairing, connectionCheck, cloudflareSignIn, wakeMac, macKind, startOfMac, deviceGroupOfMac, removeMac
    ] + microphoneOfMac

    #if VETRO_WORD_LINE
        static let microphoneOfMac = [useAsMicrophone]
    #else
        static let microphoneOfMac: [VetroFunction] = []
    #endif

    static let settings = [
        remoteAccess, tailscaleAccount, deviceName, deviceGroups, appearance, startOpen, startFinger, startView,
        arrangeKeys, gestures, dictationLanguages, automaticKeyboard, leftHandedControls, keyFeedback,
        privacyLevel, appLock, confirmWindowButtons, macAlerts, vetroPlan, restorePurchases, legalTexts,
        getHelp, inputCheck, recordTiming, licenses
    ]

    static let connect = VetroFunction(
        id: "connect",
        place: .firstScreen,
        title: "Connect",
        sentence: "Opens the screen of this Mac.",
        glyph: KitRowGlyph(systemImage: "desktopcomputer", tint: .blue)
    )
    static let pairing = VetroFunction(
        id: "pairing",
        place: .firstScreen,
        title: "Add Mac",
        sentence: "Adds a Mac to this device with one code.",
        glyph: KitRowGlyph(systemImage: "qrcode.viewfinder", tint: .blue),
        words: ["Pair", "Scan the Code"]
    )
    static let connectionCheck = VetroFunction(
        id: "connectionCheck",
        place: .macDetails,
        title: "Connection Check",
        sentence: "Tests each way to this Mac and connects with one.",
        glyph: KitRowGlyph(systemImage: "waveform.path.ecg", tint: .green),
        words: ["Routes", "Network"]
    )
    static let cloudflareSignIn = VetroFunction(
        id: "cloudflareSignIn",
        place: .macDetails,
        title: "Cloudflare Sign-In",
        sentence: "Signs this device in to the address of this Mac.",
        glyph: KitRowGlyph(systemImage: "person.badge.key.fill", tint: .blue),
        words: ["Service Token"]
    )
    static let wakeMac = VetroFunction(
        id: "wakeMac",
        place: .macDetails,
        title: "Wake Mac",
        sentence: "Wakes this Mac on the same network.",
        glyph: KitRowGlyph(systemImage: "sun.max.fill", tint: .blue),
        need: .wake
    )
    static let macKind = VetroFunction(
        id: "macKind",
        place: .macDetails,
        title: "Mac Icon",
        sentence: "Changes the symbol of this Mac.",
        glyph: KitRowGlyph(systemImage: "desktopcomputer", tint: .blue)
    )
    static let startOfMac = VetroFunction(
        id: "startOfMac",
        place: .macDetails,
        title: "When This Mac Opens",
        sentence: "Sets the view and the control for this Mac.",
        glyph: KitRowGlyph(systemImage: "play.fill", tint: .green),
        words: ["Start", "Pointer", "Touch", "Split View"]
    )
    static let deviceGroupOfMac = VetroFunction(
        id: "deviceGroupOfMac",
        place: .macDetails,
        title: "Group of This Mac",
        sentence: "Puts this Mac in a group.",
        glyph: KitRowGlyph(systemImage: "square.stack.3d.up.fill", tint: .indigo),
        words: ["Device Group"],
        need: .group
    )
    static let removeMac = VetroFunction(
        id: "removeMac",
        place: .macDetails,
        title: "Remove Mac",
        sentence: "Ends the pairing of this Mac and this device.",
        glyph: KitRowGlyph(systemImage: "minus.circle.fill", tint: .red),
        words: ["Pair"]
    )
}

extension VetroFunction {
    static let remoteAccess = VetroFunction(
        id: "remoteAccess",
        place: .settings(.tailscale),
        title: "Use Tailscale",
        sentence: "Connects to your Macs from anywhere through Tailscale.",
        glyph: KitRowGlyph(systemImage: "antenna.radiowaves.left.and.right", tint: .blue),
        words: ["Remote Access"]
    )
    static let tailscaleAccount = VetroFunction(
        id: "tailscaleAccount",
        place: .settings(.tailscale),
        title: "Tailscale Account",
        sentence: "Signs this device in or out.",
        glyph: KitRowGlyph(systemImage: "person.crop.circle.fill", tint: .teal),
        words: ["Sign In", "Sign Out"]
    )
    static let deviceName = VetroFunction(
        id: "deviceName",
        place: .settings(.tailscale),
        title: "Device Name",
        sentence: "Sets the name that Tailscale shows for this device.",
        glyph: KitRowGlyph(systemImage: "character.cursor.ibeam", tint: .teal)
    )
    static let deviceGroups = VetroFunction(
        id: "deviceGroups",
        place: .settings(.deviceGroups),
        title: "Device Groups",
        sentence: "Sorts your Macs, such as Home and Work.",
        glyph: KitRowGlyph(systemImage: "square.stack.3d.up.fill", tint: .indigo)
    )
    static let appearance = VetroFunction(
        id: "appearance",
        place: .settings(.appearance),
        title: "Appearance",
        sentence: "Makes Vetro light or dark.",
        glyph: KitRowGlyph(systemImage: "circle.lefthalf.filled", tint: .gray),
        words: ["Theme", "Light", "Dark"]
    )
    static let startOpen = VetroFunction(
        id: "startOpen",
        place: .settings(.start),
        title: "What Opens First",
        sentence: "Chooses the Mac or the list that Vetro opens.",
        glyph: KitRowGlyph(systemImage: "play.fill", tint: .green),
        words: ["Start"]
    )
    static let startFinger = VetroFunction(
        id: "startFinger",
        place: .settings(.startScreen),
        title: "Pointer or Touch",
        sentence: "Chooses how your finger works when a Mac opens.",
        glyph: KitRowGlyph(systemImage: "hand.point.up.left.fill", tint: .blue),
        words: ["Start"]
    )
    static let startView = VetroFunction(
        id: "startView",
        place: .settings(.startScreen),
        title: "View",
        sentence: "Chooses Split View or the full picture when a Mac opens.",
        glyph: KitRowGlyph(systemImage: "rectangle.split.1x2.fill", tint: .blue),
        words: ["Start", "Split View", "Full Picture"]
    )
    static let arrangeKeys = VetroFunction(
        id: "arrangeKeys",
        place: .settings(.keyboardTrackpad),
        title: "Arrange Keys",
        sentence: "Changes the order of the special keys and what a hold does.",
        glyph: KitRowGlyph(systemImage: "slider.horizontal.3", tint: .indigo),
        words: ["Keyboard", "Shortcuts"]
    )
    static let gestures = VetroFunction(
        id: "gestures",
        place: .settings(.keyboardTrackpad),
        title: "Gestures",
        sentence: "Lists what each finger gesture does.",
        glyph: KitRowGlyph(systemImage: "hand.draw", tint: .blue),
        words: ["Trackpad", "Scroll", "Practice"]
    )
    static let dictationLanguages = VetroFunction(
        id: "dictationLanguages",
        place: .settings(.keyboardTrackpad),
        title: "Dictation Languages",
        sentence: "Choose one or two languages for the microphone key.",
        glyph: KitRowGlyph(systemImage: "mic", tint: .blue),
        words: ["Microphone"]
    )
    static let automaticKeyboard = VetroFunction(
        id: "automaticKeyboard",
        place: .settings(.keyboardTrackpad),
        title: "Automatic Keyboard",
        sentence: "Opens your last keyboard when you select a text field on the Mac.",
        glyph: KitRowGlyph(systemImage: "keyboard.badge.eye", tint: .teal),
        words: ["Typing"]
    )
    static let leftHandedControls = VetroFunction(
        id: "leftHandedControls",
        place: .settings(.keyboardTrackpad),
        title: "Left-Handed Controls",
        sentence: "The V button and the microphone change sides.",
        glyph: KitRowGlyph(systemImage: "hand.raised", tint: .blue)
    )
    static let keyFeedback = VetroFunction(
        id: "keyFeedback",
        place: .settings(.keyboardTrackpad),
        title: "Key Feedback",
        sentence: "Gives a sound and a light tap for each Mac key.",
        glyph: KitRowGlyph(systemImage: "speaker.wave.2.fill", tint: .indigo),
        words: ["Sound", "Haptics"]
    )
    static let privacyLevel = VetroFunction(
        id: "privacyLevel",
        place: .settings(.privacy),
        title: "Privacy",
        sentence: "Sets how much Vetro hides and how often it asks for Face ID or Touch ID.",
        glyph: KitRowGlyph(systemImage: "hand.raised.fill", tint: .green),
        words: ["Face ID", "Touch ID", "Optic ID", "Security", "Blur"]
    )
    static let appLock = VetroFunction(
        id: "appLock",
        place: .settings(.privacy),
        title: "App Lock",
        sentence: "Asks for Face ID or Touch ID when you open Vetro.",
        glyph: KitRowGlyph(systemImage: "lock.fill", tint: .green),
        words: ["Face ID", "Touch ID", "Optic ID"],
        need: .biometry
    )
    static let confirmWindowButtons = VetroFunction(
        id: "confirmWindowButtons",
        place: .settings(.privacy),
        title: "Confirm Window Buttons",
        sentence: "Includes the buttons of a window you follow.",
        glyph: KitRowGlyph(systemImage: "checkmark.shield", tint: .green),
        words: ["Follow"],
        need: .biometry
    )
    static let macAlerts = VetroFunction(
        id: "macAlerts",
        place: .settings(.alerts),
        title: "Alerts From Your Macs",
        sentence: "Tells you when a Mac needs an answer and Vetro is closed.",
        glyph: KitRowGlyph(systemImage: "bell.badge.fill", tint: .blue),
        words: ["Notifications"],
        need: .alerts
    )
    static let vetroPlan = VetroFunction(
        id: "vetroPlan",
        place: .settings(.plan),
        title: "Vetro Plan",
        sentence: "Shows the plan and buys it.",
        glyph: KitRowGlyph(systemImage: "sparkles", tint: .purple),
        words: ["Subscription", "Cancel"]
    )
    static let restorePurchases = VetroFunction(
        id: "restorePurchases",
        place: .paymentPage,
        title: "Restore Purchases",
        sentence: "Brings back a plan that you bought.",
        glyph: KitRowGlyph(systemImage: "arrow.clockwise", tint: .purple),
        words: ["Subscription"],
        need: .purchase
    )
    static let legalTexts = VetroFunction(
        id: "legalTexts",
        place: .settings(.plan),
        title: "Legal",
        sentence: "Opens the Terms of Use and the Privacy Policy.",
        glyph: KitRowGlyph(systemImage: "doc.text.fill", tint: .gray),
        words: ["Terms of Use", "Privacy Policy"]
    )
    static let getHelp = VetroFunction(
        id: "getHelp",
        place: .settings(.help),
        title: "Get Help",
        sentence: "Opens the help page of Vetro and says how to write to us.",
        glyph: KitRowGlyph(systemImage: "questionmark", tint: .blue),
        words: ["Support", "Contact"]
    )
    static let inputCheck = VetroFunction(
        id: "inputCheck",
        place: .settings(.diagnostics),
        title: "Input Check",
        sentence: "Shows if keys, fingers and pictures arrive.",
        glyph: KitRowGlyph(systemImage: "checkmark.shield.fill", tint: .blue),
        words: ["Diagnostics"]
    )
    static let recordTiming = VetroFunction(
        id: "recordTiming",
        place: .settings(.diagnostics),
        title: "Record Timing",
        sentence: "Saves how fast the picture follows your taps, only on this device.",
        glyph: KitRowGlyph(systemImage: "stopwatch.fill", tint: .blue),
        words: ["Diagnostics"]
    )
    static let licenses = VetroFunction(
        id: "licenses",
        place: .settings(.about),
        title: "Licenses",
        sentence: "Lists the code that Vetro uses.",
        glyph: KitRowGlyph(systemImage: "info.circle.fill", tint: .gray),
        words: ["Version", "About", "Open Source"]
    )
}
