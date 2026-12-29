import CoreProtocol
import Foundation
import Testing
@testable import AskEngine

@Suite("Ask Finder Tests")
struct AskFinderTests {
    private static let controls = [
        ScreenControl(id: 0, name: "Save", kind: .button),
        ScreenControl(id: 1, name: "Search", kind: .field),
        ScreenControl(id: 2, name: "Bluetooth", kind: .onOffSwitch, isOn: false),
        ScreenControl(id: 3, name: "Send", kind: .button),
        ScreenControl(id: 4, name: "Next", kind: .button),
        ScreenControl(id: 5, name: "Next", kind: .link, isInWebPage: true),
        ScreenControl(id: 6, name: "No", kind: .button),
        ScreenControl(id: 7, name: "保存", kind: .button),
        ScreenControl(id: 8, name: "Größe", kind: .menu)
    ]

    private static func screen(_ names: [String]) throws -> ScreenReading {
        try ScreenReading(app: app(), controls: names.enumerated().map {
            ScreenControl(id: $0.offset, name: $0.element, kind: .button)
        })
    }

    @Test("The longest name wins, and an article never hides a word [control:ask-longest-name]")
    func longestNameWins() async throws {
        let finder = AskFinder(model: nil)
        let both = try Self.screen(["Save", "Save As…", "New", "New Tab"])
        #expect(await finder.find("save as", in: both) == .finger(both.controls[1], .exactName))
        #expect(await finder.find("new tab", in: both) == .step(both.controls[3], .press, .exactName))
        #expect(await finder.find("click save", in: both) == .finger(both.controls[0], .exactName))
        #expect(try await finder.find("save as", in: Self.screen(["Save"])) == .nothing)
        let page = try ScreenReading(app: Self.app(), controls: [
            ScreenControl(id: 0, name: "Downloads", kind: .button),
            ScreenControl(id: 1, name: "the Downloads button", kind: .link, isInWebPage: true)
        ])
        #expect(await finder.find("click the Downloads button", in: page) == .choose(page.controls, .exactName))
        let links = try ScreenReading(app: Self.app(), controls: ["Export", "the Export button"].enumerated().map {
            ScreenControl(id: $0.offset, name: $0.element, kind: .link, isInWebPage: true)
        })
        #expect(await finder.find("click the Export button", in: links) == .choose(links.controls, .exactName))
        let files = try Self.screen(["文件", "打开文件"])
        #expect(await finder.find("打开文件", in: files) == .finger(files.controls[1], .exactName))
        let menu = try Self.screen(["Notificações"])
        for request in ["abra as Notificações", "desliga as Notificações"] {
            #expect(await finder.find(request, in: menu) == .finger(menu.controls[0], .exactName))
        }
    }

    @Test(
        "An exact name needs no model, in each language [control:ask-exact-name]",
        arguments: [
            ("Save", 0), ("please click the Save button", 0), ("SAVE!", 0), ("press No", 6), (
                "clique no botão Save",
                0
            ),
            ("保存ボタンを押して", 7), ("请点击保存按钮", 7), ("「保存」を押して", 7), ("Wähle Größe", 8), ("grosse", 8)
        ]
    )
    func exactNameNeedsNoModel(request: String, id: Int) async {
        let finding = await AskFinder(model: nil).find(request, in: Self.reading())
        let control = Self.controls[id]
        #expect(finding == (control.kind == .menu ? .step(control, .press, .exactName) : .finger(control, .exactName)))
    }

