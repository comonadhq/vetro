import AppKit
import Commander
import SwiftUI
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    private func gallery(_ view: some View, _ name: String, _ size: CGSize, _ expected: [String]) throws {
        let shown = view.frame(width: size.width, height: size.height)
        let text = try visibleText(of: shown, size: size, expecting: expected)
        #expect(text.showsAll, "\(text)")
        guard let folder = ProcessInfo.processInfo.environment["VETRO_ASK_SCREENS_OUT"] else { return }
        let output = URL(filePath: folder, directoryHint: .isDirectory)
        for (style, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            try hostPNG(of: shown, in: appearance).write(to: output.appending(path: "mac-\(name)-\(style).png"))
        }
    }

    @Test("The approval setting says what runs at once")
    func approvalRow() throws {
        let mac = try makeMac()
        let options = mac.ask.services.preferences
        let size = CGSize(width: 560, height: 96)
        for (approval, words) in [
            (DesktopPreferences.Approval.every, ["Ask for Approval", "Nothing runs", "Every step"]),
            (.destructive, ["Ask for Approval", "still ask", "Destructive steps only"])
        ] {
            options.approval = approval
            let row = KitCard { DesktopApprovalRow(mac: mac, options: options) }.padding(12)
            try gallery(row, "approval-\(approval.rawValue)", size, words)
        }
        let consent = DesktopApprovalConsent(allow: { _ in true }, cancel: {})
        try gallery(consent, "approval-consent", CGSize(width: 450, height: 330), [
            "Ask Only Before Destructive Steps", "web search", "voice nearby", "Ask Less Often"
        ])
    }

    @Test("The conversation shows the words, what Vetro understood and who acts next")
    func talkCards() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        desktop.talk.use(AppNames(["Notes", "Calendar", "Safari"]))
        windows.show([.window("Letter", [
            .button("Preview").placed(x: 100, y: 100), .button("Next Page").placed(x: 200, y: 100),
            FakePart(role: "AXTextField", title: "Quantity", frame: CGRect(x: 100, y: 240, width: 90, height: 20))
        ])])
        desktop.talk.isOn = true
        try requestImage(
            mac,
            name: "talk-ideas",
            height: 372,
            expected: ["Listen", "Think", "Review", "Act", "Try saying"]
        )
        await desktop.take(utterance: "Click Next Page", on: mac)
        await desktop.approve(on: mac)
        desktop.reset()
        await desktop.take(utterance: "No, Preview", on: mac)
        await desktop.take(utterance: "yes", on: mac)
        try requestImage(mac, name: "talk-review", height: 546, expected: [
            "No, Preview", "Press Preview", "Approve Step", "A voice cannot approve", "Stop"
        ])
        desktop.reset()
        await desktop.take(utterance: "Fill the quantity field with free.", on: mac)
        try requestImage(
            mac,
            name: "talk-text",
            height: 546,
            expected: ["Quantity", "free", "Approve Step", "Add Full Stop"]
        )
        desktop.retype("3")
        await desktop.approve(on: mac)
        desktop.reset()
        #expect(windows.state.withLock { $0.typed } == ["Quantity: 3"])
        await desktop.take(utterance: "switch back", on: mac)
        try requestImage(mac, name: "talk-question", height: 420, expected: ["Which app do you mean"])
    }

    @Test("The skills page shows each app, its permissions and its phrases")
    func skillCards() throws {
        let mac = try makeMac()
        let skills = mac.ask.services.skills
        let size = CGSize(width: 520, height: 620)
        let page = Form { DesktopSkillRows(mac: mac, skills: skills) }.formStyle(.grouped)
        try gallery(page, "skills", size, ["Built in", "Notes", "Finder", "Add Skill"])
        let mail = try #require(SkillBook.builtIn.first { $0.id == "mail" })
        try gallery(
            DesktopSkillReview(skill: mail, add: {}, cancel: {}),
            "skill-review",
            CGSize(width: 440, height: 420),
            ["Add the “Mail” Skill?", "Choose a menu command", "Add your words to a field", "Add Skill", "Cancel"]
        )
    }

    @Test("A shortcut of macOS fills in the request and starts nothing [control:desktop-intent-draft]")
    func intentDraft() async throws {
        let mac = try makeMac()
        #expect(throws: AskIntentDoor.Refusal.notReady) { try AskIntentDoor.draft("Preview", on: mac) }
        mac.turnAsk(true)
        defer { mac.ask.services.closeDesktop() }
        try AskIntentDoor.draft("Preview", on: mac)
        let desktop = mac.ask.services.desktop
        #expect(desktop.words == "Preview" && desktop.phase == .idle && !desktop.talk.isOn)
        #expect(windows.pressed.isEmpty)
        await desktop.find(on: mac)
        #expect(throws: AskIntentDoor.Refusal.notReady) { try AskIntentDoor.draft("Send", on: mac) }
        #expect(desktop.words == "Preview")
        power.setScreenLocked(true)
        #expect(throws: AskIntentDoor.Refusal.notReady) { try AskIntentDoor.draft("Send", on: mac) }
    }
}
