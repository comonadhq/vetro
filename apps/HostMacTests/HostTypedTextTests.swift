import AppKit
import CoreProtocol
import InputEngine
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host Typed Text")
@MainActor
struct HostTypedTextTests {
    @Test(
        "A Mac text view holds exactly the text that the phone typed [control:host-typed-text-exact]",
        arguments: [
            "naïve café 😀",
            "你好，世界。こんにちは 안녕하세요",
            "👨‍👩‍👧‍👦👩🏽‍🚀🇫🇷 e\u{301} नमस्ते",
            "one\ntwo\n\n\tthree\n",
            "\n\nfirst" + String(repeating: "abcdefghijabcdefghij\n", count: 40),
            String(repeating: "\n", count: 45),
            String(repeating: "👨‍👩‍👧‍👦", count: 12)
        ]
    )
    func textViewHoldsTheExactText(text: String) throws {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let textView = NSTextView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        window.contentView = textView
        #expect(window.makeFirstResponder(textView))

        for pair in try CGEventInjector.makeIsolatedUnicodeEvents(for: text) {
            try textView.keyDown(with: #require(NSEvent(cgEvent: pair.keyDown)))
        }

        #expect(Array(textView.string.utf16) == Array(text.utf16))
    }

    @Test("Text with blank lines and tabs gives no Return and no Tab press [control:host-typed-text-no-return]")
    func blankLinesArePlainText() throws {
        let commands = CommandCounter()
        let textView = NSTextView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        textView.delegate = commands
        let window = NSWindow(contentRect: textView.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = textView
        #expect(window.makeFirstResponder(textView))

        for letters in 15 ... 21 {
            let text = String(repeating: "a", count: letters) + "\n\n\tnext"
            textView.string = ""
            for pair in try CGEventInjector.makeIsolatedUnicodeEvents(for: text) {
                try textView.keyDown(with: #require(NSEvent(cgEvent: pair.keyDown)))
            }
            #expect(textView.string == text)
        }
        #expect(commands.selectors.isEmpty)

        let returnKey = try #require(CGEventInjector.makeIsolatedUnicodeEvents(for: "\n").first)
        try textView.keyDown(with: #require(NSEvent(cgEvent: returnKey.keyDown)))
        #expect(commands.selectors == ["insertNewline:"])
    }

    @Test("One event deletes and types after one check of the Mac [control:host-typed-text-one-event]")
    func oneEventDeletesAndTypes() async throws {
        let mac = LoggedMac(isSecureInputOn: false)
        try await mac.receive(.typedText("he ", deleting: 2))
        #expect(mac.steps == [
            .check,
            .post(.key(scancode: 51, isDown: true, modifiers: [])),
            .post(.key(scancode: 51, isDown: false, modifiers: [])),
            .post(.key(scancode: 51, isDown: true, modifiers: [])),
            .post(.key(scancode: 51, isDown: false, modifiers: [])),
            .post(.unicodeText("he "))
        ])
    }

    @Test("A Mac that refuses input starts no part of a correction [control:host-typed-text-refused]")
    func refusedCorrectionPostsNothing() async {
        let mac = LoggedMac(isScreenLocked: true)
        await #expect(throws: InputEngineError.screenLocked) {
            try await mac.receive(.typedText("he ", deleting: 2))
        }
        #expect(mac.steps.isEmpty)
    }

    @Test("A password field types after one check and passes secure mode to the injector")
    func passwordFieldTypedTextPostsAfterOneCheck() async throws {
        let mac = LoggedMac(isSecureInputOn: true)
        try await mac.receive(.typedText("pw!", deleting: 1))
        #expect(mac.steps == [
            .check,
            .post(.key(scancode: 51, isDown: true, modifiers: [])),
            .post(.key(scancode: 51, isDown: false, modifiers: [])),
            .post(.unicodeText("pw!"))
        ])
        #expect(mac.secureFlags == [true, true, true])
    }

    @Test(
        "One Delete press on the Mac removes one delete unit of each script [control:host-delete-units]",
        arguments: [
            "ที่", "น้ำ", "में", "क्षि", "நி", "بِّ", "שָׁ", "ខ្មែ", "e\u{301}", "ệ", "한", "\u{1112}\u{1161}\u{11AB}",
            "か\u{3099}", "👨‍👩‍👧‍👦", "👩🏽‍🚀", "🇫🇷", "1️⃣", "你"
        ]
    )
    func deleteRemovesOneUnit(text: String) {
        let textView = NSTextView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        textView.string = "a" + text
        textView.setSelectedRange(NSRange(location: textView.string.utf16.count, length: 0))
        for _ in TypedText.deleteUnits(of: text).dropLast() {
            textView.deleteBackward(nil)
        }
        #expect(textView.string != "a")
        textView.deleteBackward(nil)
        #expect(textView.string == "a")
    }
}

@MainActor
private final class CommandCounter: NSObject, NSTextViewDelegate {
    private(set) var selectors: [String] = []

    func textView(_: NSTextView, doCommandBy selector: Selector) -> Bool {
        selectors.append(NSStringFromSelector(selector))
        return false
    }
}

private final class LoggedMac: HIDEventInjector, AccessibilityPermissionChecking, InputSessionSecurityChecking {
    enum Step: Equatable {
        case check
        case post(InjectedHIDAction)
    }

    private struct State {
        var steps: [Step] = []
        var secureFlags: [Bool] = []
    }

    private let state = Mutex(State())
    private let isSecureInputOn: Bool
    private let isLocked: Bool

    init(isSecureInputOn: Bool = false, isScreenLocked: Bool = false) {
        self.isSecureInputOn = isSecureInputOn
        isLocked = isScreenLocked
    }

    var steps: [Step] {
        state.withLock { $0.steps }
    }

    var secureFlags: [Bool] {
        state.withLock { $0.secureFlags }
    }

    func receive(_ event: InputEvent) async throws {
        let engine = InputEngine(injector: self, permissionChecker: self, sessionSecurityChecker: self)
        try await engine.handleInput(
            event,
            sessionPhase: .active(peerID: "phone", inputEnabled: true, activeDisplayID: 1)
        )
    }

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        try inject(action, secureInputActive: false)
    }

    func inject(_ action: InjectedHIDAction, secureInputActive: Bool) throws(InputEngineError) {
        state.withLock {
            $0.steps.append(.post(action))
            $0.secureFlags.append(secureInputActive)
        }
    }

    func isAccessibilityTrusted() -> Bool {
        true
    }

    func isScreenLocked() -> Bool {
        isLocked
    }

    func isSecureEventInputEnabled() -> Bool {
        state.withLock { $0.steps.append(.check) }
        return isSecureInputOn
    }
}
