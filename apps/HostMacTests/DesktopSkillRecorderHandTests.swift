import Testing
@testable import VetroHost

extension DesktopSkillRecorderTests {
    @Test("Words that a program typed start and end no recording of a skill [control:desktop-skill-typed-hand]")
    func typedWordsNeedAHand() async throws {
        try await withHost { mac, _, _ in
            let desktop = mac.ask.services.desktop
            desktop.words = "start recording a skill"
            await desktop.find(on: mac, trusted: false)
            #expect(!desktop.talk.recorder.isActive && desktop.talk.notice == .notByHand)

            desktop.words = "start recording a skill"
            await desktop.find(on: mac, trusted: true)
            #expect(desktop.talk.recorder.isRecording)

            for words in ["cancel recording", "done, call it Tidy Up"] {
                desktop.words = words
                await desktop.find(on: mac, trusted: false)
                #expect(desktop.talk.recorder.isRecording && desktop.talk.notice == .notByHand, "\(words)")
            }
            desktop.words = "cancel recording"
            await desktop.find(on: mac, trusted: true)
            #expect(!desktop.talk.recorder.isActive)
        }
    }
}
