import ApplicationServices
import AskEngine
import CoreProtocol
import Testing
@testable import AccessibilityReader

@Suite("Screen Reader Tests")
struct ScreenReaderTests {
    @Test("The reader gives the name and the kind of each control, and no text [control:ask-read-controls]")
    func readerGivesNamesAndKinds() async throws {
        let app = FakeWindows([.window("Letter to Ana", [
            .button("Save"),
            FakePart(
                role: "AXGroup",
                parts: [.text("Private words"), FakePart(role: "AXTextField", title: "Name", text: "Ana")]
            ),
            FakePart(role: "AXSecureTextField", title: "PIN"),
            FakePart(role: "AXTextField", title: "Password", subrole: "AXSecureTextField"),
            FakePart(role: "AXCheckBox", title: "Loud", number: 1),
            .button("Old", isEnabled: false),
            FakePart(role: "AXButton", subrole: "AXCloseButton"),
            FakePart(role: "AXWebArea", parts: [FakePart(role: "AXLink", title: "Help")])
        ])])
        let look = try #require(await read(app))

        #expect(look.reading.controls.map(\.name) == ["Save", "Loud", "Name", "Help"])
        #expect(look.reading.controls.map(\.kind) == [.button, .onOffSwitch, .field, .link])
        #expect(look.reading.controls.map(\.isInWebPage) == [false, false, false, true])
        #expect(look.reading.controls[1].isOn == true)
        #expect(look.reading.isComplete)
        #expect(look.reading.questionText == nil)
        #expect(app.state.withLock { $0.rolesOfReadTexts }.isEmpty)
    }

    @Test("An open question hides the controls behind it and gives its text [control:ask-read-question]")
    func openQuestionHidesTheRest() async throws {
        let app = FakeWindows([.window("Files", [
            .button("Back"), .sheet([.text("Delete 3 files?"), .button("OK")])
        ])])
        let look = try #require(await read(app))

        #expect(look.reading.controls.map(\.name) == ["OK"])
        #expect(look.reading.questionText?.contains("Delete 3 files?") == true)
        #expect(app.state.withLock { $0.rolesOfReadTexts } == ["AXStaticText"])
    }

    @Test("A question that is the front window itself also gives its text [control:ask-read-front-question]")
    func frontQuestionGivesItsText() async throws {
        let parts: [FakePart] = [.text("Delete 3 files?"), .button("OK")]
        let sheet = FakeWindows([.window("Files", [.button("Back"), .sheet(parts)])])
        sheet.focus { $0.role == "AXSheet" }
        let alert = FakeWindows([.window("Alert", isModal: true, parts)])
        let panel = FakeWindows([FakePart(role: "AXWindow", title: "Panel", subrole: "AXDialog", parts: parts)])

        for app in [sheet, alert, panel] {
            let look = try #require(await read(app))
            #expect(look.reading.controls.map(\.name) == ["OK"])
            #expect(look.reading.questionText?.contains("Delete 3 files?") == true)
        }
        #expect(try #require(await read(alert)).reading.questionText?.contains("Alert") == true)
    }

    @Test("A question that changed or came after the look stops the press [control:ask-press-question]")
    func changedQuestionStopsThePress() async throws {
        let app = FakeWindows([.window("Files", [.button("Back"), .sheet([.text("Choose a format"), .button("OK")])])])
        let reader = AccessibilityReader(port: app)
        let look = try #require(await read(app))
        let press = try #require(await ready(reader, look, 0, .press))
        app.edit("AXStaticText") { $0.text = "Delete 3 files?" }
        #expect(press.refusal() == .changed)

        let quiet = FakeWindows([.window("Files", [.button("Back")])])
        let before = try #require(await read(quiet))
        quiet.state.withLock { state in
            let sheet = AccessibilityElement(AXUIElementCreateApplication(300_000))
            state.parts[sheet] = WindowPart(element: sheet, role: "AXSheet")
            state.windows.first.map { state.parts[$0]?.children.append(sheet) }
        }
        #expect(try await ready(AccessibilityReader(port: quiet), before, 0, .press) == nil)
    }

