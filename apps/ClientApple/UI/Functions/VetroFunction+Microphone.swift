extension VetroFunction {
    static let useAsMicrophone = VetroFunction(
        id: "useAsMicrophone",
        place: .firstScreen,
        title: MicrophoneText.title,
        sentence: MicrophoneText.line,
        glyph: KitRowGlyph(systemImage: "mic.fill", tint: .indigo),
        words: MicrophoneText.searchWords
    )
}