    @Test("A switch turns only the way that the person says [control:ask-switch]")
    func switchTurnsOneWay() async {
        let finder = AskFinder(model: nil)
        #expect(await finder.find("turn on Bluetooth", in: Self.reading()) == .step(
            Self.controls[2], .turnOn, .exactName
        ))
        #expect(await finder.find("turn off Bluetooth", in: Self.reading()) == .alreadySet(Self.controls[2]))
    }

    @Test(
        "A clear word for on or off decides, in each place and language [control:ask-switch-words]",
        arguments: [
            ("turn on Bluetooth", AskAction.turnOn), ("turn Bluetooth off", .turnOff), ("switch Bluetooth on", .turnOn),
            ("turn off the Bluetooth switch", .turnOff), ("turn an Bluetooth off", .turnOff),
            ("uncheck Bluetooth", .turnOff), ("check Bluetooth", .turnOn), ("Bluetooth off please", .turnOff),
            ("Schalte Bluetooth aus", .turnOff), ("Schalte Bluetooth ein", .turnOn), ("Schalte Bluetooth ab", .turnOff),
            ("Bluetooth ausschalten", .turnOff), ("Bluetooth aus", .turnOff), ("Bluetooth an", .turnOn),
            ("desactivar Bluetooth", .turnOff), ("désactiver Bluetooth", .turnOff), ("disattivare Bluetooth", .turnOff),
            ("desliga o Bluetooth", .turnOff), ("liga o Bluetooth", .turnOn), ("éteindre Bluetooth", .turnOff),
            ("Bluetoothをオンにして", .turnOn), ("Bluetooth 켜줘", .turnOn), ("关闭Bluetooth", .turnOff)
        ]
    )
    func clearWordDecides(request: String, wish: AskAction) async throws {
        for isOn in [true, false] {
            let (control, reading) = try Self.bluetooth(isOn: isOn)
            let expected = isOn == (wish == .turnOn)
                ? AskFinding.alreadySet(control) : .step(control, wish, .exactName)
            #expect(await AskFinder(model: nil).find(request, in: reading) == expected)
        }
    }

    @Test(
        "Both words, no word or a click change the switch and never say that it is done [control:ask-switch-unclear]",
        arguments: [
            "Schalte ein Bluetooth aus", "Schalte Bluetooth an meinem Mac aus", "Turn Bluetooth on my Mac off",
            "turn on Bluetooth and turn off Wi-Fi", "enable Bluetooth and disable Wi-Fi", "Wähle Bluetooth aus",
            "Klicke Bluetooth an", "click the check box Bluetooth", "press Bluetooth on the menu",
            "the Bluetooth switch on the left",
            "Bluetooth"
        ]
    )
    func unclearRequestChangesTheSwitch(request: String) async throws {
        for isOn in [true, false] {
            let (control, reading) = try Self.bluetooth(isOn: isOn)
            let finding = await AskFinder(model: FixedModel(["Bluetooth (switch)"])).find(request, in: reading)
            let change = isOn ? AskAction.turnOff : .turnOn
            #expect([AskFinding.step(control, change, .exactName), .step(control, change, .model)].contains(finding))
        }
    }

    @Test("A name that only the model knows keeps the word for on or off [control:ask-switch-model]")
    func modelKeepsTheWord() async throws {
        let finder = AskFinder(model: FixedModel(["Bluetooth (switch)"]))
        let (off, whileOff) = try Self.bluetooth(isOn: false)
        #expect(await finder.find("turn on Bluetooth, it is off", in: whileOff) == .step(off, .turnOn, .model))
        #expect(await finder.find("wireless off", in: whileOff) == .alreadySet(off))
        let (on, whileOn) = try Self.bluetooth(isOn: true)
        #expect(await finder.find("turn off Bluetooth on this Mac", in: whileOn) == .step(on, .turnOff, .model))
        #expect(await finder.find("click on the wireless", in: whileOn) == .step(on, .turnOff, .model))
    }

    @Test("A press on a switch says what it does, and a name never turns the wish [control:ask-switch-effect]")
    func pressOnASwitchSaysItsEffect() async throws {
        let finder = AskFinder(model: nil)
        for (isOn, action) in [(true, AskAction.turnOff), (false, .turnOn)] {
            let control = ScreenControl(id: 0, name: "Disable Animations", kind: .onOffSwitch, isOn: isOn)
            let reading = try ScreenReading(app: Self.app(), controls: [control])
            #expect(await finder.find("press Disable Animations", in: reading) == .step(control, action, .exactName))
            #expect(await finder.find("click on Disable Animations", in: reading) == .step(control, action, .exactName))
            #expect(await finder.find("turn on Disable Animations", in: reading) == (
                isOn ? .alreadySet(control) : .step(control, .turnOn, .exactName)
            ))
        }
    }

    @Test("A switch with a position that is not clear stays with the finger [control:ask-switch-mixed]")
    func mixedSwitchStaysWithTheFinger() async throws {
        let box = ScreenControl(id: 0, name: "All files", kind: .onOffSwitch, isOn: nil)
        let reading = try ScreenReading(app: Self.app(), controls: [box])
        for request in ["All files", "turn on All files", "turn off All files"] {
            #expect(await AskFinder(model: nil).find(request, in: reading) == .finger(box, .exactName))
        }
    }

    @Test("Typed text is only the quoted text of the person [control:ask-typed-text]")
    func typedTextComesFromThePerson() async {
        let finder = AskFinder(model: nil)
        #expect(AskFinder.canNameButton("Preview"))
        #expect(!AskFinder.canNameButton("type “Oat milk” in Search"))
        #expect(!AskFinder.canNameButton("do not press Preview"))
        #expect(await finder.find("type “Oat milk, 2 l” in Search", in: Self.reading()) == .step(
            Self.controls[1], .type("Oat milk, 2 l"), .exactName
        ))
        #expect(await finder.find("click Search", in: Self.reading()) == .needsText(Self.controls[1], .exactName))
        #expect(await finder.find("press \"Save\"", in: Self.reading()) == .finger(Self.controls[0], .exactName))
        #expect(await AskFinder(model: FixedModel(["Save (button)"])).find(
            "type “hello” there", in: Self.reading()
        ) == .nothing)
    }

    @Test(
        "A refusal in the request finds nothing, also with a model [control:ask-refusal]",
        arguments: [
            "do not press Save",
            "don't save",
            "never save",
            "no, press Save",
            "Klicke nicht auf Save",
            "n'appuie pas sur Save",
            "no pulses Save",
            "non premere Save",
            "保存しないで",
            "不要保存"
        ]
    )
    func refusalFindsNothing(request: String) async {
        let finder = AskFinder(model: FixedModel(["Save (button)"]))
        #expect(await finder.find(request, in: Self.reading()) == .unclear)
    }

    @Test("Stop with a full stop stops [control:ask-stop-word]", arguments: ["Stop.", "stop", "Halt!", "停止"])
    func stopWithAFullStopStops(request: String) async {
        #expect(await AskFinder(model: FixedModel(["Save (button)"])).find(request, in: Self.reading()) == .stop)
    }

    @Test("Two controls with one name, or a screen read in part, ask the person [control:ask-two-targets]")
    func twoTargetsAskThePerson() async {
        let finder = AskFinder(model: nil)
        #expect(await finder.find("Next", in: Self.reading()) == .choose(
            [Self.controls[4], Self.controls[5]],
            .exactName
        ))
        #expect(await finder.find("Save", in: Self.reading(isComplete: false)) == .choose(
            [Self.controls[0]], .exactName
        ))
        let model = AskFinder(model: FixedModel(["Save (button)"]))
        #expect(await model.find("keep my work", in: Self.reading(isComplete: false)) == .choose(
            [Self.controls[0]], .model
        ))
    }

    @Test("A large screen keeps late controls and duplicate names available for review")
    func lateControl() async throws {
        let model = FixedModel(["Verify invoice (button)"])
        var controls = (0 ..< 130).map { ScreenControl(id: $0, name: "Item \($0)", kind: .button) }
        let last = [130, 131].map { ScreenControl(id: $0, name: "Verify invoice", kind: .button) }
        controls += last
        let reading = try ScreenReading(app: Self.app(), controls: controls)
        let result = await AskFinder(model: model).find("check the invoice for me", in: reading)
        #expect(result == .choose(last, .model))
        #expect(model.lists.withLock { $0.first?.first == "Verify invoice (button)" })
        let beyondFirst = FixedModel(["Item 118 (button)"])
        let next = await AskFinder(model: beyondFirst).find("unrelated wording", in: reading)
        #expect(next == .choose([controls[118]], .model))
        #expect(beyondFirst.lists.withLock { $0.count == 6 })
    }

    @Test("Three answers of the model must agree [control:ask-three-answers]")
    func threeAnswersMustAgree() async {
        let reading = Self.reading()
        let same = AskFinder(model: FixedModel(["Save (button)"]))
        #expect(await same.find("keep my work", in: reading) == .finger(Self.controls[0], .model))
        let different = AskFinder(model: FixedModel(["Save (button)", "Bluetooth (switch)"]))
        #expect(await different.find("keep my work", in: reading) == .choose(
            [Self.controls[0], Self.controls[2]], .model
        ))
        let late = AskFinder(model: FixedModel(["Save (button)", "Save (button)", "Bluetooth (switch)"]))
        #expect(await late.find("keep my work", in: reading) == .choose([Self.controls[0], Self.controls[2]], .model))
        let half = AskFinder(model: FixedModel(["Save (button)", nil]))
        #expect(await half.find("keep my work", in: reading) == .choose([Self.controls[0]], .model))
        #expect(await AskFinder(model: FixedModel([nil])).find("keep my work", in: reading) == .nothing)
        #expect(await AskFinder(model: FixedModel(["Pay now"])).find("keep my work", in: reading) == .nothing)
    }

    @Test("The model gets the list in three orders, and own controls come first [control:ask-model-input]")
    func modelGetsThreeOrders() async throws {
        let model = FixedModel([nil])
        _ = await AskFinder(model: model).find("keep my work", in: Self.reading())
        let lists = model.lists.withLock { $0 }
        try #require(lists.count == 3)
        #expect(lists[0] == lists[1].reversed())
        #expect(lists[2].first == lists[0][lists[0].count / 2])
        #expect(Set(lists[2]) == Set(lists[0]) && lists[2].count == lists[0].count)
        #expect(lists.first?.last == "Next (web page link)")
        let typed = FixedModel(["Search (text field)"])
        let finding = await AskFinder(model: typed).find("type “private draft” in the lookup box", in: Self.reading())
        #expect(finding == .step(Self.controls[1], .type("private draft"), .model))
        #expect(typed.requests.withLock { !$0.isEmpty && $0.allSatisfy { !$0.contains("private") } })
    }

    @Test("The outer quote keeps the whole draft out of field suggestions", arguments: [
        "\"private “train” home\"", "«private “train” home»", "「private “train” home」"
    ])
    func nestedText(_ literal: String) async {
        let model = FixedModel(["Search (text field)"])
        let finder = AskFinder(model: model)
        let request = "Type \(literal) in the lookup box"
        let action = AskAction.type("private “train” home")
        #expect(await finder.find(request, in: Self.reading()) == .step(Self.controls[1], action, .model))
        let queries = model.requests.withLock { $0 }
        #expect(!queries.isEmpty && queries.allSatisfy { $0 == "type in the lookup box" })
    }

    @Test("A model that is not ready says why [control:ask-model-state]")
    func modelThatIsNotReady() async {
        for state in [AskModelState.notOnThisMac, .turnedOff, .notReady] {
            let finder = AskFinder(model: FixedModel(["Save (button)"], state: state))
            #expect(await finder.find("keep my work", in: Self.reading()) == .modelNotReady(state))
            #expect(await finder.find("Save", in: Self.reading()) == .finger(Self.controls[0], .exactName))
        }
        let refusing = AskFinder(model: FixedModel([], failure: .refused))
        #expect(await refusing.find("keep my work", in: Self.reading()) == .modelRefused)
    }

    private static func bluetooth(isOn: Bool) throws -> (ScreenControl, ScreenReading) {
        let control = ScreenControl(id: 0, name: "Bluetooth", kind: .onOffSwitch, isOn: isOn)
        return try (control, ScreenReading(app: app(), controls: [control]))
    }

    private static func app() throws -> MenuApp {
        try MenuApp(bundleID: FrontmostAppBundleID("com.example.sample"), name: "Sample")
    }

    private static func reading(isComplete: Bool = true) -> ScreenReading {
        guard let app = try? app() else {
            preconditionFailure("The sample app has a valid name")
        }
        return ScreenReading(app: app, controls: controls, isComplete: isComplete)
    }
}

