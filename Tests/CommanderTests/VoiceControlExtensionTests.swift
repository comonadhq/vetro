import Testing
@testable import Commander

@Suite("Voice control extensions")
struct VoiceControlExtensionTests {
    private let apps = AppNames(["Notes", "Calendar", "Safari", "Finder", "Mail"], browser: "Safari")
    private let front = FrontPlace(name: "Safari", bundleID: "com.apple.Safari")

    @Test("Echoed reply text is ignored while stop words always interrupt [prop:voice-echo-barge-in]")
    func echoFilter() {
        let now = ContinuousClock.now
        let reply = SpeechEchoFilter.RecentSpeech(
            text: "I found the search field near the top of this window. Say stop to end it.",
            spokeAt: now,
            isSpeaking: true
        )
        for echoed in [
            "found the search field near the top",
            "search field",
            "near the top of this window",
            "search"
        ] {
            #expect(SpeechEchoFilter.filterEcho(echoed, against: reply, now: now) == .ignoreEcho, "\(echoed)")
        }
        for stop in ["stop", "Stop!", "Hey Vetro, stop", "be quiet", "arrête", "Stopp", "停止", "중지", "стоп"] {
            #expect(SpeechEchoFilter.filterEcho(stop, against: reply, now: now) == .interruptStop, "\(stop)")
        }
        #expect(SpeechEchoFilter.filterEcho("open Notes", against: reply, now: now) == .passThrough("open Notes"))
        let finished = SpeechEchoFilter.RecentSpeech(
            text: "I found the search field near the top of this window.",
            spokeAt: now - .seconds(3),
            isSpeaking: false
        )
        #expect(
            SpeechEchoFilter.filterEcho("search field", against: finished, now: now) == .passThrough("search field")
        )
    }

    @Test("Echo filter handles CJK replies and preserves out-of-order short commands")
    func echoFilterCJKAndShortCommands() {
        let now = ContinuousClock.now
        let japanese = SpeechEchoFilter.RecentSpeech(
            text: "ウインドウの上部に検索フィールドがあります。",
            spokeAt: now,
            isSpeaking: true
        )
        #expect(SpeechEchoFilter.filterEcho("検索フィールドがあります", against: japanese, now: now) == .ignoreEcho)
        #expect(SpeechEchoFilter.filterEcho("停止", against: japanese, now: now) == .interruptStop)
        #expect(SpeechEchoFilter.filterEcho("メモを開く", against: japanese, now: now) == .passThrough("メモを開く"))

        let shortReply = SpeechEchoFilter.RecentSpeech(
            text: "Notes is already open.",
            spokeAt: now,
            isSpeaking: true
        )
        #expect(SpeechEchoFilter.filterEcho("already open", against: shortReply, now: now) == .ignoreEcho)
        #expect(SpeechEchoFilter.filterEcho("open Notes", against: shortReply, now: now) == .passThrough("open Notes"))
    }

    @Test("Scroll magnitude, edge jumps and navigation commands parse deterministically [prop:voice-safe-navigation]")
    func scrollAndNavigationGrammar() {
        #expect(CapabilityCall("scroll down", apps: apps) == .scroll(down: true, amount: .normal))
        #expect(CapabilityCall("scroll down a little", apps: apps) == .scroll(down: true, amount: .small))
        #expect(CapabilityCall("scroll slightly up", apps: apps) == .scroll(down: false, amount: .small))
        #expect(CapabilityCall("scroll down a lot", apps: apps) == .scroll(down: true, amount: .large))
        #expect(CapabilityCall("page down", apps: apps) == .scroll(down: true, amount: .large))
        #expect(CapabilityCall("scroll to bottom", apps: apps) == .scroll(down: true, amount: .edge))
        #expect(CapabilityCall("go to top of the page", apps: apps) == .scroll(down: false, amount: .edge))

        #expect(NavigationCommand("next tab") == .menu("Show Next Tab"))
        #expect(NavigationCommand("previous tab") == .menu("Show Previous Tab"))
        #expect(NavigationCommand("reopen closed tab") == .menu("Reopen Last Closed Tab"))
        #expect(NavigationCommand("reload page") == .menu("Reload Page"))
        #expect(NavigationCommand("zoom in") == .menu("Zoom In"))
        #expect(NavigationCommand("actual size") == .menu("Actual Size"))
        #expect(NavigationCommand("minimize window") == .menu("Minimize"))
        #expect(NavigationCommand("close tab") == .menu("Close Tab"))
    }

    @Test("Standard directory skills resolve Desktop, Documents and Downloads across languages")
    func standardDirectories() {
        let book = SkillBook(SkillBook.builtIn, languages: ["en"])
        #expect(book.run(for: "open desktop", front: front)?.calls == [.openApp("Finder"), .menu("Desktop")])
        #expect(book.run(for: "go to downloads", front: front)?.calls == [.openApp("Finder"), .menu("Downloads")])
        #expect(book.run(for: "open documents", front: front)?.calls == [.openApp("Finder"), .menu("Documents")])

        let german = SkillBook(SkillBook.builtIn, languages: ["de-DE", "en"])
        #expect(german.run(for: "open desktop", front: front)?.calls == [.openApp("Finder"), .menu("Schreibtisch")])
    }

    @Test("Mid-utterance and multilingual self-correction replaces earlier phrase without touching dictation")
    func multilingualSelfCorrection() {
        let reader = Interpreter(apps: apps, skills: SkillBook([]))
        func read(_ said: String) -> [String]? {
            let result = reader.read(said, after: Conversation.Subject(), front: front) {
                $0.replacing(" then ", with: ";").split(separator: ";").map(String.init)
            }
            if case let .words(words, _) = result { return words }
            return nil
        }
        #expect(read("open Notes actually open Safari") == ["open Safari"])
        #expect(read("öffne Notizen eigentlich öffne Safari") == ["öffne Safari"])
        #expect(read("abre Notas en realidad abre Safari") == ["abre Safari"])
        #expect(read("ouvre Notes en fait ouvre Safari") == ["ouvre Safari"])
        #expect(read("メモを開いて やっぱり サファリを開いて") == ["サファリを開いて"])
        #expect(read("打开备忘录 其实 打开浏览器") == ["打开浏览器"])
        #expect(read("Type actually call Sam") == ["Type actually call Sam"])
        #expect(read("Open Notes then type I actually like this") == ["Open Notes", "type I actually like this"])
        #expect(read("Dictate “open Notes actually open Safari”") == ["Dictate “open Notes actually open Safari”"])
    }

    @Test("Session undo ledger reverses recorded steps LIFO and clears completely [prop:voice-undo-clear]")
    func undoLedger() {
        let notes = UndoLedger.Place(app: "Notes", bundleID: "com.apple.Notes", windowTitle: "Draft")
        let safari = UndoLedger.Place(app: "Safari", bundleID: "com.apple.Safari", windowTitle: "Docs")
        var ledger = UndoLedger()
        #expect(ledger.undoLast() == .empty)
        ledger.record(.windowMove(notes, spot: WindowSpot(.left)))
        ledger.record(.appSwitch(from: notes, to: safari))
        ledger.record(.scroll(safari, start: 0.5, target: 1.0))
        ledger.record(.toggle(safari, control: "Captions", wasOn: false))
        ledger.record(.textAppend(safari, field: "Search", text: "vetro"))

        let first = ledger.peekUndo()
        #expect(first == .menuUndo(safari, field: "Search"))
        #expect(!first.isKnownReversible)
        #expect(ledger.count == 5)
        ledger.commitUndo()

        let second = ledger.undoLast()
        #expect(second == .revertToggle(safari, control: "Captions", on: false))
        #expect(second.isKnownReversible)

        #expect(ledger.undoLast() == .restoreScroll(safari, start: 0.5, target: 1.0))
        #expect(ledger.undoLast() == .switchApp(notes))
        #expect(ledger.undoLast() == .restoreWindow(notes))
        #expect(ledger.undoLast() == .empty)

        for index in 0 ..< 25 {
            ledger.record(.scroll(notes, start: Double(index) / 100, target: Double(index + 1) / 100))
        }
        #expect(ledger.count == UndoLedger.maximum)
        ledger.clear()
        #expect(ledger.isEmpty)
        #expect(ledger.undoLast() == .empty)
    }
}
