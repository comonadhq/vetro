import CoreProtocol
import Testing
@testable import AskEngine

@Suite("Steps that can run with no approval")
struct UnaskedStepTests {
    private static func reading(
        _ controls: [ScreenControl], isQuestion: Bool = false, hasWebContent: Bool = false, isComplete: Bool = true
    ) throws -> ScreenReading {
        try ScreenReading(
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.letter"), name: "Letter"),
            controls: controls,
            isQuestion: isQuestion,
            hasWebContent: hasWebContent,
            isComplete: isComplete
        )
    }

    private static func isFree(_ action: AskAction, _ control: ScreenControl) throws -> Bool {
        try AskFinder.canRunUnasked(action, on: control, in: reading([control]))
    }

    @Test("A known button, a tab, a menu, a switch and added text need no approval [control:ask-unasked-known]")
    func known() throws {
        for name in ["Back", "Next Page", "Show Sidebar", "Zurück", "次のページ"] {
            #expect(try Self.isFree(.press, ScreenControl(id: 0, name: name, kind: .button)), "\(name)")
        }
        #expect(try Self.isFree(.press, ScreenControl(id: 0, name: "Week", kind: .tab)))
        #expect(try Self.isFree(.press, ScreenControl(id: 0, name: "Font", kind: .menu)))
        #expect(try Self.isFree(.turnOn, ScreenControl(id: 0, name: "Grid", kind: .onOffSwitch, isOn: false)))
        #expect(try Self.isFree(.type("tea"), ScreenControl(id: 0, name: "Search", kind: .field)))
    }

    @Test(
        "A button that Vetro does not know or that ends work needs an approval [control:ask-unasked-lasting]",
        arguments: [
            "Save", "Delete", "Send", "Empty", "Archive", "Merge", "Load More", "Close", "Cancel", "Schließen",
            "Abbrechen", "Cerrar", "Cancelar", "Fermer", "Chiudi", "Fechar", "閉じる", "キャンセル", "닫기", "취소", "取消"
        ]
    )
    func lasting(name: String) throws {
        #expect(try !Self.isFree(.press, ScreenControl(id: 0, name: name, kind: .button)))
        let path = try MenuCommandName(app: FrontmostAppBundleID("com.example.letter"), path: ["File", name])
        #expect(!AskFinder.canRunUnasked(path))
    }

    @Test("A guarded word needs a person for each kind of control", arguments: [
        ("Delete originals", AskTargetKind.onOffSwitch, AskAction.turnOn), ("Send later", .menu, .press),
        ("Publish", .tab, .press), ("Password", .field, .type("tea"))
    ])
    func guarded(name: String, kind: AskTargetKind, action: AskAction) throws {
        #expect(try !Self.isFree(action, ScreenControl(id: 0, name: name, kind: kind, isOn: false)))
    }

    @Test("A question, a page or a window read in part always asks [control:ask-unasked-place]", arguments: [
        (AskTargetKind.button, AskAction.press), (.tab, .press), (.menu, .press), (.onOffSwitch, .turnOff),
        (.field, .type("tea"))
    ])
    func places(kind: AskTargetKind, action: AskAction) throws {
        let control = ScreenControl(id: 0, name: "Search", kind: kind, isOn: true)
        #expect(try Self.isFree(action, control))
        #expect(try !AskFinder.canRunUnasked(action, on: control, in: Self.reading([control], isQuestion: true)))
        #expect(try !AskFinder.canRunUnasked(action, on: control, in: Self.reading([control], isComplete: false)))
        #expect(try !AskFinder.canRunUnasked(action, on: control, in: Self.reading([])))
        for (inPage, byPage) in [(true, false), (true, true)] {
            let part = ScreenControl(
                id: 0, name: "Search", kind: kind, isOn: true, isInWebPage: inPage, isMadeByPage: byPage
            )
            #expect(try !AskFinder.canRunUnasked(action, on: part, in: Self.reading([part], hasWebContent: true)))
        }
    }

    @Test(
        "A radio button needs an approval, except for a known name [control:ask-unasked-radio]"
    )
    func radioButtons() throws {
        func radio(_ name: String) -> ScreenControl { ScreenControl(id: 0, name: name, kind: .tab, isRadio: true) }
        for name in ["Blue", "Week", "Never", "Close", "Cancel"] { #expect(
            try !Self.isFree(.press, radio(name)),
            "\(name)"
        ) }
        for name in ["Next Page", "Zurück"] { #expect(try Self.isFree(.press, radio(name)), "\(name)") }
    }

    @Test("A link, an empty text and an action of a different kind ask")
    func mismatches() throws {
        #expect(try !Self.isFree(.press, ScreenControl(id: 0, name: "Back", kind: .link)))
        #expect(try !Self.isFree(.type(""), ScreenControl(id: 0, name: "Search", kind: .field)))
        #expect(try !Self.isFree(.press, ScreenControl(id: 0, name: "Search", kind: .field)))
        #expect(try !Self.isFree(.turnOn, ScreenControl(id: 0, name: "Back", kind: .button)))
    }

    @Test("A menu command runs with no approval only with a known name [control:ask-unasked-menu]")
    func menus() throws {
        let app = try FrontmostAppBundleID("com.example.letter")
        for path in [
            ["View", "Show Sidebar"],
            ["Window", "Show Next Tab"],
            ["Window", "Show Previous Tab"],
            ["History", "Reopen Last Closed Tab"],
            ["View", "Reload Page"],
            ["View", "Zoom In"],
            ["View", "Zoom Out"],
            ["View", "Actual Size"],
            ["Window", "Minimize"],
            ["Go", "Desktop"],
            ["Go", "Downloads"],
            ["Go", "Documents"]
        ] {
            #expect(try AskFinder.canRunUnasked(MenuCommandName(app: app, path: path)), "\(path)")
        }
        for path in [
            ["File", "Move to Trash"],
            ["File", "Save"],
            ["Share", "Preview"],
            ["Edit", "Paste"],
            ["Edit", "Cut"],
            ["Edit", "Delete"],
            ["File", "Close Tab"],
            ["File", "Close Window"],
            ["App", "Quit"]
        ] {
            #expect(try !AskFinder.canRunUnasked(MenuCommandName(app: app, path: path)), "\(path)")
        }
    }

    @Test("Each name that ends work is on the list of known names")
    func endings() {
        #expect(KnownSteps.endingNames.allSatisfy(KnownSteps.isHarmless))
        #expect(KnownSteps.endingNames.allSatisfy(KnownSteps.endsWork))
    }
}