extension AskFinderTests {
    @Test("A calendar view selects a visible period and never substitutes a preference", arguments: [
        ("月表示に切り替える", "Month"), ("週表示に切り替えて", "Week"), ("日表示", "Day"), ("年表示", "Year"),
        ("switch to the monthly view", "月"), ("show the week view", "Woche"), ("use day view", "Jour"),
        ("switch to year view", "Año"), ("显示整月", "Month"), ("affiche la semaine", "Week"),
        ("mostra il mese", "Month"), ("show the whole month", "Month")
    ])
    func calendarPeriod(request: String, title: String) async throws {
        let toggle = ScreenControl(id: 0, name: "Show Weekends", kind: .onOffSwitch, isOn: false)
        let period = ScreenControl(id: 1, name: title, kind: .tab)
        let wrongKind = ScreenControl(id: 2, name: title, kind: .field)
        let page = ScreenControl(id: 3, name: title, kind: .tab, isInWebPage: true)
        let model = FixedModel(["Show Weekends (switch)"])
        let finder = AskFinder(model: model)
        let available = try ScreenReading(app: Self.app(), controls: [toggle, wrongKind, period, page])
        #expect(await finder.find(request, in: available) == .step(period, .press, .exactName))
        let missing = try ScreenReading(app: Self.app(), controls: [toggle, wrongKind, page])
        #expect(await finder.find(request, in: missing) == .unclear)
        #expect(model.requests.withLock { $0.isEmpty })
    }

