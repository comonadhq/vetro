import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import AccessibilityReader

@Suite("Text Focus")
struct TextFocusTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let testDescription: String
        var role = "AXTextField"
        var subrole: String?
        var isEditable = true
        var isTerminal = false
        var frame: CGRect? = CGRect(x: 100, y: 200, width: 300, height: 24)
        var cursor: CGRect?
        var window: CGRect?
        let reading: TextFocusReading
    }

    private static func field(
        isOneLine: Bool = true,
        frame: CGRect = frame,
        place: CGRect?,
        window: CGRect? = nil
    ) -> TextFocusReading {
        .field(FocusedTextField(
            processID: 42,
            element: FakeFocus.element(1),
            window: window.map { FocusedWindow(element: FakeFocus.element(9), frame: $0) },
            isOneLine: isOneLine,
            hasSelection: false,
            frame: frame,
            place: place
        ))
    }

    private static func password(
        frame: CGRect = frame,
        place: CGRect?,
        window: CGRect? = nil
    ) -> TextFocusReading {
        .password(FocusedTextField(
            processID: 42,
            element: FakeFocus.element(1),
            window: window.map { FocusedWindow(element: FakeFocus.element(9), frame: $0) },
            isOneLine: true,
            hasSelection: false,
            frame: frame,
            place: place
        ))
    }

    private static let frame = CGRect(x: 100, y: 200, width: 300, height: 24)
    private static let page = CGRect(x: 0, y: 100, width: 800, height: 600)
    private static let cursor = CGRect(x: 140, y: 204, width: 0, height: 16)

    @Test(
        "Only a field that a person can type in counts, and its place has no text [control:text-focus-rules]",
        arguments: [
            Case(testDescription: "field", cursor: cursor, reading: field(place: cursor)),
            Case(
                testDescription: "search field",
                subrole: "AXSearchField",
                cursor: cursor,
                reading: field(place: cursor)
            ),
            Case(
                testDescription: "search field role",
                role: "AXSearchField",
                cursor: cursor,
                reading: field(place: cursor)
            ),
            Case(
                testDescription: "secure search field role",
                role: "AXSearchField",
                subrole: "AXSecureTextField",
                cursor: cursor,
                reading: password(place: cursor)
            ),
            Case(
                testDescription: "editor",
                role: "AXTextArea",
                frame: page,
                cursor: cursor,
                reading: field(isOneLine: false, frame: page, place: cursor)
            ),
            Case(
                testDescription: "editable page",
                role: "AXWebArea",
                frame: page,
                reading: field(isOneLine: false, frame: page, place: nil)
            ),
            Case(testDescription: "box with a list", role: "AXComboBox", reading: field(place: frame)),
            Case(
                testDescription: "password",
                subrole: "AXSecureTextField",
                cursor: cursor,
                reading: password(place: cursor)
            ),
            Case(testDescription: "text that is only shown", role: "AXTextArea", isEditable: false, reading: .noField),
            Case(
                testDescription: "terminal",
                role: "AXTextArea",
                isEditable: false,
                isTerminal: true,
                frame: page,
                cursor: cursor,
                reading: field(isOneLine: false, frame: page, place: cursor)
            ),
            Case(testDescription: "button in a terminal", role: "AXButton", isTerminal: true, reading: .noField),
            Case(
                testDescription: "cursor with no height",
                cursor: CGRect(x: 0, y: 900, width: 0, height: 0),
                reading: field(place: frame)
            ),
            Case(
                testDescription: "cursor outside the field",
                cursor: CGRect(x: 140, y: 700, width: 0, height: 16),
                reading: field(place: frame)
            ),
            Case(
                testDescription: "tall field with no cursor",
                role: "AXTextArea",
                frame: page,
                reading: field(isOneLine: false, frame: page, place: nil)
            ),
            Case(
                testDescription: "long document with the cursor below its window",
                role: "AXTextArea",
                frame: CGRect(x: 0, y: -400, width: 800, height: 5000),
                cursor: CGRect(x: 140, y: 4000, width: 0, height: 16),
                window: page,
                reading: field(isOneLine: false, frame: page, place: nil, window: page)
            )
        ]
    )
    func onlyAnEditableFieldCounts(item: Case) async {
        let focus = FakeFocus()
        focus.focus(
            1,
            role: item.role,
            subrole: item.subrole,
            isEditable: item.isEditable,
            frame: item.frame,
            cursor: item.cursor,
            window: item.window.map { FocusedWindow(element: FakeFocus.element(9), frame: $0) }
        )
        let reader = AccessibilityReader(port: FakeMenus([]), focusPort: focus)
        #expect(await reader.textFocus(in: 42, isTerminal: item.isTerminal) == item.reading)
    }

    @Test("An app that does not answer changes nothing, and an app that refuses has no field")
    func silentAppChangesNothing() async {
        let focus = FakeFocus()
        let reader = AccessibilityReader(port: FakeMenus([]), focusPort: focus)
        #expect(await reader.textFocus(in: 42, isTerminal: false) == .noField)
        focus.state.withLock { $0.failure = .noAnswer }
        #expect(await reader.textFocus(in: 42, isTerminal: false) == nil)
        focus.state.withLock { $0.failure = .notAllowed }
        #expect(await reader.textFocus(in: 42, isTerminal: false) == .noField)
    }

    @Test("A new app that is not ready is asked again, and not for ever [control:text-focus-watch-limit]")
    func watchTriesAgainWithALimit() async {
        let focus = FakeFocus()
        let pauses = Mutex(0)
        let reader = AccessibilityReader(port: FakeMenus([]), focusPort: focus, pause: { _ in
            pauses.withLock { $0 += 1 }
        })
        focus.state.withLock { $0.watchFailures = [.noAnswer] }
        #expect(await reader.watchFocus(of: 42) {} != nil)
        #expect(focus.state.withLock(\.watchedProcesses) == [42, 42])

        focus.state.withLock { $0.watchFailures = [.gone, .noAnswer] }
        #expect(await reader.watchFocus(of: 43) {} == nil)
        #expect(focus.state.withLock(\.watchedProcesses) == [42, 42, 43])

        pauses.withLock { $0 = 0 }
        focus.state.withLock { $0.watchFailures = Array(repeating: .noAnswer, count: 9) }
        #expect(await reader.watchFocus(of: 44) {} == nil)
        #expect(pauses.withLock { $0 } == 4)
    }
}