    @Test("A slow or a very large window is read in part and says so [control:ask-read-limits]")
    func largeWindowIsReadInPart() async throws {
        let many = FakeWindows([.window("Sheet", (0 ..< 1600).map { .button("Cell \($0)") })])
        #expect(try #require(await read(many)).reading.isComplete == false)
        #expect(try #require(await read(many)).reading.canHideQuestion)

        let slow = FakeWindows([.window("Sheet", (0 ..< 40).map { .button("Cell \($0)") })])
        slow.state.withLock { $0.readDuration = .milliseconds(20) }
        let look = try #require(await read(slow))
        #expect(!look.reading.isComplete)
        #expect((1 ..< 40).contains(look.reading.controls.count))
    }

    @Test("A question that the Mac cannot read in time gives no step [control:ask-read-slow-question]")
    func slowQuestionGivesNoStep() async throws {
        let many = (0 ..< 90).map { FakePart.button("Cell \($0)") }
        for parts in [many, [FakePart(role: "AXGroup", parts: many)]] {
            let app = FakeWindows([.window("Files", [.sheet(parts)])])
            app.state.withLock { $0.readDuration = .milliseconds(20) }
            #expect(try await read(app) == nil)
        }
    }

    @Test(
        "Ask never reads a protected app [control:ask-read-protected]",
        arguments: [
            "com.apple.Terminal",
            "com.apple.systempreferences",
            "com.apple.Passwords",
            "com.markmcguill.strongbox.mac",
            "in.sinew.Enpass-Desktop",
            "com.nordsec.nordpass",
            "com.keepersecurity.passwordmanager",
            "com.hicknhacksoftware.MacPass",
            "org.tabby",
            "dev.commandline.waveterm",
            "com.apple.ScreenContinuity",
            "com.apple.LocalAuthentication.UIAgent",
            "com.apple.tcc.AuthorizationPromptService",
            "uk.co.comonad.vetro.host"
        ]
    )
    func protectedAppIsNeverRead(bundleID: String) async throws {
        let app = FakeWindows([.window("Secret", [.button("Run")])])
        guard case .refused(.protectedApp) = try await AccessibilityReader(port: app).readScreen(front(bundleID)) else {
            Issue.record("Vetro read \(bundleID)")
            return
        }
    }

    @Test("A press needs the same control on top of the screen [control:ask-press-exact]")
    func pressNeedsTheSameControl() async throws {
        let app = FakeWindows([.window("Letter", [.button("Save"), .button("Close").placed(x: 300, y: 100)])])
        let reader = AccessibilityReader(port: app)
        let look = try #require(await read(app))
        let press = try #require(await ready(reader, look, 1, .press))

        #expect(press.refusal() == nil)
        #expect(press.perform() == .done)
        #expect(app.pressed == ["Close"])

        app.cover()
        #expect(press.refusal() == .notInPicture)
        app.state.withLock { $0.cover = nil }
        app.edit("AXButton") { $0.title = "Delete" }
        #expect(press.refusal() == .changed)
        app.show([.window("Letter")])
        #expect(press.refusal() == .changed)
        #expect(app.pressed == ["Close"])
    }

    @Test("A control that only its holder covers is not on top [control:ask-press-hidden]")
    func hiddenControlIsNotOnTop() async throws {
        let icon = FakePart(role: "AXImage", title: "Icon")
        let app = FakeWindows([.window("Letter", [
            FakePart(role: "AXGroup", parts: [
                FakePart(role: "AXWebArea", parts: [FakePart(role: "AXButton", title: "Reset", parts: [icon])])
            ])
        ])])
        let look = try #require(await read(app))
        app.cover { $0.role == "AXImage" }
        let press = try #require(await ready(AccessibilityReader(port: app), look, 0, .press))

        for role in ["AXWindow", "AXGroup", "AXWebArea"] {
            app.cover { $0.role == role }
            #expect(press.refusal() == .notInPicture, "\(role)")
        }
        for role in ["AXButton", "AXImage"] {
            app.cover { $0.role == role }
            #expect(press.refusal() == nil, "\(role)")
        }
    }

