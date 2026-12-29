import Testing
@testable import Commander

private let apps = AppNames(["Notes", "Calendar", "Safari", "Text Edit", "Calculator", "Mail"], browser: "Safari")

private func conversation(_ calls: CapabilityCall..., in app: String = "Letter") -> Conversation.Subject {
    var talk = Conversation()
    talk.hear("first", as: nil, in: app, at: .now)
    for call in calls { talk.finish(call) }
    return talk.subject
}

private func meaning(
    _ words: String, after subject: Conversation.Subject, front: String, pending: CapabilityCall? = nil
) -> FollowUp.Meaning {
    FollowUp(subject, front: front, apps: apps, pending: pending).meaning(of: words)
}

@Suite("Follow-up requests")
struct FollowUpTests {
    @Test("A pronoun points to the app of the last step", arguments: [
        ("put it on the left", WindowSpot(.left)),
        ("Okay, now move that to the right half.", WindowSpot(.right)),
        ("center it", WindowSpot(.center)),
        ("make it full screen please", WindowSpot(.fill)),
        ("put that window on the left of display 2", WindowSpot(.left, display: 2)),
        ("move it to screen two", WindowSpot(.unchanged, display: 2))
    ])
    func placement(_ words: String, _ spot: WindowSpot) {
        let subject = conversation(.openApp("Notes"))
        #expect(meaning(words, after: subject, front: "Notes") == .calls([.place(spot)]))
        #expect(meaning(words, after: subject, front: "Safari") == .calls([.openApp("Notes"), .place(spot)]))
    }

