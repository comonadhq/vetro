import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import InputEngine

#if os(macOS)
    import CoreGraphics
#endif

@Suite("Virtual Keyboard Report, Layout Map, and Held-Key Affinity")
struct VirtualKeyboardTests {
    @Test("KeyboardReport encode and decode form a retract across boundary and seeded values")
    func keyboardReportRetract() {
        let states: [KeyboardReportState] = [
            .neutral,
            KeyboardReportState(modifiers: 0x02, usages: [0x04]),
            KeyboardReportState(modifiers: 0x05, usages: [0x04, 0x05, 0x06, 0x07, 0x08]),
            KeyboardReportState(modifiers: 0xFF, usages: [0x28, 0x28, 0x00, 0x2A])
        ]
        for state in states {
            let encoded = KeyboardReport.encode(state)
            #expect(encoded.count == KeyboardReport.reportByteCount)
            #expect(KeyboardReport.decode(encoded) == state)
        }
        #expect(KeyboardReport.encode(.neutral) == Data(count: 8))
        #expect(KeyboardReport.decode(Data(count: 7)) == nil)
        #expect(KeyboardReport.decode(Data([0, 1, 0, 0, 0, 0, 0, 0])) == nil)
        #expect(KeyboardReport.decode(Data([0, 0, 0, 0, 0, 0, 0, 1])) == nil)
        #expect(KeyboardReport.hidUsage(forMacScancode: 0x00) == 0x04)
        #expect(KeyboardReport.hidUsage(forMacScancode: 0x24) == 0x28)
        #expect(KeyboardReport.hidUsage(forMacScancode: 0x33) == 0x2A)
        #expect(KeyboardReport.hidModifierBit(forMacScancode: 0x38) == 0x02)
    }

    @Test("Right-side modifiers and transient shortcut modifiers release cleanly to neutral")
    func rightSideModifierAndTransientShortcutReleaseToNeutral() {
        var tracker = VirtualKeyboardTracker()

        let rightShiftDown = tracker.press(scancode: 0x3C, modifiers: [.shift])
        #expect(rightShiftDown == KeyboardReportState(modifiers: 0x20, usages: []))
        let rightShiftUp = tracker.release(scancode: 0x3C, modifiers: [.shift])
        #expect(rightShiftUp == .neutral)
        #expect(!tracker.hasHeldKeys)

        let plainADown = tracker.press(scancode: 0x00, modifiers: [])
        #expect(plainADown == KeyboardReportState(modifiers: 0, usages: [0x04]))
        let plainAUp = tracker.release(scancode: 0x00, modifiers: [])
        #expect(plainAUp == .neutral)
        #expect(!tracker.hasHeldKeys)

        let zoomDown = tracker.press(scancode: 0x18, modifiers: [.command])
        #expect(zoomDown == KeyboardReportState(modifiers: 0x08, usages: [0x2E]))
        let zoomUp = tracker.release(scancode: 0x18, modifiers: [.command])
        #expect(zoomUp == .neutral)
        #expect(!tracker.hasHeldKeys)
        #expect(tracker.releaseAll() == nil)

        _ = tracker.press(scancode: 0x18, modifiers: [.command])
        #expect(tracker.hasHeldKeys)
        #expect(tracker.releaseAll() == .neutral)
        #expect(!tracker.hasHeldKeys)
    }

    @Test("ASCIICapableLayoutSnapshot builds on MainActor and serves immutable maps off-main")
    func layoutSnapshotBuildsOnMainActorAndReadsSafelyOffMain() async {
        #if os(macOS)
            let snapshot = await MainActor.run {
                ASCIICapableLayoutSnapshot(observeSystemChanges: false)
            }
            let map = await Task.detached {
                snapshot.map
            }.value
            #expect(map == snapshot.map)
        #endif
    }