    @Test("The reader says when a question can hide from it [control:ask-read-hidden-question]")
    func readerSaysWhenAQuestionCanHide() async throws {
        let page = FakePart(role: "AXWebArea", parts: [FakePart(role: "AXLink", title: "Help")])
        let cases: [(FakePart, Bool)] = [
            (.window("Letter", [.button("OK")]), false),
            (.window("Letter", [.button("OK"), page]), true),
            (.window("Letter", [.sheet([.text("Which format?"), .button("OK")])]), false),
            (.window("Letter", [.sheet([.text(" "), .button("OK")])]), true),
            (.window("Letter", [.sheet([.button("OK")])]), true)
        ]
        for (window, canHide) in cases {
            #expect(try #require(await read(FakeWindows([window]))).reading.canHideQuestion == canHide, "\(window)")
        }
        let browser = FakeWindows([.window("Letter", [.button("OK")])])
        #expect(try #require(await read(browser, opensWebPages: true)).reading.canHideQuestion)
    }

    @Test("Only 0 and 1 are clear positions of a switch [control:ask-read-mixed]")
    func onlyTwoPositionsAreClear() async throws {
        for (number, isOn) in [(Double?.some(0), Bool?.some(false)), (1, true), (2, nil), (nil, nil)] {
            let app = FakeWindows([.window("A", [FakePart(role: "AXCheckBox", title: "All", number: number)])])
            #expect(try #require(await read(app)).reading.controls.map(\.isOn) == [isOn])
        }
    }

    @Test("A tab of a browser has the name of its page [control:ask-page-tab]")
    func tabOfABrowserHasAPageName() async throws {
        let app = FakeWindows([.window("Page", [
            FakePart(role: "AXRadioButton", title: "the Export button", subrole: "AXTabButton"), .button("Reload")
        ])])

        for isBrowser in [true, false] {
            let look = try #require(await read(app, opensWebPages: isBrowser))
            #expect(look.reading.controls.map(\.isInWebPage) == [isBrowser, false])
        }
    }

    @Test("Typing sends only the text of the step, and no key [control:ask-type-exact]")
    func typingSendsOnlyTheText() async throws {
        let app = FakeWindows([.window("Letter", [FakePart(role: "AXTextField", title: "Search")])])
        let reader = AccessibilityReader(port: app)
        let look = try #require(await read(app))
        let press = try #require(await ready(reader, look, 0, .type("Oat milk\n2 l")))

        #expect(press.perform() == .done)
        #expect(app.state.withLock { $0.typed } == ["Search: Oat milk\n2 l"])
        #expect(app.pressed.isEmpty)
    }

    private func read(_ app: FakeWindows, opensWebPages: Bool = false) async throws -> ScreenLook? {
        let front = try front("com.example.letter", opensWebPages: opensWebPages)
        guard case let .read(look) = await AccessibilityReader(port: app).readScreen(front) else {
            return nil
        }
        return look
    }

    private func ready(
        _ reader: AccessibilityReader,
        _ look: ScreenLook,
        _ id: Int,
        _ action: AskAction
    ) async throws -> PreparedAsk? {
        let control = look.reading.controls[id]
        let frame = try PictureFrame(x: 0, y: 0, width: 1, height: 1)
        let target = try AskTarget(name: control.name, kind: control.kind, frame: frame, isInWebPage: false)
        let step = try AskStep(app: "Letter", target: target, action: action, isFoundByAI: false)
        guard case let .ready(press) = await reader.prepare(step, on: control, of: look) else {
            return nil
        }
        return press
    }

    private func front(_ bundleID: String, opensWebPages: Bool = false) throws -> FrontApp {
        try FrontApp(
            processID: FakeWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID(bundleID), name: "Letter"),
            opensWebPages: opensWebPages
        )
    }
}