    @Test("An app and its place in one request give two steps")
    func appPlace() {
        let none = Conversation.Subject()
        #expect(meaning("Now open Calendar on the right", after: none, front: "Letter")
            == .calls([.openApp("Calendar"), .place(WindowSpot(.right))]))
        #expect(meaning("open notes full screen", after: none, front: "Notes") == .calls([.place(WindowSpot(.fill))]))
        #expect(meaning("open the menu on the right", after: none, front: "Letter")
            == .asSaid("open the menu on the right"))
    }

    @Test("“This” always means the window in front")
    func thisWindow() {
        let subject = conversation(.openApp("Notes"))
        #expect(meaning("put this on the left", after: subject, front: "Safari") == .calls([.place(WindowSpot(.left))]))
    }

    @Test("A correction changes only the part that was wrong")
    func corrections() {
        let left = conversation(.openApp("Notes"), .place(WindowSpot(.left)))
        #expect(meaning("no, the right", after: left, front: "Notes") == .calls([.place(WindowSpot(.right))]))
        #expect(meaning("the other side instead", after: left, front: "Notes") == .calls([.place(WindowSpot(.right))]))
        #expect(meaning("actually Calendar", after: conversation(.openApp("Notes")), front: "Notes")
            == .calls([.openApp("Calendar")]))
        #expect(meaning("not Notes, Calendar", after: conversation(.openApp("Notes")), front: "Notes")
            == .calls([.openApp("Calendar")]))
        #expect(meaning("sorry, I meant Next Page", after: conversation(.press("Preview")), front: "Letter")
            == .calls([.press("Next Page")]))
        #expect(meaning("no, off", after: conversation(.turn("Captions", on: true)), front: "Letter")
            == .calls([.turn("Captions", on: false)]))
        #expect(meaning("no, up", after: conversation(.scroll(down: true)), front: "Letter")
            == .calls([.scroll(down: false)]))
    }

    @Test("A correction of a control stays a control, also when an app has that name")
    func sameKind() {
        #expect(meaning("no, Calendar", after: conversation(.press("Preview")), front: "Letter")
            == .calls([.press("Calendar")]))
    }

    @Test("A correction of an open review wins over the last finished step")
    func pending() {
        let subject = conversation(.openApp("Notes"))
        #expect(meaning("no, Next Page", after: subject, front: "Notes", pending: .press("Preview"))
            == .calls([.press("Next Page")]))
        #expect(meaning("no, see you at ten", after: subject, front: "Notes", pending: .type("nine", field: "Body"))
            == .calls([.type("see you at ten", field: "Body")]))
        #expect(meaning("no, Calendar", after: subject, front: "Notes", pending: .openApp("Mail"))
            == .calls([.openApp("Calendar")]))
    }

    @Test("A complaint asks what to do instead and a wait for something is no correction")
    func complaint() {
        let subject = conversation(.press("Preview"))
        for words in ["no, that's wrong", "No, not that.", "no, don't press it"] {
            #expect(meaning(words, after: subject, front: "Letter") == .unclear(.whatInstead))
        }
        #expect(FollowUp.correction(in: "wait for the page to load") == nil)
        #expect(FollowUp.correction(in: "wait, Calendar") == "Calendar")
    }

    @Test("A correction that is a full request replaces the old one")
    func fullCorrection() {
        let subject = conversation(.openApp("Notes"))
        #expect(meaning("no, open Safari", after: subject, front: "Notes") == .asSaid("open Safari"))
        #expect(meaning("wait, scroll down", after: subject, front: "Notes") == .asSaid("scroll down"))
    }

    @Test("Text in a field never changes by a correction")
    func textIsIn() {
        #expect(meaning("no, goodbye", after: conversation(.type("hello", field: "Body")), front: "Letter")
            == .unclear(.textIsIn))
    }

    @Test("Again repeats the last request and more goes on with a scroll")
    func repetition() {
        let scroll = conversation(.scroll(down: true))
        for words in ["again", "do that again", "keep going", "a bit more", "once more"] {
            #expect(meaning(words, after: scroll, front: "Letter") == .calls([.scroll(down: true)]))
        }
        #expect(meaning("More", after: conversation(.press("Preview")), front: "Letter") == .asSaid("More"))
        #expect(meaning("again", after: Conversation.Subject(), front: "Letter") == .unclear(.nothingToRepeat))
        let left = conversation(.openApp("Notes"), .place(WindowSpot(.left)))
        #expect(meaning("do the same for Calendar", after: left, front: "Notes")
            == .calls([.openApp("Calendar"), .place(WindowSpot(.left))]))
        #expect(meaning("what about Calendar?", after: conversation(.openApp("Notes")), front: "Notes")
            == .calls([.openApp("Calendar")]))
    }

    @Test("A calculation is never repeated key by key")
    func calculation() {
        let sum = conversation(.openApp("Calculator"), .press("2"), .press("Add"), .press("2"), .press("Equals"))
        for words in ["again", "do that again", "same for Notes"] {
            #expect(meaning(words, after: sum, front: "Calculator") == .unclear(.sayAllKeys))
        }
        #expect(meaning("calculate 2 + 2", after: sum, front: "Calculator") == .asSaid("calculate 2 + 2"))
    }

    @Test("Text is never repeated in another app")
    func repeatedText() {
        let typed = conversation(.openApp("Notes"), .type("private", field: "Body"))
        #expect(meaning("same for Mail", after: typed, front: "Notes") == .calls([.openApp("Mail")]))
    }

    @Test("Going back returns to the app before the last switch")
    func goingBack() {
        let subject = conversation(.openApp("Notes"), .openApp("Safari"), in: "Mail")
        for words in ["switch back", "go back to that app", "go back to the other app"] {
            #expect(meaning(words, after: subject, front: "Safari") == .calls([.openApp("Notes")]))
        }
        #expect(meaning("go back to mail", after: subject, front: "Safari") == .calls([.openApp("Mail")]))
        #expect(meaning("go back", after: subject, front: "Safari") == .asSaid("go back"))
        #expect(meaning("switch back", after: Conversation.Subject(), front: "Safari") == .unclear(.whichApp))
    }

    @Test("Undo reverses the last step with its own review")
    func undo() {
        #expect(meaning("put it back", after: conversation(.place(WindowSpot(.left))), front: "Letter") == .restore)
        #expect(meaning("undo that", after: conversation(.type("a", field: "Body")), front: "Letter")
            == .calls([.menu("Undo")]))
        #expect(meaning("undo that", after: conversation(.openApp("Notes")), front: "Notes")
            == .calls([.openApp("Letter")]))
        #expect(meaning("undo", after: Conversation.Subject(), front: "Letter") == .asSaid("undo"))
        #expect(meaning("undo", after: conversation(.openApp("Notes")), front: "Notes") == .asSaid("undo"))
    }

    @Test("Controls, switches and fields keep their last names")
    func names() {
        #expect(meaning("click it", after: conversation(.locate("Search")), front: "Letter")
            == .calls([.press("Search")]))
        #expect(meaning("turn it back off", after: conversation(.turn("Captions", on: true)), front: "Letter")
            == .calls([.turn("Captions", on: false)]))
        #expect(meaning("Type See you THERE in it", after: conversation(.type("Sam", field: "To")), front: "Letter")
            == .calls([.type("See you THERE", field: "To")]))
        #expect(meaning("click it", after: Conversation.Subject(), front: "Letter") == .unclear(.whichControl))
        #expect(meaning("type hello in there", after: Conversation.Subject(), front: "Letter") == .unclear(.whichField))
    }

    @Test("“It” stays in its own app after the person switches by hand [control:desktop-talk-bound]")
    func boundToApp() {
        let typed = conversation(.type("Sam", field: "Search"), in: "Notes")
        #expect(meaning("type secret in it", after: typed, front: "Safari") == .unclear(.whichField))
        #expect(meaning("again", after: typed, front: "Safari") == .unclear(.whichApp))
        #expect(meaning("undo that", after: typed, front: "Safari") == .calls([.openApp("Notes"), .menu("Undo")]))
        let pressed = conversation(.press("Preview"), in: "Notes")
        #expect(meaning("click it", after: pressed, front: "Safari")
            == .calls([.openApp("Notes"), .press("Preview")]))
        #expect(meaning("again", after: pressed, front: "Safari") == .unclear(.whichApp))
        let turned = conversation(.turn("Grid", on: true), in: "Notes")
        let off = FollowUp.Meaning.calls([.openApp("Notes"), .turn("Grid", on: false)])
        for words in ["turn it off", "undo that", "no, off"] {
            #expect(meaning(words, after: turned, front: "Safari") == off, "\(words)")
        }
        let placed = conversation(.place(WindowSpot(.left)), in: "Notes")
        #expect(meaning("again", after: placed, front: "Safari") == .calls([.place(WindowSpot(.left))]))
        let right = FollowUp.Meaning.calls([.openApp("Notes"), .place(WindowSpot(.right))])
        for words in ["put it on the other side", "no, the other side", "no, the right"] {
            #expect(meaning(words, after: placed, front: "Safari") == right, "\(words)")
        }
        let whole: [CapabilityCall] = [.openApp("Notes"), .type("Sam", field: "Search")]
        let opened = conversation(whole[0], whole[1])
        #expect(meaning("again", after: opened, front: "Safari") == .calls(whole))
    }

    @Test("Dictated words are content and never a correction or a courtesy", arguments: [
        "Type see you there", "Type use tea instead", "Type no, thanks", "Type put it on the left",
        "Write hello, please in Message", "Dictate “open Notes then undo that”"
    ])
    func content(_ words: String) {
        let subject = conversation(.openApp("Notes"), .place(WindowSpot(.left)), .type("Sam", field: "To"))
        #expect(meaning(words, after: subject, front: "Notes") == .asSaid(words))
    }

    @Test("A complete request stays as the person said it", arguments: [
        "Open Notes", "Next Page", "Type “no, not this” into Body", "Show subtitles", "What is this?",
        "Which task is due first?", "Move travel receipts into a folder called Expenses", "Turn the page"
    ])
    func untouched(_ words: String) {
        let subject = conversation(.openApp("Notes"), .place(WindowSpot(.left)))
        #expect(meaning(words, after: subject, front: "Notes") == .asSaid(words))
    }
}