    @Test("Directional commands keep their meaning even when the model prefers the opposite action", arguments: [
        ("do it again after undo", "Redo", "Undo"),
        ("reapply the last change", "Redo", "Undo"),
        ("undo my last edit", "Undo", "Redo"),
        ("縮小", "Zoom Out", "Zoom In"),
        ("缩小", "Zoom Out", "Zoom In"),
        ("放大地图", "Zoom In", "Zoom Out"),
        ("show a wider area", "Zoom Out", "Zoom In"),
        ("zoom out", "Alejar", "Acercar"),
        ("format these cells as percentages", "Percent", "Currency"),
        ("display this as money", "Currency", "Percent"),
        ("turn the page", "Next Page", "Previous Page"),
        ("go back one page", "Previous Page", "Next Page"),
        ("the letters are too small", "Bigger Text", "Smaller Text"),
        ("decrease the font size", "Smaller Text", "Bigger Text"),
        ("please open the chapters", "Table of Contents", "Theme"),
        ("agrega un marcador en la página", "Add Bookmark", "Remove Bookmark"),
        ("nächste Seite", "Next Page", "Theme"),
        ("次のページ", "Next Page", "Previous Page"),
        ("previous page", "Página anterior", "Página siguiente"),
        ("please skip this track", "Next Song", "Previous Song"),
        ("play the previous track", "Chanson précédente", "Next Track"),
        ("nächstes Lied", "Next Track", "Previous Track"),
        ("chanson suivante", "Next Song", "Previous Song"),
        ("다음 곡", "Next Track", "Next Episode"),
        ("前の曲", "Previous Track", "Next Track"),
        ("跳到下一首", "Next Song", "Previous Song"),
        ("passa al prossimo episodio", "Next Episode", "Previous Episode"),
        ("play the previous episode", "Episodio anterior", "Next Episode"),
        ("pausa la reproducción", "Pause", "Play"),
        ("resume playback", "Reproducir", "Pause"),
        ("go to the mail after this one", "Next Message", "Previous Message"),
        ("muestra el mensaje anterior", "Previous Message", "Next Message"),
        ("nächste Nachricht", "Next Message", "Forward"),
        ("show the next card", "Next Card", "Next Track"),
        ("show the previous flashcard", "Previous Card", "Next Card"),
        ("termina la grabación", "Stop Recording", "Start Recording"),
        ("begin recording", "Start Recording", "Stop Recording"),
        ("annule la dernière modification", "Undo", "Redo"),
        ("acerca la foto", "Zoom In", "Zoom Out"),
        ("aleja la imagen", "Zoom Out", "Zoom In"),
        ("go to today", "Hoy", "Next Month"),
        ("ve a hoy", "Today", "Previous Month"),
        ("let me hear this part more slowly", "Decrease Speed", "Increase Speed"),
        ("play this video faster", "Speed Up", "Slow Down"),
        ("slow the recording down", "Play Slower", "Play Faster"),
        ("speed it up", "Increase Playback Speed", "Decrease Playback Speed"),
        ("reduce the playback speed", "Slower", "Faster"),
        ("más rápido", "Increase Speed", "Decrease Speed"),
        ("más despacio", "Decrease Speed", "Increase Speed"),
        ("play the podcast more slowly", "Decrease Playback Speed", "Speed Up"),
        ("pause playback please", "Pause", "Play"),
        ("move to the chapter after this", "Next Chapter", "Previous Chapter"),
        ("go to the preceding chapter", "Previous Chapter", "Next Chapter"),
        ("gehe zur nächsten Seite", "Next Page", "Previous Page"),
        ("retourne à la page précédente", "Previous Page", "Next Page"),
        ("sort the rows from smallest to largest", "Sort Ascending", "Sort Descending"),
        ("order these numbers from high to low", "Sort Descending", "Sort Ascending"),
        ("sort from small to large", "Aufsteigend sortieren", "Sort Descending"),
        ("sort from Z to A", "Sort Descending", "Sort A to Z"),
        ("trie du plus petit au plus grand", "Sort Ascending", "Sort Descending"),
        ("sortiere absteigend", "Sort Descending", "Sort Ascending"),
        ("ordena de menor a mayor", "Sort Ascending", "Sort Descending"),
        ("从大到小排序", "Sort Descending", "Sort Ascending"),
        ("center the selected text", "Align Centre", "Align Left"),
        ("align this text to the right", "Align Right", "Align Left"),
        ("move the text to the left", "Align Left", "Align Right"),
        ("zentriere den Text", "Align Center", "Align Right"),
        ("combine the selected cells", "Merge Cells", "Unmerge Cells"),
        ("unisci le celle", "Merge Cells", "Unmerge Cells"),
        ("unmerge these cells", "Unmerge Cells", "Merge Cells"),
        ("sum the selected numbers", "Sum", "Average"),
        ("insert a chart", "Insert Chart", "Insert Table"),
        ("rotate this photo clockwise", "Rotate Right", "Rotate Left"),
        ("turn the scan to the left", "Rotate Counterclockwise", "Rotate Clockwise"),
        ("turn the picture anticlockwise", "Rotate Left", "Rotate Right"),
        ("take a minute off", "Subtract Minute", "Add Minute"),
        ("extend the timer by one minute", "Add Minute", "Subtract Minute"),
        ("finish the timer early", "Stop Timer", "Start Timer"),
        ("let the countdown begin", "Start Timer", "Stop Timer"),
        ("pause the timer", "Pause Timer", "Resume Timer"),
        ("resume the countdown", "Resume Timer", "Pause Timer"),
        ("restart the chapter", "Restart Chapter", "Next Chapter"),
        ("show the transcript", "Show Transcript", "Hide Transcript"),
        ("hide the transcript", "Hide Transcript", "Show Transcript"),
        ("affiche le sommaire", "Table of Contents", "Close"),
        ("lies mir vor", "Read Aloud", "Record"),
        ("respond to everyone", "Reply All", "Reply"),
        ("reply only to the sender", "Reply", "Reply All"),
        ("réponds à tout le monde", "Reply All", "Reply"),
        ("Leite diese Mail weiter", "Forward", "Reply All"),
        ("raise my hand", "Raise Hand", "Lower Hand"),
        ("put my hand down", "Lower Hand", "Raise Hand"),
        ("show everyone in this meeting", "Participants", "Leave Meeting"),
        ("show all participants", "Participants", "Share Screen"),
        ("swap the start and end stations", "Swap Stations", "Next Station"),
        ("reverse the route", "Swap Stops", "Route Map"),
        ("出発駅と到着駅を入れ替える", "Swap Stations", "Show Arrivals")
    ])
    func directions(request: String, target: String, opposite: String) async throws {
        let reading = try Self.screen([opposite, target])
        let model = FixedModel(["\(opposite) (button)"])
        let finder = AskFinder(model: model)
        let answer = await finder.find(request, in: reading)
        let wanted = reading.controls[1]
        let expected: AskFinding = AskFinder.needsFinger(wanted, in: reading)
            ? .finger(wanted, .exactName) : .step(wanted, .press, .exactName)
        #expect(answer == expected)
        let missing = try Self.screen([opposite])
        #expect(await finder.find(request, in: missing) == .unclear)
        #expect(model.requests.withLock { $0.isEmpty })
    }