extension TextFocusTests {
    @Test("A field that a web page makes again at the same place stays the same field [control:text-focus-same-field]")
    func newElementAtTheSamePlaceIsTheSameField() {
        let frame = Self.frame
        #expect(Self.field(1, frame: frame).isSame(as: Self.field(2, frame: frame)))
        #expect(Self.field(1, frame: frame).isSame(as: Self.field(1, frame: frame.offsetBy(dx: 5, dy: 0))))
        #expect(!Self.field(1, frame: frame).isSame(as: Self.field(2, frame: frame.offsetBy(dx: 5, dy: 0))))
        #expect(!Self.field(1, frame: nil).isSame(as: Self.field(2, frame: nil)))
    }

    @Test("Fields at the same place in two windows or two apps are different fields [control:text-focus-other-window]")
    func fieldsInDifferentWindowsAreDifferent() {
        let first = Self.field(1, frame: Self.frame)
        #expect(!first.isSame(as: Self.field(2, frame: Self.frame, window: 8)))
        #expect(!first.isSame(as: Self.field(2, frame: Self.frame, processID: 43)))
    }

    private static func field(
        _ id: Int32,
        frame: CGRect?,
        window: Int32 = 9,
        processID: Int32 = 42
    ) -> FocusedTextField {
        FocusedTextField(
            processID: processID,
            element: FakeFocus.element(id),
            window: FocusedWindow(element: FakeFocus.element(window), frame: nil),
            isOneLine: true,
            hasSelection: false,
            frame: frame,
            place: nil
        )
    }

    @Test(
        "A selection of an app that is out of range gives no text cursor [control:text-focus-bad-selection]",
        arguments: [
            (CFRange(location: 3, length: 4), 7),
            (CFRange(location: NSNotFound, length: 0), NSNotFound),
            (CFRange(location: NSNotFound, length: 1), nil),
            (CFRange(location: -1, length: 1), nil),
            (CFRange(location: 5, length: -1), nil)
        ] as [(CFRange, Int?)]
    )
    func selectionOutOfRangeGivesNoCursor(selection: CFRange, end: Int?) {
        #expect(SystemAccessibilityPort.end(of: selection)?.location == end)
    }

    @Test(
        "Only a selection that is in range and not empty is selected text [control:text-focus-selected-text]",
        arguments: [
            (CFRange(location: 3, length: 1), true),
            (CFRange(location: 3, length: 0), false),
            (CFRange(location: NSNotFound, length: 1), false),
            (CFRange(location: -1, length: 1), false),
            (CFRange(location: 5, length: -1), false)
        ] as [(CFRange, Bool)]
    )
    func onlyARealSelectionIsText(selection: CFRange, isText: Bool) {
        #expect(SystemAccessibilityPort.isText(selection) == isText)
    }
}