    @Test(
        "Held-key affinity routes keyUp to VirtualKeyboardPort after Secure Input [control:virtual-keyboard-affinity]"
    )
    func heldKeyBackendAffinityAndFallback() throws {
        #if os(macOS)
            let keyboard = RecordedKeyboardPort()
            let fallbackEvents = RecordedCGEvents()
            let azerty = ASCIICapableLayoutMap(entries: [
                "a": ASCIICapableKeystroke(hidUsage: 0x14, hidModifiers: 0),
                "A": ASCIICapableKeystroke(hidUsage: 0x14, hidModifiers: 0x02)
            ])
            let injector = CGEventInjector(
                virtualKeyboard: keyboard,
                layoutMapProvider: { azerty },
                postKeyboardCGEvent: { event in fallbackEvents.record(event) }
            )

            try injector.inject(.key(scancode: 0x00, isDown: true, modifiers: []), secureInputActive: true)
            #expect(keyboard.reports == [KeyboardReport.encode(KeyboardReportState(modifiers: 0, usages: [0x04]))])
            #expect(fallbackEvents.entries.isEmpty)

            try injector.inject(.key(scancode: 0x00, isDown: false, modifiers: []), secureInputActive: false)
            #expect(keyboard.reports.count == 2)
            #expect(keyboard.reports.last == KeyboardReport.encode(.neutral))
            #expect(fallbackEvents.entries.isEmpty)

            try injector.inject(.key(scancode: 0x00, isDown: true, modifiers: []), secureInputActive: false)
            try injector.inject(.key(scancode: 0x00, isDown: false, modifiers: []), secureInputActive: false)
            #expect(keyboard.reports.count == 2)
            #expect(fallbackEvents.entries.count == 2)

            fallbackEvents.clear()
            keyboard.clear()
            try injector.inject(.unicodeText("aA🚀"), secureInputActive: true)
            #expect(keyboard.reports == [
                KeyboardReport.encode(KeyboardReportState(modifiers: 0, usages: [0x14])),
                KeyboardReport.encode(.neutral),
                KeyboardReport.encode(KeyboardReportState(modifiers: 0x02, usages: [0x14])),
                KeyboardReport.encode(.neutral)
            ])
            #expect(fallbackEvents.entries.count == 2)
            #expect(fallbackEvents.entries.allSatisfy { $0.unicode == "🚀" && $0.flags == 0 })

            try injector.inject(.key(scancode: 0x0B, isDown: true, modifiers: [.shift]), secureInputActive: true)
            injector.disconnectGamepad()
            #expect(keyboard.reports.last == KeyboardReport.encode(.neutral))
            #expect(keyboard.closeCount == 1)
        #endif
    }

    @Test("Unavailable VirtualKeyboardPort falls back cleanly to single-scalar CGEvent during Secure Input")
    func nilVirtualKeyboardFallsBackToSingleScalarCGEvent() throws {
        #if os(macOS)
            let fallbackEvents = RecordedCGEvents()
            let injector = CGEventInjector(
                virtualKeyboard: nil,
                postKeyboardCGEvent: { event in fallbackEvents.record(event) }
            )
            try injector.inject(.unicodeText("ab!"), secureInputActive: true)
            #expect(fallbackEvents.entries.count == 6)
            #expect(fallbackEvents.entries.map(\.unicode) == ["a", "a", "b", "b", "!", "!"])
            #expect(fallbackEvents.entries.allSatisfy { $0.flags == 0 })
        #endif
    }

    @Test("VirtualKeyboardPort failure on send falls back to CGEvent without leaking held state")
    func virtualKeyboardFailureFallsBackCleanly() throws {
        #if os(macOS)
            let keyboard = RecordedKeyboardPort()
            let fallbackEvents = RecordedCGEvents()
            let injector = CGEventInjector(
                virtualKeyboard: keyboard,
                postKeyboardCGEvent: { event in fallbackEvents.record(event) }
            )
            keyboard.failNext()
            try injector.inject(.key(scancode: 0x00, isDown: true, modifiers: []), secureInputActive: true)
            #expect(fallbackEvents.entries.count == 1)
            #expect(keyboard.closeCount == 1)
        #endif
    }

    @Test("Secure unicode typing paces virtual HID press and release reports [control:virtual-keyboard-pacing]")
    func secureUnicodeTypingPacesVirtualKeystrokes() throws {
        #if os(macOS)
            let keyboard = RecordedKeyboardPort()
            let pacingCount = Mutex(0)
            let map = ASCIICapableLayoutMap(entries: [
                "a": ASCIICapableKeystroke(hidUsage: 0x04, hidModifiers: 0),
                "A": ASCIICapableKeystroke(hidUsage: 0x04, hidModifiers: 0x02)
            ])
            let injector = CGEventInjector(
                virtualKeyboard: keyboard,
                layoutMapProvider: { map },
                keystrokePacing: { pacingCount.withLock { $0 += 1 } }
            )

            injector.prepareVirtualKeyboard()
            #expect(keyboard.prepareCount == 1)

            try injector.inject(.unicodeText("aA"), secureInputActive: true)
            #expect(keyboard.reports == [
                KeyboardReport.encode(KeyboardReportState(modifiers: 0, usages: [0x04])),
                KeyboardReport.encode(.neutral),
                KeyboardReport.encode(KeyboardReportState(modifiers: 0x02, usages: [0x04])),
                KeyboardReport.encode(.neutral)
            ])
            #expect(pacingCount.withLock(\.self) == 4)
        #endif
    }

    @Test("Biometric unlock release clears held keys without closing virtual keyboard [control:virtual-keyboard-warm]")
    func biometricUnlockReleaseKeepsVirtualKeyboardWarm() async throws {
        #if os(macOS)
            let keyboard = RecordedKeyboardPort()
            let injector = CGEventInjector(
                virtualKeyboard: keyboard,
                keystrokePacing: {}
            )
            let permissions = StubAlwaysTrustedPermissions()
            let security = StubSecureInputSecurity()
            let engine = InputEngine(
                injector: injector,
                permissionChecker: permissions,
                sessionSecurityChecker: security
            )
            let sessionID = UUID()
            await engine.activateSession(sessionID, inputEnabled: true)
            try await engine.handleInput(
                .key(scancode: 0x00, isDown: true, modifiers: []),
                sessionID: sessionID,
                sessionPhase: .active(peerID: "phone", inputEnabled: true, activeDisplayID: 1)
            )
            #expect(keyboard.reports.count == 1)

            await engine.releaseAllInputs(reason: .biometricUnlock)
            #expect(keyboard.reports.last == KeyboardReport.encode(.neutral))
            #expect(keyboard.closeCount == 0)

            await engine.releaseAllInputs(reason: .disconnect)
            #expect(keyboard.closeCount == 1)
        #endif
    }

    @Test("Secure unicode keystroke tracks held state across pacing and clears stale held scancodes")
    func secureUnicodeKeystrokeUpdatesTracker() throws {
        #if os(macOS)
            let keyboard = RecordedKeyboardPort()
            let map = ASCIICapableLayoutMap(entries: [
                "b": ASCIICapableKeystroke(hidUsage: 0x05, hidModifiers: 0)
            ])
            let sawHeldDuringPacing = Mutex(false)
            let injectorBox = Mutex<CGEventInjector?>(nil)
            let injector = CGEventInjector(
                virtualKeyboard: keyboard,
                layoutMapProvider: { map },
                keystrokePacing: {
                    if !sawHeldDuringPacing.withLock(\.self), let current = injectorBox.withLock(\.self) {
                        sawHeldDuringPacing.withLock { $0 = true }
                        current.releaseVirtualInputs(closingVirtualKeyboard: false)
                    }
                }
            )
            injectorBox.withLock { $0 = injector }

            try injector.inject(.unicodeText("b"), secureInputActive: true)
            #expect(keyboard.reports.count == 3)
            #expect(keyboard.reports[1] == KeyboardReport.encode(.neutral))
        #endif
    }
}