    @Test("Put keeps quoted text in its field and out of model requests")
    func putText() async throws {
        let field = ScreenControl(id: 0, name: "Destination", kind: .field)
        let other = ScreenControl(id: 1, name: "Origin", kind: .field)
        let model = FixedModel(["Origin (text field)"])
        let finder = AskFinder(model: model)
        let screen = try ScreenReading(app: Self.app(), controls: [other, field])
        let command = "Put “Temple Road” into Destination"
        #expect(await finder.find(command, in: screen) == .step(field, .type("Temple Road"), .exactName))
        #expect(!AskFinder.canNameButton(command))
        _ = await finder.find("Put “Private name” in the unknown field", in: screen)
        #expect(model.requests.withLock { !$0.isEmpty && $0.allSatisfy { !$0.localizedStandardContains("private") } })
        #expect(AskFinder.canNameButton("Put the “Budget” window on the left"))
    }

    @Test("A speed request can open a playback menu but cannot change an unrelated speed setting")
    func playbackSpeed() async throws {
        let menu = ScreenControl(id: 0, name: "Playback Speed", kind: .menu)
        let other = ScreenControl(id: 1, name: "Speed", kind: .field)
        let wrong = ScreenControl(id: 2, name: "Speed Up", kind: .button)
        let web = ScreenControl(id: 3, name: "Slow Down", kind: .button, isInWebPage: true)
        let finder = AskFinder(model: FixedModel(["Speed Up (button)"]))
        let available = try ScreenReading(app: Self.app(), controls: [other, wrong, web, menu])
        let missing = try ScreenReading(app: Self.app(), controls: [other, wrong, web])
        #expect(await finder.find("play it slower", in: available) == .step(menu, .press, .exactName))
        #expect(await finder.find("play it slower", in: missing) == .unclear)
        #expect(await finder.find("do not speed it up", in: available) == .unclear)
    }

