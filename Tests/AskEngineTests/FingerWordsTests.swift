import CoreProtocol
import Testing
@testable import AskEngine

@Suite("Finger Words Tests")
struct FingerWordsTests {
    @Test(
        "A step that sends, deletes, pays, publishes, installs or signs out stays with the finger [control:ask-finger]",
        arguments: RiskyName.all
    )
    func riskyStepStaysWithTheFinger(risky: RiskyName) async throws {
        let control = ScreenControl(id: 0, name: risky.name, kind: .button)
        let reading = try Self.reading([control])
        #expect(await AskFinder(model: nil).find("click \(risky.name)", in: reading) == .finger(control, .exactName))
        #expect(await AskFinder(model: FixedModel(["\(risky.name) (button)"]))
            .find("make it so", in: reading) == .finger(control, .model))
    }

    @Test("Each language has words and tested names for each group [control:ask-finger-table]")
    func eachLanguageHasEachGroup() {
        #expect(Set(RiskyName.table.keys) == Set(FingerWords.all.map(\.code)))
        for words in FingerWords.all {
            for group in FingerWords.Group.allCases {
                #expect(words.groups[group]?.isEmpty == false, "\(words.code) \(group)")
                let names = RiskyName.all.filter { $0.language == words.code && $0.group == group }
                #expect(names.count >= 2, "\(words.code) \(group)")
            }
            #expect(!words.goingOn.isEmpty && !words.confirming.isEmpty, "\(words.code)")
        }
    }

    @Test("A name that only looks like a risky one is a normal step [control:ask-finger-harmless]", arguments: [
        "Sender", "Sent", "Distribute Horizontally", "Publication Date", "Toggle Line Comment", "Reformat Code",
        "Next Page", "Check for Updates", "Format übertragen", "Einkauf fortsetzen", "Régler le volume",
        "Augmenter le retrait", "Salir de pantalla completa", "Vista pública", "Ordinare per nome", "Carica video",
        "Página siguiente", "発送状況を確認", "アップデートを確認", "입출금 내역", "업데이트 확인", "寄送方式", "获取帮助"
    ])
    func harmlessNameIsANormalStep(name: String) throws {
        let control = ScreenControl(id: 0, name: name, kind: .button)
        #expect(try !AskFinder.needsFinger(control, in: Self.reading([control])))
    }

    @Test("A general word stays with the finger where a question can hide [control:ask-finger-general]", arguments: [
        "OK", "Confirm", "Yes", "Continue", "Accept", "Confirm choice", "Bestätigen", "Weiter", "Sí", "Confirmar",
        "Oui", "Continuer", "Conferma", "Continua", "Sim", "Continuar", "はい", "続ける", "확인", "계속", "确定", "繼續"
    ])
    func generalWordStaysWithTheFinger(name: String) throws {
        let own = ScreenControl(id: 0, name: name, kind: .button)
        let onPage = ScreenControl(id: 0, name: name, kind: .button, isInWebPage: true)

        #expect(try !AskFinder.needsFinger(own, in: Self.reading([own], question: "Which format?")))
        #expect(try AskFinder.needsFinger(onPage, in: Self.reading([onPage])))
        #expect(try AskFinder.needsFinger(own, in: Self.reading([own], canHideQuestion: true)))
        let help = ScreenControl(id: 0, name: "Help", kind: .button, isInWebPage: true)
        #expect(try !AskFinder.needsFinger(help, in: Self.reading([help], canHideQuestion: true)))
    }

    private static func reading(
        _ controls: [ScreenControl],
        question: String? = nil,
        canHideQuestion: Bool = false
    ) throws -> ScreenReading {
        try ScreenReading(
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.letter"), name: "Letter"),
            controls: controls,
            questionText: question,
            canHideQuestion: canHideQuestion
        )
    }
}