@Suite("Conversation memory")
struct ConversationTests {
    @Test("The memory ends after five quiet minutes and holds twelve turns")
    func limits() {
        var talk = Conversation()
        let start = ContinuousClock.now
        for index in 0 ..< 20 {
            talk.hear("request \(index)", as: "request \(index)", in: "Letter", at: start)
        }
        talk.finish(.openApp("Notes"))
        #expect(talk.turns.count == Conversation.mostTurns)
        #expect(talk.turns.last?.said == "request 19" && talk.turns.last?.understood == nil)
        talk.forget(at: start + .seconds(299))
        #expect(talk.subject.app == "Notes")
        talk.forget(at: start + .seconds(301))
        #expect(talk.turns.isEmpty && talk.subject == Conversation.Subject())
    }

    @Test("A request in another app forgets the control, the switch, the field and the typed text of the old one")
    func otherApp() {
        var talk = Conversation()
        talk.hear("type tea in search", as: nil, in: "Notes", at: .now)
        talk.finish(.press("Preview"))
        talk.finish(.turn("Grid", on: true))
        talk.finish(.type("tea", field: "Search"))
        talk.hear("what is this", as: nil, in: "Safari", at: .now)
        #expect(talk.subject.field == nil && talk.subject.control == nil && talk.subject.toggle == nil)
        #expect(talk.subject.last.isEmpty && talk.subject.earlierApp == "Notes")
        talk.hear("open notes and put it left", as: nil, in: "Safari", at: .now)
        talk.finish(.openApp("Notes"))
        talk.finish(.place(WindowSpot(.left)))
        talk.hear("scroll", as: nil, in: "Mail", at: .now)
        #expect(talk.subject.last == [.openApp("Notes"), .place(WindowSpot(.left))])
    }

    @Test("Each request keeps its own result and its own steps")
    func results() {
        var talk = Conversation()
        talk.hear("open notes", as: nil, in: "Letter", at: .now)
        talk.finish(.openApp("Notes"))
        talk.end(.done)
        talk.hear("put it on the left", as: "Tile window left", in: "Notes", at: .now)
        talk.finish(.place(WindowSpot(.left)))
        talk.end(.unconfirmed)
        #expect(talk.turns.map(\.result) == [.done, .unconfirmed])
        #expect(talk.turns.last?.understood == "Tile window left")
        #expect(talk.subject.last == [.place(WindowSpot(.left))])
        talk.end(.missed)
        #expect(talk.turns.last?.result == .unconfirmed)
        talk.hear("again", as: nil, in: "Notes", at: .now)
        #expect(talk.subject.last == [.place(WindowSpot(.left))])
    }
}
