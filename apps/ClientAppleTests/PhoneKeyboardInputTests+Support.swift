import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

extension PhoneKeyboardInputTests {
    nonisolated static let presses: [InputEvent] = [
        .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5),
        .device(.pencil(.down([
            PencilSample(point: TouchPoint(x: 0.5, y: 0.5), pressure: 0.5, altitudeAngle: 1, azimuthAngle: 0)
        ])))
    ]

    @MainActor struct Phone {
        let store: WorkspaceStore
        let responder: PhysicalKeyboardResponderView
        let transport: GatedOrderTransport

        var input: PhoneKeyboardInputView {
            responder.phoneInput
        }

        func sync() {
            input.sync(store: store, place: CGRect(x: 12, y: 400, width: 300, height: 44), isReachable: true)
            responder.syncFirstResponder(shouldCaptureFocus: true, usesPhoneKeyboard: store.isPhoneKeyboardOpen)
        }

        func events() async -> [InputEvent] {
            await store.sendQueueTail?.value
            return await transport.sentInputEvents
        }

        func typedText() async -> String {
            await events().compactMap { if case let .typedText(text, _) = $0 { text } else { nil } }.joined()
        }

        func keys() async -> [UInt16] {
            await events().compactMap { if case let .key(scancode, isDown: true, _, _) = $0 { scancode } else { nil } }
        }
    }

    func withPhone(
        pauseFirstInput: Bool = false,
        lockController: FaceIDLockController? = nil,
        _ body: @MainActor (Phone) async throws -> Void
    ) async throws {
        let suite = "vetro.test.phone-keyboard.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let fixture = try await KeyboardToolbarTests().makeConnectedToolbarStore(
            defaults: defaults,
            pauseFirstInput: pauseFirstInput,
            lockController: lockController,
            menuAnswerLimit: .milliseconds(20)
        )
        let store = fixture.store
        store.hardwareKeyboardChanged(isConnected: false)
        store.handleIncomingTextFocus(nil)
        store.applyScreenSetup(ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true, keyboard: .phone))
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            let controller = UIViewController()
            let responder = PhysicalKeyboardResponderView(store: store)
            controller.view.addSubview(responder)
            window.rootViewController = controller
            window.makeKeyAndVisible()
            defer { responder.removeFromSuperview() }
            // With an input view of its own, the text takes the focus and no system keyboard loads.
            responder.phoneInput.inputView = UIView()
            let phone = Phone(store: store, responder: responder, transport: fixture.transport)
            phone.sync()
            #expect(phone.input.isFirstResponder)
            try await body(phone)
        }
        await store.disconnect(reason: "test complete")
    }
}

extension PhoneKeyboardInputView {
    func compose(_ letters: String) {
        setMarkedText(letters, selectedRange: NSRange(location: letters.utf16.count, length: 0))
    }

    func replaceLast(_ count: Int, with letters: String) {
        guard let start = position(from: endOfDocument, offset: -count),
              let range = textRange(from: start, to: endOfDocument)
        else {
            Issue.record("The text is too short")
            return
        }
        replace(range, withText: letters)
    }

    func type(_ keys: String) {
        for key in keys.map(String.init) {
            let end = NSRange(location: text.utf16.count, length: 0)
            if textView(self, shouldChangeTextIn: end, replacementText: key) {
                insertText(key)
            }
        }
    }
}