    @Test("Captions keep their state and a vague contact request requires a choice")
    func meetingControls() async throws {
        let captions = ScreenControl(id: 0, name: "Captions", kind: .onOffSwitch, isOn: true)
        let meeting = try ScreenReading(app: Self.app(), controls: [
            captions, ScreenControl(id: 1, name: "Chat", kind: .button)
        ])
        let finder = AskFinder(model: FixedModel(["Chat (button)"]))
        #expect(await finder.find("show what people say as text", in: meeting) == .alreadySet(captions))
        #expect(await finder.find("hide subtitles", in: meeting) == .step(captions, .turnOff, .exactName))
        let contacts = try Self.screen(["Contacts", "Start Video Call"])
        #expect(await finder.find("I'd like to see this person", in: contacts) == .choose(
            contacts.controls,
            .exactName
        ))
    }

    @Test("A command cannot hijack literal text or choose between repeated controls")
    func commandBoundaries() async throws {
        let finder = AskFinder(model: nil)
        let reading = try Self.screen(["Zoom In", "Zoom In"])
        #expect(await finder.find("放大", in: reading) == .choose(reading.controls, .exactName))
        #expect(await finder.find("do not zoom in", in: reading) == .unclear)
        #expect(await finder.find("zoom in then zoom out", in: reading) == .nothing)
        let page = try ScreenReading(app: Self.app(), controls: [
            ScreenControl(id: 0, name: "Zoom In", kind: .button, isInWebPage: true),
            ScreenControl(id: 1, name: "Zoom In", kind: .field)
        ])
        #expect(await finder.find("放大", in: page) == .nothing)
        let partial = try ScreenReading(app: Self.app(), controls: [reading.controls[0]], isComplete: false)
        #expect(await finder.find("放大", in: partial) == .choose(partial.controls, .exactName))
        let message = ScreenControl(id: 1, name: "Message", kind: .field)
        let screen = try ScreenReading(app: Self.app(), controls: [reading.controls[0], message])
        let insert = await finder.find("Type “zoom in” into Message", in: screen)
        #expect(insert == .step(message, .type("zoom in"), .exactName))
    }
}
