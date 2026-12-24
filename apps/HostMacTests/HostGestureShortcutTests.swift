import AppKit
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import SwiftUI
import Testing
@testable import VetroHost

@Suite("Host Gesture Shortcut Warning")
@MainActor
struct HostGestureShortcutTests {
    @Test(
        "Matching macOS gesture shortcuts produce zero warnings [control:host-shortcut-warning-check]"
    )
    func matchingShortcutsShowZeroWarnings() {
        let result = HostGestureShortcutChecker.evaluate(.success(Self.matchingEntries()))
        #expect(result == .allMatching)
    }

    @Test(
        "Off and remapped shortcuts warn and name the gesture and combination [control:host-shortcut-warning-alerts]"
    )
    func disabledAndRemappedShortcutsReportExpectedWarnings() throws {
        var entries = Self.matchingEntries()
        entries[32] = RawSymbolicHotKeyEntry(isEnabled: false, virtualKeyCode: nil, modifierMask: nil)
        entries[33] = RawSymbolicHotKeyEntry(isEnabled: true, virtualKeyCode: 125, modifierMask: 0x100000)
        entries[79] = RawSymbolicHotKeyEntry(isEnabled: false, virtualKeyCode: nil, modifierMask: nil)
        entries[81] = RawSymbolicHotKeyEntry(isEnabled: true, virtualKeyCode: 124, modifierMask: 0x880000)
        entries[36] = RawSymbolicHotKeyEntry(isEnabled: true, virtualKeyCode: 111, modifierMask: 0x800000)

        let result = HostGestureShortcutChecker.evaluate(.success(entries))
        guard case let .warnings(warnings) = result else {
            Issue.record("Expected warnings, got \(result)")
            return
        }
        #expect(warnings.map(\.action) == SystemShortcutTable.gestureShortcutActions)

        let missionControl = try #require(warnings.first { $0.action == .missionControl })
        #expect(missionControl.kind == .disabled)
        #expect(missionControl.expectedShortcut == SystemShortcutTable.systemShortcut(for: .missionControl))
        #expect(missionControl.detailMessage.contains("Mission Control"))
        #expect(missionControl.detailMessage.contains("Control-Up"))

        let appExpose = try #require(warnings.first { $0.action == .appExpose })
        #expect(appExpose.kind == .remapped(actual: SystemShortcut(scancode: 125, modifiers: [.command])))
        #expect(appExpose.detailMessage.contains("Control-Down"))
        #expect(appExpose.detailMessage.contains("Command-Down"))

        let showDesktop = try #require(warnings.first { $0.action == .showDesktop })
        #expect(showDesktop.kind == .remapped(actual: SystemShortcut(scancode: 111, modifiers: [])))
        #expect(showDesktop.detailMessage.contains("F11"))
        #expect(showDesktop.detailMessage.contains("F12"))
    }

    @Test("Unreadable or empty com.apple.symbolichotkeys reports a failed check")
    func unreadableSettingsReportFailedCheck() {
        let failedRead = HostGestureShortcutChecker.evaluate(.failure(.domainUnavailable))
        if case let .failed(message) = failedRead {
            #expect(message.localizedCaseInsensitiveContains("shortcut"))
        } else {
            Issue.record("Expected failed check, got \(failedRead)")
        }

        let emptyRead = HostGestureShortcutChecker.evaluate(.success([:]))
        if case .failed = emptyRead {
        } else {
            Issue.record("Expected failed check for empty dictionary, got \(emptyRead)")
        }

        let plistDict: [String: Any] = [
            "32": ["enabled": 0],
            "33": ["enabled": 1, "value": ["parameters": [65535, 125, 0x100000], "type": "standard"]],
            "79": ["enabled": 1, "value": ["parameters": [65535, 123, 0x840000], "type": "standard"]],
            "81": ["enabled": 1, "value": ["parameters": [65535, 124, 0x840000], "type": "standard"]],
            "36": ["enabled": 1, "value": ["parameters": [65535, 103, 0x800000], "type": "standard"]]
        ]
        let parsed = HostGestureShortcutChecker.evaluate(
            HostGestureShortcutChecker.parseHotKeysDictionary(plistDict)
        )
        if case let .warnings(warnings) = parsed {
            #expect(warnings.map(\.action) == [.missionControl, .appExpose])
        } else {
            Issue.record("Expected 2 warnings from plist dictionary, got \(parsed)")
        }

        let malformedPlist: [String: Any] = [
            "32": ["enabled": 1, "value": ["parameters": [65535]]]
        ]
        let malformedResult = HostGestureShortcutChecker.evaluate(
            HostGestureShortcutChecker.parseHotKeysDictionary(malformedPlist)
        )
        if case .failed = malformedResult {
        } else {
            Issue.record("Expected failed result on malformed plist entry, got \(malformedResult)")
        }

        let unrelatedOnlyPlist: [String: Any] = [
            "64": ["enabled": 1, "value": ["parameters": [32, 49, 0x100000], "type": "standard"]]
        ]
        let unrelatedResult = HostGestureShortcutChecker.evaluate(
            HostGestureShortcutChecker.parseHotKeysDictionary(unrelatedOnlyPlist)
        )
        if case .failed = unrelatedResult {
        } else {
            Issue.record("Expected failed result when only unrelated entries exist, got \(unrelatedResult)")
        }
    }

