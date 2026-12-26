struct GalleryText {
    let title: [String]
    let text: [String]
}

enum Story {
    static let clip = [
        ["Your Mac,", "on your iPhone."],
        ["Move the pointer", "with one finger."],
        ["Type on a", "Mac keyboard."],
        ["Your Mac asks.", "You decide."],
        ["Low on space?", "See it, then free it."]
    ]

    static let hand = GalleryText(
        title: ["Your Mac,", "in your hand"],
        text: ["See and control your Mac", "from an iPhone or iPad.", "Open source, under MIT."]
    )
    static let start = GalleryText(
        title: ["Every Mac,", "one tap away"],
        text: ["The first screen says if each Mac", "answers. Just after a session, it", "also shows the last windows."]
    )
    static let point = GalleryText(
        title: ["Point with", "one finger"],
        text: ["The trackpad sits below the Mac,", "so your hand does not hide it.", "Or touch the Mac directly."]
    )
    static let split = GalleryText(
        title: ["Split View: the Mac above, Mac keys below"],
        text: []
    )
    static let commands = GalleryText(
        title: ["Menu commands,", "by name"],
        text: ["Type a word, then tap the", "command. The front app on", "the Mac runs it."]
    )
    static let privacy = GalleryText(
        title: ["Only your", "devices get in"],
        text: ["Each session is encrypted", "from end to end. App Lock", "hides the Mac behind Face ID."]
    )
}