private struct StubAlwaysTrustedPermissions: AccessibilityPermissionChecking {
    func isAccessibilityTrusted() -> Bool { true }
}

private struct StubSecureInputSecurity: InputSessionSecurityChecking {
    func isScreenLocked() -> Bool { false }
    func isSecureEventInputEnabled() -> Bool { true }
}

#if os(macOS)
    private struct RecordedCGEventEntry: Sendable, Equatable {
        let flags: UInt64
        let unicode: String
    }

    private final class RecordedCGEvents: Sendable {
        private let state = Mutex<[RecordedCGEventEntry]>([])

        var entries: [RecordedCGEventEntry] { state.withLock(\.self) }

        func record(_ event: CGEvent) {
            var length = 0
            var buffer = [UniChar](repeating: 0, count: 16)
            event.keyboardGetUnicodeString(
                maxStringLength: buffer.count,
                actualStringLength: &length,
                unicodeString: &buffer
            )
            let text = String(utf16CodeUnits: Array(buffer.prefix(length)), count: length)
            let entry = RecordedCGEventEntry(flags: event.flags.rawValue, unicode: text)
            state.withLock { $0.append(entry) }
        }

        func clear() { state.withLock { $0.removeAll() } }
    }
#endif

private final class RecordedKeyboardPort: VirtualKeyboardPort {
    private struct State {
        var reports: [Data] = []
        var prepareCount = 0
        var closeCount = 0
        var failNext = false
    }

    private let state = Mutex(State())

    var reports: [Data] { state.withLock(\.reports) }
    var prepareCount: Int { state.withLock(\.prepareCount) }
    var closeCount: Int { state.withLock(\.closeCount) }

    func failNext() { state.withLock { $0.failNext = true } }
    func clear() { state.withLock { $0.reports.removeAll() } }

    func prepare() { state.withLock { $0.prepareCount += 1 } }

    func send(_ report: Data) throws(InputEngineError) {
        let shouldFail = state.withLock { state -> Bool in
            if state.failNext {
                state.failNext = false
                return true
            }
            state.reports.append(report)
            return false
        }
        if shouldFail { throw .eventCreationFailed("simulated keyboard port failure") }
    }

    func close() { state.withLock { $0.closeCount += 1 } }
}
