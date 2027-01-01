import Foundation

extension VetroFunction {
    static let controls = [
        pointer, touch, splitView, keyboard, deviceKeyboard, commands, keepAsKey, editShortcutBar, dictation,
        unlockMac, zoom, endSession
    ]
    static let windows = [
        vetroDisplay, textSize, onlyThisDisplay, blackScreens, displays, arrangeWindows, followWindow
    ]
    static let thisMac = [
        switchMac, macSound, clipboardSync, shortcutBar, gamepad, pencil, simulatorFingers, sendClipboard, sendFile,
        sendPhotos, trackingSpeed, macResources, freeUpSpace, removeApp, macAppUpdate, lockMac, sleepMac
    ]
    static let care = [macResources, freeUpSpace, removeApp, macAppUpdate]

    static let pointer = VetroFunction(
        id: "pointer",
        place: .controls,
        title: "Pointer",
        sentence: "Your finger moves the Mac pointer.",
        glyph: KitRowGlyph(systemImage: "cursorarrow", tint: .gray),
        words: ["Trackpad"]
    )
    static let touch = VetroFunction(
        id: "touch",
        place: .controls,
        title: "Touch",
        sentence: "Your finger touches the Mac screen.",
        glyph: KitRowGlyph(systemImage: "hand.point.up.left.fill", tint: .blue)
    )
    static let splitView = VetroFunction(
        id: "splitView",
        place: .controls,
        title: "Split View",
        sentence: "Shows the Mac above and the controls below.",
        glyph: KitRowGlyph(systemImage: "rectangle.split.1x2.fill", tint: .blue),
        need: .roomToSplit
    )
    static let keyboard = VetroFunction(
        id: "keyboard",
        place: .controls,
        title: "Keyboard",
        sentence: "Shows or hides your keyboard.",
        glyph: KitRowGlyph(systemImage: "keyboard.fill", tint: .indigo)
    )
    static let deviceKeyboard = VetroFunction(
        id: "deviceKeyboard",
        place: .macKeyboard,
        title: "Device Keyboard",
        sentence: "Types with the keyboard of this device, with emoji and your languages.",
        glyph: KitRowGlyph(systemImage: "globe", tint: .indigo),
        words: ["Emoji", "Mac Keyboard", "iPhone Keyboard", "iPad Keyboard"],
        need: .deviceKeyboard
    )
    static let commands = VetroFunction(
        id: "commands",
        place: .controls,
        title: "Commands",
        sentence: "Finds and runs a menu command of the Mac app.",
        glyph: KitRowGlyph(systemImage: "command", tint: .purple),
        words: ["Search Commands"]
    )
    static let keepAsKey = VetroFunction(
        id: "keepAsKey",
        place: .commands,
        title: "Keep as Key",
        sentence: "Puts this command in the Shortcut Bar.",
        glyph: KitRowGlyph(systemImage: "pin.fill", tint: .blue)
    )
    static let editShortcutBar = VetroFunction(
        id: "editShortcutBar",
        place: .shortcutBar,
        title: "Edit Shortcut Bar",
        sentence: "Adds, moves and removes the keys of each Mac app.",
        glyph: KitRowGlyph(systemImage: "pencil", tint: .blue),
        words: ["New Shortcut", "Shortcuts"]
    )
    static let dictation = VetroFunction(
        id: "dictation",
        place: .macKeyboard,
        title: "Dictation",
        sentence: "Types what you say on the Mac.",
        glyph: KitRowGlyph(systemImage: "mic.fill", tint: .blue),
        words: ["Microphone"],
        need: .typing
    )
    static let unlockMac = VetroFunction(
        id: "unlockMac",
        place: .macPicture,
        title: "Unlock Mac",
        sentence: "Unlocks the Mac after Face ID or Touch ID on your iPhone.",
        glyph: KitRowGlyph(systemImage: "lock.open.fill", tint: .green),
        need: .lockedMac
    )
    static let vetroDisplay = VetroFunction(
        id: "vetroDisplay",
        place: .windows,
        title: "Fit to \(ThisDevice.name)",
        sentence: "Gives the Mac a screen in the shape of this \(ThisDevice.name), with text you can read.",
        glyph: KitRowGlyph(systemImage: "rectangle.portrait.arrowtriangle.2.outward", tint: .teal),
        words: ["Vetro Display"],
        need: .fittedWindow
    )
    static let textSize = VetroFunction(
        id: "textSize",
        place: .windows,
        title: "Text Size",
        sentence: "Large shows bigger Mac text, and More Space shows more.",
        glyph: KitRowGlyph(systemImage: "textformat.size", tint: .teal),
        need: .textSizes
    )
    static let onlyThisDisplay = VetroFunction(
        id: "onlyThisDisplay",
        place: .windows,
        title: "Only This Display",
        sentence: "Moves all Mac windows to this device. The Mac screens show the same picture.",
        glyph: KitRowGlyph(systemImage: "macbook.and.iphone", tint: .indigo),
        need: .shownVetroDisplay
    )
    static let blackScreens = VetroFunction(
        id: "blackScreens",
        place: .windows,
        title: "Black Screens",
        sentence: "People near the Mac see black. The screens stay lit.",
        glyph: KitRowGlyph(systemImage: "eye.slash.fill", tint: .indigo),
        words: ["Privacy"],
        need: .blackScreens
    )
    static let displays = VetroFunction(
        id: "displays",
        place: .windows,
        title: "Displays",
        sentence: "Shows one display of the Mac.",
        glyph: KitRowGlyph(systemImage: "display", tint: .blue)
    )
    static let arrangeWindows = VetroFunction(
        id: "arrangeWindows",
        place: .windows,
        title: "Arrange Windows",
        sentence: "Shows one Mac window large, or two together.",
        glyph: KitRowGlyph(systemImage: "macwindow", tint: .indigo),
        words: ["Focus Window"],
        need: .windowNames
    )
    static let followWindow = VetroFunction(
        id: "followWindow",
        place: .windows,
        title: "Tell Me When It Is Done",
        sentence: "Watches the window in front and tells you when it ends or asks. Keep Vetro open.",
        glyph: KitRowGlyph(systemImage: "eye.fill", tint: .blue),
        words: ["Follow the Front Window", "Progress", "Export"],
        need: .following
    )
}