    @Test("Missing shortcut entries report unverified warnings alongside disabled shortcuts")
    func missingShortcutEntriesReportUnverifiedAlongsideDisabledWarnings() {
        var partialEntries = Self.matchingEntries()
        partialEntries.removeValue(forKey: 36)
        let partialResult = HostGestureShortcutChecker.evaluate(.success(partialEntries))
        if case let .warnings(warnings) = partialResult {
            #expect(warnings.map(\.action) == [.showDesktop])
            #expect(warnings.first?.kind == .unverified)
            #expect(warnings.first?.detailMessage.contains("Show Desktop") == true)
            #expect(warnings.first?.detailMessage.contains("F11") == true)
        } else {
            Issue.record("Expected unverified warning when Show Desktop entry is missing, got \(partialResult)")
        }

        var mixedEntries = Self.matchingEntries()
        mixedEntries[32] = RawSymbolicHotKeyEntry(isEnabled: false, virtualKeyCode: nil, modifierMask: nil)
        mixedEntries.removeValue(forKey: 36)
        let mixedResult = HostGestureShortcutChecker.evaluate(.success(mixedEntries))
        if case let .warnings(warnings) = mixedResult {
            #expect(warnings.map(\.action) == [.missionControl, .showDesktop])
            #expect(warnings[0].kind == .disabled)
            #expect(warnings[0].detailMessage.contains("Mission Control"))
            #expect(warnings[0].detailMessage.contains("Control-Up"))
            #expect(warnings[1].kind == .unverified)
            #expect(warnings[1].detailMessage.contains("Show Desktop"))
            #expect(warnings[1].detailMessage.contains("F11"))
        } else {
            Issue.record("Expected both disabled and unverified warnings, got \(mixedResult)")
        }
    }

    @Test(
        "Opening Settings checks shortcuts and dismissed warnings reopen [control:host-shortcut-warning-reopen]"
    )
    func settingsOpenChecksShortcutsAndDismissedWarningReopens() async throws {
        var entries = Self.matchingEntries()
        entries[32] = RawSymbolicHotKeyEntry(isEnabled: false, virtualKeyCode: nil, modifierMask: nil)
        let reader = StubSymbolicHotKeyReader(result: .success(entries))
        let controller = try makeController(reader: reader)

        #expect(controller.gestureShortcutCheckResult == .unchecked)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: PermissionsPane(controller: controller))
        window.orderFront(nil)
        defer { window.orderOut(nil) }

        try await waitUntilMain {
            if case .warnings = controller.gestureShortcutCheckResult {
                return true
            }
            return false
        }
        #expect(reader.readCount() >= 1)
        #expect(controller.hasVisibleGestureShortcutAlert)

        let initialText = try visibleText(
            of: PermissionsPane(controller: controller),
            expecting: ["Mission Control", "Control-Up"]
        )
        #expect(initialText.contains("Mission Control"))
        #expect(initialText.contains("Control-Up"))

        controller.dismissGestureShortcutWarning()
        #expect(!controller.hasVisibleGestureShortcutAlert)
        #expect(controller.hasDismissedGestureShortcutAlert)

        let dismissedMenuText = try visibleText(
            of: HostMenuBarView(
                controller: controller,
                lifecycleStore: makeTestLifecycleStore(),
                settingsRoute: .constant(.remoteAccess)
            ),
            expecting: ["Show"]
        )
        #expect(dismissedMenuText.localizedCaseInsensitiveContains("Show"))

        controller.reopenGestureShortcutWarning()
        #expect(controller.hasVisibleGestureShortcutAlert)
        #expect(!controller.hasDismissedGestureShortcutAlert)

        reader.setResult(.success(Self.matchingEntries()))
        controller.recheckGestureShortcuts()
        #expect(controller.gestureShortcutCheckResult == .allMatching)
        #expect(!controller.hasVisibleGestureShortcutAlert)
        #expect(!controller.hasDismissedGestureShortcutAlert)
    }

