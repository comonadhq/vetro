import ApplicationServices
import AskEngine
import CoreProtocol
import Testing
@testable import AccessibilityReader

@Suite("Screen Reader Tests")
struct ScreenReaderTests {
    @Test("The reader gives the name and the kind of each control, and no text [control:ask-read-controls]")
    func readerGivesNamesAndKinds() async throws {
        let app = FakeJobWindows([.window("Letter to Ana", [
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
        #expect(!look.reading.isQuestion && look.reading.hasWebContent)
        #expect(app.state.withLock { $0.rolesOfReadTexts }.isEmpty)
    }

    @Test("An open question hides the controls behind it and says so [control:ask-read-question]")
    func openQuestionHidesTheRest() async throws {
        let app = FakeJobWindows([.window("Files", [
            .button("Back"), .sheet([.text("Delete 3 files?"), .button("OK")])
        ])])
        let look = try #require(await read(app))

        #expect(look.reading.controls.map(\.name) == ["OK"])
        #expect(look.reading.isQuestion)
        #expect(app.state.withLock { $0.rolesOfReadTexts } == ["AXStaticText"])
    }

    @Test("A question that is the front window itself also counts as a question [control:ask-read-front-question]")
    func frontQuestionIsAQuestion() async throws {
        let parts: [FakePart] = [.text("Delete 3 files?"), .button("OK")]
        let sheet = FakeJobWindows([.window("Files", [.button("Back"), .sheet(parts)])])
        sheet.focus { $0.role == "AXSheet" }
        let alert = FakeJobWindows([.window("Alert", isModal: true, parts)])
        let panel = FakeJobWindows([FakePart(role: "AXWindow", title: "Panel", subrole: "AXDialog", parts: parts)])

        for app in [sheet, alert, panel] {
            let look = try #require(await read(app))
            #expect(look.reading.controls.map(\.name) == ["OK"])
            #expect(look.reading.isQuestion)
        }
    }

    @Test("A question that changed or came after the look stops the press [control:ask-press-question]")
    func changedQuestionStopsThePress() async throws {
        let app = FakeJobWindows([.window(
            "Files",
            [.button("Back"), .sheet([.text("Choose a format"), .button("OK")])]
        )])
        let reader = AccessibilityReader(port: app)
        let look = try #require(await read(app))
        let press = try #require(await ready(reader, look, 0, .press))
        app.edit("AXStaticText") { $0.text = "Delete 3 files?" }
        #expect(press.refusal() == .changed)

        let quiet = FakeJobWindows([.window("Files", [.button("Back")])])
        let before = try #require(await read(quiet))
        quiet.state.withLock { state in
            let sheet = AccessibilityElement(AXUIElementCreateApplication(300_000))
            state.parts[sheet] = WindowPart(element: sheet, role: "AXSheet")
            state.windows.first.map { state.parts[$0]?.children.append(sheet) }
        }
        #expect(try await ready(AccessibilityReader(port: quiet), before, 0, .press) == nil)
    }

    @Test(
        "A text that comes into the open question after the look stops the press [control:ask-press-new-text]",
        arguments: NewText.allCases
    )
    func newTextStopsThePress(change: NewText) async throws {
        let app = FakeJobWindows([.window("Files", [.sheet([
            FakePart(role: "AXTextField", title: "Name"),
            .text("Choose a name"),
            .button("Save"),
            FakePart(role: "AXCheckBox", title: "Keep the original", number: 1, isEnabled: false),
            FakePart(role: "AXGroup", title: "Details", parts: [.text("No details")])
        ])])])
        let reader = AccessibilityReader(port: app)
        let look = try #require(await read(app))
        let press = try #require(await ready(reader, look, 0, .type("Ana")))
        #expect(press.refusal() == nil)

        change.make(in: app)
        #expect(press.refusal() == .changed)
        #expect(try await ready(reader, look, 0, .type("Ana")) == nil)
    }

    @Test("A bar that moves and a control that turns on do not stop the press [control:ask-press-moving-bar]")
    func movingPartsDoNotStopThePress() async throws {
        let app = FakeJobWindows([.window("Files", [.sheet([
            FakePart(role: "AXTextField", title: "Name"),
            .text("Choose a name"),
            .bar(12),
            .button("Save", isEnabled: false),
            FakePart(role: "AXCheckBox", title: "Keep the original", number: 0)
        ])])])
        let reader = AccessibilityReader(port: app)
        let look = try #require(await read(app))
        let press = try #require(await ready(reader, look, 0, .type("Ana")))

        app.edit("AXProgressIndicator") { $0.number = 13 }
        app.edit("AXCheckBox") { $0.number = 1 }
        app.edit("AXButton") { $0.isEnabled = true }
        #expect(press.refusal() == nil)
        #expect(try await ready(reader, look, 0, .type("Ana")) != nil)
    }

    @Test("A slow or a very large window is read in part and says so [control:ask-read-limits]")
    func largeWindowIsReadInPart() async throws {
        let many = FakeJobWindows([.window("Sheet", (0 ..< 1600).map { .button("Cell \($0)") })])
        #expect(try #require(await read(many)).reading.isComplete == false)

        let slow = FakeJobWindows([.window("Sheet", (0 ..< 40).map { .button("Cell \($0)") })])
        slow.state.withLock { $0.readDuration = .milliseconds(20) }
        let look = try #require(await read(slow))
        #expect(!look.reading.isComplete)
        #expect((1 ..< 40).contains(look.reading.controls.count))
    }

    @Test("A question that the Mac cannot read in time gives no step [control:ask-read-slow-question]")
    func slowQuestionGivesNoStep() async throws {
        let many = (0 ..< 90).map { FakePart.button("Cell \($0)") }
        for parts in [many, [FakePart(role: "AXGroup", parts: many)]] {
            let app = FakeJobWindows([.window("Files", [.sheet(parts)])])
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
        let app = FakeJobWindows([.window("Secret", [.button("Run")])])
        guard case .refused(.protectedApp) = try await AccessibilityReader(port: app).readScreen(front(bundleID)) else {
            Issue.record("Vetro read \(bundleID)")
            return
        }
    }

    @Test("A read that a newer request replaced reads nothing [control:ask-read-replaced]")
    func replacedReadReadsNothing() async throws {
        let reader = AccessibilityReader(port: FakeJobWindows([.window("Letter", [.button("Save")])]))
        let front = try front("com.example.letter")
        let read = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await reader.readScreen(front)
        }

        guard case .refused(.stopped) = await read.value else {
            Issue.record("The reader read the window")
            return
        }
    }

    @Test("A press needs the same control on top of the screen [control:ask-press-exact]")
    func pressNeedsTheSameControl() async throws {
        let app = FakeJobWindows([.window("Letter", [.button("Save"), .button("Close").placed(x: 300, y: 100)])])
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

    @Test("The last look before a press ends after 1.5 seconds [control:ask-press-time]")
    func lastLookHasALimit() async throws {
        let labels = (0 ..< 200).map { FakePart.text("Line \($0)") }
        let field = FakePart(role: "AXTextField", title: "Name")
        let app = FakeJobWindows([.window("Files", [.sheet([field] + labels)])])
        let look = try #require(await read(app))
        let press = try #require(await ready(AccessibilityReader(port: app), look, 0, .type("Ana")))
        #expect(press.refusal() == nil)

        app.state.withLock { $0.readDuration = .milliseconds(200) }
        let start = app.now
        #expect(press.refusal() == .failed)
        #expect(app.now - start <= .seconds(2))
    }

    @Test("A right that ends stops the last look at once [control:ask-press-right]")
    func lostRightStopsTheLastLook() async throws {
        let app = FakeJobWindows([.window("Files", [
            .sheet([FakePart(role: "AXTextField", title: "Name")] + (0 ..< 40).map { .text("Line \($0)") })
        ])])
        let look = try #require(await read(app))
        let press = try #require(await ready(AccessibilityReader(port: app), look, 0, .type("Ana")))
        app.state.withLock { $0.rolesOfReadTexts = [] }
        var looks = 0

        let refusal = press.refusal {
            looks += 1
            return looks < 5
        }
        #expect(refusal == .stopped)
        #expect(app.state.withLock { $0.rolesOfReadTexts.count } < 5)
    }

    @Test("A control that only its holder covers is not on top [control:ask-press-hidden]")
    func hiddenControlIsNotOnTop() async throws {
        let icon = FakePart(role: "AXImage", title: "Icon")
        let app = FakeJobWindows([.window("Letter", [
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

    @Test("The reader says when a window or its app shows web content [control:ask-read-web-content]")
    func readerSaysWhenThereIsWebContent() async throws {
        let page = FakePart(role: "AXWebArea", parts: [FakePart(role: "AXLink", title: "Help")])
        let own = FakeJobWindows([.window("Letter", [.button("OK")])])
        let mixed = FakeJobWindows([.window("Letter", [.button("OK"), FakePart(role: "AXGroup", parts: [page])])])

        #expect(try #require(await read(own)).reading.hasWebContent == false)
        #expect(try #require(await read(own, opensWebPages: true)).reading.hasWebContent)
        #expect(try #require(await read(mixed)).reading.hasWebContent)
    }

    @Test("Only 0 and 1 are clear positions of a switch [control:ask-read-mixed]")
    func onlyTwoPositionsAreClear() async throws {
        for (number, isOn) in [(Double?.some(0), Bool?.some(false)), (1, true), (2, nil), (nil, nil)] {
            let app = FakeJobWindows([.window("A", [FakePart(role: "AXCheckBox", title: "All", number: number)])])
            #expect(try #require(await read(app)).reading.controls.map(\.isOn) == [isOn])
        }
    }

    @Test("A tab of a browser has the name of its page [control:ask-page-tab]")
    func tabOfABrowserHasAPageName() async throws {
        let app = FakeJobWindows([.window("Page", [
            FakePart(role: "AXRadioButton", title: "the Export button", subrole: "AXTabButton"), .button("Reload"),
            FakePart(role: "AXWebArea", parts: [FakePart(role: "AXRadioButton", title: "A", subrole: "AXTabButton")])
        ])])

        for isBrowser in [true, false] {
            let look = try #require(await read(app, opensWebPages: isBrowser))
            #expect(look.reading.controls.map(\.isInWebPage) == [isBrowser, false, true])
            #expect(look.reading.controls.map(\.isMadeByPage) == [false, false, true])
        }
    }

    @Test("Typing sends only the text of the step, and no key [control:ask-type-exact]")
    func typingSendsOnlyTheText() async throws {
        let app = FakeJobWindows([.window("Letter", [FakePart(role: "AXTextField", title: "Search")])])
        let reader = AccessibilityReader(port: app)
        let look = try #require(await read(app))
        let press = try #require(await ready(reader, look, 0, .type("Oat milk\n2 l")))

        #expect(press.perform() == .done)
        #expect(app.state.withLock { $0.typed } == ["Search: Oat milk\n2 l"])
        #expect(app.pressed.isEmpty)
    }

    private func read(_ app: FakeJobWindows, opensWebPages: Bool = false) async throws -> ScreenLook? {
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
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID(bundleID), name: "Letter"),
            opensWebPages: opensWebPages
        )
    }
}

extension ScreenReaderTests {
    @Test("Only a small unnamed button can supply a label from the picture [control:ask-unnamed-buttons]")
    func unnamedButtons() async throws {
        let button = FakePart.button("").placed(x: 50, y: 40)
        let app = FakeJobWindows([.window("Letter", [
            button, .button("Preview").placed(x: 200, y: 40),
            .button("", isEnabled: false).placed(x: 300, y: 40),
            FakePart(role: "AXButton", frame: CGRect(x: 0, y: 300, width: 800, height: 500)),
            FakePart(role: "AXButton", subrole: "AXCloseButton").placed(x: 20, y: 200),
            FakePart(role: "AXTextField", text: "Private").placed(x: 300, y: 200),
            FakePart(role: "AXTextField", subrole: "AXSecureTextField").placed(x: 100, y: 200)
        ])])
        #expect(try await read(app)?.unnamedButtons.isEmpty == true)
        let reader = AccessibilityReader(port: app)
        let front = try front("com.example.letter")
        guard case let .read(look) = await reader.readScreen(front, includeUnnamedButtons: true) else {
            Issue.record("Expected the front window")
            return
        }
        #expect(look.reading.controls.map(\.name) == ["Preview"])
        #expect(look.unnamedButtons.count == 1)
        let sample = try #require(look.unnamedButtons.first)
        #expect(sample.frame == button.frame)
        #expect(await reader.isVisible(sample, in: look, while: { true }))
        #expect(await !reader.isVisible(sample, in: look, while: { false }))
        app.cover()
        #expect(await !reader.isVisible(sample, in: look, while: { true }))
        let tooMany = (0 ..< 9).map { FakePart.button("").placed(x: CGFloat(100 * $0), y: 50) }
        for parts: [FakePart] in [[.sheet([button])], [button, FakePart(role: "AXWebArea")], tooMany] {
            let other = AccessibilityReader(port: FakeJobWindows([.window("Letter", parts)]))
            guard case let .read(window) = await other.readScreen(front, includeUnnamedButtons: true) else {
                Issue.record("Expected a reading")
                return
            }
            #expect(window.unnamedButtons.isEmpty)
        }
        #expect(app.pressed.isEmpty)
    }

    @Test(
        "A question in a new window beside the control stops the press [control:ask-press-new-question]",
        arguments: [[FakePart.button("Back")], [.sheet([.text("Choose a format"), .button("OK")])]]
    )
    func newQuestionBesideTheControlStopsThePress(parts: [FakePart]) async throws {
        let app = FakeJobWindows([.window("Files", parts)])
        let look = try #require(await read(app))
        let press = try #require(await ready(AccessibilityReader(port: app), look, 0, .press))

        app.open(.window("", isModal: true, [.text("Delete 3 files?"), .button("Delete")]))

        #expect(press.refusal() ?? press.perform() == .changed)
        #expect(app.pressed.isEmpty)
    }

    @Test("The last look for a new question has the same limits [control:ask-press-limits]")
    func lookForANewQuestionHasLimits() async throws {
        let lines = (0 ..< 40).map { FakePart.text("Line \($0)") }
        let app = FakeJobWindows([.window("Files", [.button("Back")] + lines)])
        let look = try #require(await read(app))
        let press = try #require(await ready(AccessibilityReader(port: app), look, 0, .press))
        var looks = 0

        #expect(press.refusal() == nil)
        #expect(press.refusal { looks += 1
            return looks < 20
        } == .stopped)
        app.state.withLock { $0.readDuration = .milliseconds(50) }
        let start = app.now
        #expect(press.refusal() == .failed)
        #expect(app.now - start <= .milliseconds(1600))
    }
}

enum NewText: CaseIterable, Sendable {
    case inTheQuestion
    case inAGroup
    case inATitle
    case onAGroup
    case onAnotherControl
    case onAControlThatIsOff

    func make(in app: FakeJobWindows) {
        switch self {
        case .inTheQuestion: add(to: "AXSheet", in: app)
        case .inAGroup: add(to: "AXGroup", in: app)
        case .inATitle: app.edit("AXStaticText") { ($0.text, $0.title) = (nil, "Delete 3 files?") }
        case .onAGroup: app.edit("AXGroup") { $0.title = "Delete 3 files?" }
        case .onAnotherControl: app.edit("AXButton") { $0.title = "Replace" }
        case .onAControlThatIsOff: app.edit("AXCheckBox") { $0.title = "Delete the original" }
        }
    }

    private func add(to role: String, in app: FakeJobWindows) {
        app.state.withLock { state in
            let text = FakeJobWindows.add(.text("Delete 3 files?"), to: &state)
            state.parts.first { $0.value.role == role }.map { state.parts[$0.key]?.children.append(text) }
        }
    }
}

@Suite("The control on top at a point")
struct ControlOnTopTests {
    private let point = CGPoint(x: 5, y: 5)
    private let port = SystemAccessibilityPort(leavingOut: { $0 == 9 })

    @Test("The badge and a black window of Vetro hide no control from Ask [control:ask-point-owner]")
    func ownWindowsHideNothing() throws {
        let cases: [([ListedWindow], PointOwner)] = [
            ([window(2)], .anyApp),
            ([window(1, layer: 25), window(2)], .app(2)),
            ([window(9, layer: 1501), window(2)], .app(2)),
            ([window(9, layer: 1501), window(1, layer: 25), window(2), window(3)], .app(2)),
            ([window(1), window(2)], .ownApp)
        ]
        for (windows, owner) in cases {
            #expect(port.owner(at: point, in: windows, ownPID: 1) == owner)
        }
        #expect(try port.element(at: point, in: [window(1), window(2)], ownPID: 1) == nil)
    }

    private func window(_ owner: Int32, layer: Int = 0) -> ListedWindow {
        ListedWindow(ownerPID: owner, layer: layer, bounds: CGRect(x: 0, y: 0, width: 10, height: 10))
    }
}