extension VetroFunction {
    static let switchMac = VetroFunction(
        id: "switchMac",
        place: .thisMac,
        title: "Switch Mac",
        sentence: "Ends this Session and opens another Mac.",
        glyph: KitRowGlyph(systemImage: "arrow.left.arrow.right", tint: .blue),
        need: .answer
    )
    static let macSound = VetroFunction(
        id: "macAudio",
        place: .thisMac,
        title: "Mac Sound",
        sentence: "Plays the sound of the Mac on this device.",
        glyph: KitRowGlyph(systemImage: "speaker.wave.2.fill", tint: .blue),
        words: ["Audio"]
    )
    static let clipboardSync = VetroFunction(
        id: "clipboardSync",
        place: .thisMac,
        title: "Copy From Mac",
        sentence: "What you copy on the Mac is ready to paste here.",
        glyph: KitRowGlyph(systemImage: "arrow.triangle.2.circlepath", tint: .blue),
        words: ["Clipboard Sync", "Copy", "Paste"]
    )
    static let shortcutBar = VetroFunction(
        id: "shortcutBar",
        place: .thisMac,
        title: "Shortcut Bar",
        sentence: "Shows keys for the Mac app in front.",
        glyph: KitRowGlyph(systemImage: "command", tint: .blue)
    )
    static let gamepad = VetroFunction(
        id: "gamepad",
        place: .thisMac,
        title: "Gamepad",
        sentence: "Sticks and buttons play a Mac game. A paired controller works too.",
        glyph: KitRowGlyph(systemImage: "gamecontroller.fill", tint: .green),
        words: ["Game", "Controller", "Joystick"],
        need: .gamepad
    )
    static let pencil = VetroFunction(
        id: "pencil",
        place: .thisMac,
        title: "Draw With Pencil",
        sentence: "The Pencil draws with pressure and tilt. Fingers do nothing on the picture and the trackpad.",
        glyph: KitRowGlyph(systemImage: "applepencil.tip", tint: .blue),
        words: ["Apple Pencil", "Sign"],
        need: .pencil
    )
    static let simulatorFingers = VetroFunction(
        id: "simulatorFingers",
        place: .thisMac,
        title: "Simulator Fingers",
        sentence: "Two fingers on the picture are two fingers in the iPhone Simulator.",
        glyph: KitRowGlyph(systemImage: "hand.pinch.fill", tint: .blue),
        words: ["Pinch", "Xcode"],
        need: .simulator
    )
    static let sendClipboard = VetroFunction(
        id: "sendClipboard",
        place: .thisMac,
        title: "Paste to Mac",
        sentence: "Puts what you copied here on the Mac.",
        glyph: KitRowGlyph(systemImage: "doc.on.clipboard", tint: .blue),
        words: ["Send Clipboard", "Clipboard", "Copy", "Paste"],
        need: .openMac
    )
    static let sendFile = VetroFunction(
        id: "sendFile",
        place: .thisMac,
        title: "Send File",
        sentence: "Saves a file in Downloads on the Mac.",
        glyph: KitRowGlyph(systemImage: "arrow.up.doc", tint: .blue),
        need: .noOtherFile
    )
    static let sendPhotos = VetroFunction(
        id: "sendPhotos",
        place: .thisMac,
        title: "Send Photos",
        sentence: "Saves photos and videos in Downloads on the Mac.",
        glyph: KitRowGlyph(systemImage: "photo.on.rectangle", tint: .blue),
        need: .noOtherFile
    )
    static let zoom = VetroFunction(
        id: "zoom",
        place: .zoomPill,
        title: "Zoom",
        sentence: "Makes the Mac picture bigger on this device.",
        glyph: KitRowGlyph(systemImage: "plus.magnifyingglass", tint: .blue)
    )
    static let trackingSpeed = VetroFunction(
        id: "trackingSpeed",
        place: .thisMac,
        title: "Tracking Speed",
        sentence: "Changes how fast the pointer follows your finger.",
        glyph: KitRowGlyph(systemImage: "cursorarrow.motionlines", tint: .blue),
        words: ["Pointer", "Trackpad"]
    )
    static let macResources = VetroFunction(
        id: "resources",
        place: .thisMac,
        title: "Mac Resources",
        sentence: "Shows how busy the Mac is and its free space.",
        glyph: KitRowGlyph(systemImage: "gauge.with.dots.needle.33percent", tint: .blue),
        words: ["Battery", "Memory", "Storage", "Open Apps", "Quit App"]
    )
    static let freeUpSpace = VetroFunction(
        id: "freeSpace",
        place: .thisMac,
        title: "Free Up Space",
        sentence: "Finds files that the Mac does not need and asks before it removes them.",
        glyph: KitRowGlyph(systemImage: "internaldrive", tint: .blue),
        words: ["Clear Caches", "Storage"],
        need: .openMac
    )
    static let removeApp = VetroFunction(
        id: "removeApp",
        place: .thisMac,
        title: "Remove App",
        sentence: "Moves a Mac app to the Trash.",
        glyph: KitRowGlyph(systemImage: "xmark.app", tint: .blue),
        need: .openMac
    )
    static let macAppUpdate = VetroFunction(
        id: "macUpdate",
        place: .thisMac,
        title: "Update Vetro on this Mac",
        sentence: "Gets the newest Vetro for Mac and starts it again.",
        glyph: KitRowGlyph(systemImage: "arrow.down.circle", tint: .blue),
        words: ["Mac App Update"],
        need: .macUpdate
    )
    static let lockMac = VetroFunction(
        id: "lockMac",
        place: .thisMac,
        title: "Lock Mac",
        sentence: "Locks the Mac screen.",
        glyph: KitRowGlyph(systemImage: "lock", tint: .blue),
        need: .unlockedMac
    )
    static let sleepMac = VetroFunction(
        id: "sleepMac",
        place: .thisMac,
        title: "Sleep Mac",
        sentence: "Puts the Mac to sleep and ends the Session.",
        glyph: KitRowGlyph(systemImage: "moon.zzz", tint: .blue),
        need: .control
    )
    static let endSession = VetroFunction(
        id: "endSession",
        place: .controls,
        title: "End Session",
        sentence: "Disconnects from this Mac.",
        glyph: KitRowGlyph(systemImage: "xmark.circle", tint: .gray),
        words: ["Disconnect"]
    )
}