    @Test("Starting a Session runs the shortcut check and shows read failures in the menu bar")
    func sessionStartRunsShortcutCheck() async throws {
        let reader = StubSymbolicHotKeyReader(result: .failure(.domainUnavailable))
        let controller = try makeController(reader: reader)
        let session = AuthenticatedPeerSession(
            sessionID: UUID(),
            peerID: "iphone",
            peerPublicKey: NoisePrivateKey().publicKey,
            shortAuthenticationString: "123-456",
            wasNewlyPaired: false,
            sessionState: SessionStateMachine(),
            transportKind: .localNetwork
        )
        controller.isHosting = true

        await controller.handleSessionEvent(.connected(session))

        #expect(reader.readCount() == 1)
        if case .failed = controller.gestureShortcutCheckResult {
        } else {
            Issue.record("Expected failed shortcut check on session start")
        }
        let menuText = try visibleText(
            of: HostMenuBarView(
                controller: controller,
                lifecycleStore: makeTestLifecycleStore(),
                settingsRoute: .constant(.remoteAccess)
            ),
            expecting: ["shortcut"]
        )
        #expect(menuText.localizedCaseInsensitiveContains("shortcut"))
    }

    private func makeController(reader: any SymbolicHotKeyReading) throws -> HostSessionController {
        try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            productivityServices: HostProductivityServices(gestureShortcutReader: reader)
        )
    }

    private static func matchingEntries() -> [Int: RawSymbolicHotKeyEntry] {
        [
            32: RawSymbolicHotKeyEntry(isEnabled: true, virtualKeyCode: 126, modifierMask: 0x840000),
            33: RawSymbolicHotKeyEntry(isEnabled: true, virtualKeyCode: 125, modifierMask: 0x840000),
            79: RawSymbolicHotKeyEntry(isEnabled: true, virtualKeyCode: 123, modifierMask: 0x840000),
            81: RawSymbolicHotKeyEntry(isEnabled: true, virtualKeyCode: 124, modifierMask: 0x840000),
            36: RawSymbolicHotKeyEntry(isEnabled: true, virtualKeyCode: 103, modifierMask: 0x800000)
        ]
    }
}

private final class StubSymbolicHotKeyReader: SymbolicHotKeyReading, @unchecked Sendable {
    private let lock = NSLock()
    private var currentResult: Result<[Int: RawSymbolicHotKeyEntry], SymbolicHotKeyReadError>
    private var reads = 0

    init(result: Result<[Int: RawSymbolicHotKeyEntry], SymbolicHotKeyReadError>) {
        currentResult = result
    }

    func setResult(_ result: Result<[Int: RawSymbolicHotKeyEntry], SymbolicHotKeyReadError>) {
        lock.withLock { currentResult = result }
    }

    func readCount() -> Int {
        lock.withLock { reads }
    }

    func readSymbolicHotKeys() -> Result<[Int: RawSymbolicHotKeyEntry], SymbolicHotKeyReadError> {
        lock.withLock {
            reads += 1
            return currentResult
        }
    }
}
