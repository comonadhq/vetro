import CoreProtocol
import Testing
@testable import AskEngine

@Suite("Known Steps Tests")
struct KnownStepsTests {
    @Test("A button with a known harmless name is a step, in each language [control:ask-finger-harmless]", arguments: [
        "Back", "Next Page", "Close", "Cancel", "Search", "Show", "Hide", "New Tab", "Play", "Pause", "Zoom In",
        "SEARCH…", "Zurück", "Nächste Seite", "Schließen", "Suchen", "Atrás", "Página siguiente", "Cerrar", "Buscar",
        "Retour", "Page suivante", "Plus d'infos", "Rechercher", "Indietro", "Pagina successiva", "Chiudi", "Cerca",
        "Voltar", "Próxima página", "Fechar", "Pesquisar", "戻る", "次のページ", "閉じる", "検索", "뒤로", "다음 페이지", "닫기",
        "일시정지", "返回", "下一页", "搜 索", "退出全屏幕", "下一頁", "搜尋", "すべてを表示"
    ])
    func harmlessNameIsAStep(name: String) throws {
        for kind in [AskTargetKind.button, .link] {
            let control = ScreenControl(id: 0, name: name, kind: kind)
            let finding = try AskFinder(model: nil).finish(name, with: control, method: .exactName, in: Self.reading())
            #expect(finding == .step(control, .press, .exactName))
        }
    }

    @Test("Each other button stays with the finger, also when a model finds it [control:ask-finger]", arguments: [
        "Save", "Send", "Delete", "OK", "Reply", "Get", "Empty", "Next", "Yes, I'm sure", "Export Passwords",
        "Close Account", "Cancel Subscription", "Hide Forever", "Sichern", "Laden", "Entleeren", "Antworten", "Guardar",
        "Responder", "Enregistrer", "Répondre", "Salva", "Rispondi", "Salvar", "保存", "返信", "저장", "답글", "退出", "付 款",
        "注 销", "回覆", "关闭账户", "关闭", "關閉", "設定", "설정", "设置", "Forward", "Annuler", "Annulla", "Ocultar"
    ])
    func otherNameStaysWithTheFinger(name: String) async throws {
        let control = ScreenControl(id: 0, name: name, kind: .button)
        let reading = try Self.reading([control])
        #expect(await AskFinder(model: nil).find("click \(name)", in: reading) == .finger(control, .exactName))
        #expect(await AskFinder(model: FixedModel(["\(name) (button)"]))
            .find("make it so", in: reading) == .finger(control, .model))
    }

    @Test("No known name also means on or off, in each language [control:ask-finger-meaning]")
    func noKnownNameAlsoMeansOff() {
        for word in Vocabulary.turnOn + Vocabulary.turnOff + Vocabulary.on + Vocabulary.off {
            #expect(!KnownSteps.isHarmless(word), "\(word)")
        }
    }

    @Test(
        "In a question, a page or a window read in part, no name of a button is safe [control:ask-finger-question]",
        arguments: ["OK", "Cancel", "Close", "Next Page"]
    )
    func noNameIsSafeInAQuestionOrAPage(name: String) throws {
        let button = ScreenControl(id: 0, name: name, kind: .button)
        let others = [AskTargetKind.tab, .menu, .onOffSwitch, .field].map {
            ScreenControl(id: 1, name: name, kind: $0, isOn: true)
        }
        for reading in try [
            Self.reading(isQuestion: true), Self.reading(hasWebContent: true), Self.reading(isComplete: false)
        ] {
            #expect(AskFinder.needsFinger(button, in: reading))
            #expect(others.allSatisfy { !AskFinder.needsFinger($0, in: reading) })
        }
    }

    @Test("A page says itself what a part is, so only its text field is a step [control:ask-finger-page]")
    func partOfAPageStaysWithTheFinger() throws {
        for kind in AskTargetKind.allCases {
            let part = ScreenControl(
                id: 0, name: "Search", kind: kind, isOn: false, isInWebPage: true, isMadeByPage: true
            )
            #expect(
                try AskFinder.needsFinger(part, in: Self.reading(hasWebContent: true)) == (kind != .field),
                "\(kind)"
            )
        }
        let browserTab = ScreenControl(id: 0, name: "Search", kind: .tab, isInWebPage: true)
        #expect(try !AskFinder.needsFinger(browserTab, in: Self.reading(hasWebContent: true)))
    }

    @Test(
        "A switch, a menu or a tab with a dangerous word stays with the finger [control:ask-finger-guard]",
        arguments: [
            ("Delete originals", "Show originals"), ("Mostrar palavras‑passe", "Mostrar detalhes"),
            ("Ask before sending changes to events", "Show events in year view"),
            ("Chiedi prima di inviare le modifiche agli eventi", "Mostra eventi"), ("휴지통에서 30일이 지난 항목 제거", "휴지통 보기"),
            ("分享我的位置", "顯示我的位置"), ("Originale löschen", "Originale anzeigen"),
            ("Eliminar originales", "Mostrar originales"), ("Supprimer les originaux", "Afficher les originaux"),
            ("Elimina originali", "Mostra originali"), ("Apagar originais", "Mostrar originais"),
            ("オリジナルを削除", "オリジナルを表示"), ("원본 삭제", "원본 보기"), ("删除原件", "显示原件"), ("刪除原件", "顯示原件")
        ]
    )
    func dangerousWordStaysWithTheFinger(dangerous: String, harmless: String) throws {
        for kind in [AskTargetKind.onOffSwitch, .menu, .tab] {
            let controls = [dangerous, harmless].map { ScreenControl(id: 0, name: $0, kind: kind, isOn: false) }
            #expect(try controls.map { try AskFinder.needsFinger($0, in: Self.reading()) } == [true, false])
        }
        let field = ScreenControl(id: 0, name: dangerous, kind: .field)
        #expect(try !AskFinder.needsFinger(field, in: Self.reading()))
    }

    private static func reading(
        _ controls: [ScreenControl] = [],
        isQuestion: Bool = false,
        hasWebContent: Bool = false,
        isComplete: Bool = true
    ) throws -> ScreenReading {
        try ScreenReading(
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.letter"), name: "Letter"),
            controls: controls,
            isQuestion: isQuestion,
            hasWebContent: hasWebContent,
            isComplete: isComplete
        )
    }
}
