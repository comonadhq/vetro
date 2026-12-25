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
        #expect(await finder.find("save as", in: both) == .step(both.controls[1], .press, .exactName))
        #expect(await finder.find("new tab", in: both) == .step(both.controls[3], .press, .exactName))
        #expect(await finder.find("click save", in: both) == .step(both.controls[0], .press, .exactName))
        #expect(try await finder.find("save as", in: Self.screen(["Save"])) == .nothing)
        let page = try ScreenReading(app: Self.app(), controls: [
            ScreenControl(id: 0, name: "Downloads", kind: .button),
            ScreenControl(id: 1, name: "the Downloads button", kind: .link, isInWebPage: true)
        ])
        #expect(await finder.find("click the Downloads button", in: page) == .choose(page.controls, .exactName))
        let files = try Self.screen(["文件", "打开文件"])
        #expect(await finder.find("打开文件", in: files) == .step(files.controls[1], .press, .exactName))
        let menu = try Self.screen(["Notificações"])
        for request in ["abra as Notificações", "desliga as Notificações"] {
            #expect(await finder.find(request, in: menu) == .step(menu.controls[0], .press, .exactName))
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
        #expect(finding == .step(Self.controls[id], .press, .exactName))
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
            "Klicke Bluetooth an", "press Bluetooth on the menu", "the Bluetooth switch on the left", "Bluetooth"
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

    @Test("Typed text is only the quoted text of the person [control:ask-typed-text]")
    func typedTextComesFromThePerson() async {
        let finder = AskFinder(model: nil)
        #expect(await finder.find("type “Oat milk, 2 l” in Search", in: Self.reading()) == .step(
            Self.controls[1], .type("Oat milk, 2 l"), .exactName
        ))
        #expect(await finder.find("click Search", in: Self.reading()) == .needsText(Self.controls[1], .exactName))
        #expect(await finder.find("press \"Save\"", in: Self.reading()) == .step(Self.controls[0], .press, .exactName))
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

    @Test("Three answers of the model must agree [control:ask-three-answers]")
    func threeAnswersMustAgree() async {
        let reading = Self.reading()
        let same = AskFinder(model: FixedModel(["Save (button)"]))
        #expect(await same.find("keep my work", in: reading) == .step(Self.controls[0], .press, .model))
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
    }

    @Test(
        "A step that sends, deletes, pays, publishes, installs or signs out stays with the finger [control:ask-finger]",
        arguments: [
            "Send",
            "Delete…",
            "Buy Now",
            "Publish",
            "Install",
            "Sign Out",
            "Löschen",
            "Abmelden",
            "Enviar",
            "Supprimer",
            "Elimina",
            "Sair",
            "削除",
            "送信",
            "삭제",
            "退出登录",
            "Move to Trash",
            "Move to Bin",
            "Check Out",
            "Unsubscribe",
            "Donate",
            "Abschicken",
            "Nachricht versenden",
            "Soumettre",
            "Passer la commande",
            "Realizar pedido",
            "Finalizar pedido",
            "送る",
            "제출"
        ]
    )
    func riskyStepStaysWithTheFinger(name: String) async throws {
        let control = ScreenControl(id: 0, name: name, kind: .button)
        let reading = try ScreenReading(app: Self.app(), controls: [control])
        #expect(await AskFinder(model: nil).find("click \(name)", in: reading) == .finger(control, .exactName))
        #expect(await AskFinder(model: FixedModel(["\(name) (button)"]))
            .find("make it so", in: reading) == .finger(control, .model))
    }

    @Test(
        "In a question about a deletion, each button stays with the finger, in each language",
        arguments: [
            "The item will be deleted immediately.", "3 Dateien werden gelöscht.", "Se eliminarán 3 archivos.",
            "3 fichiers seront supprimés.", "3 file verranno eliminati.", "3 arquivos serão excluídos.",
            "3個のファイルが削除されます。", "파일 3개가 삭제됩니다.", "3 个文件将被删除。"
        ]
    )
    func buttonOfARiskyQuestionInEachLanguage(question: String) async throws {
        let ok = ScreenControl(id: 0, name: "OK", kind: .button)
        let reading = try ScreenReading(app: Self.app(), controls: [ok], questionText: question)
        #expect(await AskFinder(model: nil).find("OK", in: reading) == .finger(ok, .exactName))
    }

    @Test("In a question about a deletion, each button stays with the finger [control:ask-finger-question]")
    func buttonOfARiskyQuestion() async throws {
        let ok = ScreenControl(id: 0, name: "OK", kind: .button)
        let field = ScreenControl(id: 1, name: "Send to", kind: .field)
        let reading = try ScreenReading(
            app: Self.app(), controls: [ok, field], questionText: "Do you want to delete 3 files?"
        )
        #expect(await AskFinder(model: nil).find("OK", in: reading) == .finger(ok, .exactName))
        #expect(await AskFinder(model: nil).find("type “Ana” in Send to", in: reading) == .step(
            field, .type("Ana"), .exactName
        ))
        for name in ["Sender", "Sent"] {
            #expect(!AskFinder.needsFinger(ScreenControl(id: 2, name: name, kind: .button), in: Self.reading()))
        }
    }

    @Test("A model that is not ready says why [control:ask-model-state]")
    func modelThatIsNotReady() async {
        for state in [AskModelState.notOnThisMac, .turnedOff, .notReady] {
            let finder = AskFinder(model: FixedModel(["Save (button)"], state: state))
            #expect(await finder.find("keep my work", in: Self.reading()) == .modelNotReady(state))
            #expect(await finder.find("Save", in: Self.reading()) == .step(Self.controls[0], .press, .exactName))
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
