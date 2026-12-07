import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("Mac Keyboard Layout")
struct MacKeyboardLayoutTests {
    private struct NamedLayout {
        let name: String
        let page: MacKeyboardView.Page
        let rows: [MacKeyboardView.Row]

        var keys: [MacKeyboardView.Key] {
            rows.flatMap(\.keys)
        }

        var caps: [MacKeyboardView.KeyCap] {
            keys.compactMap(\.cap)
        }
    }

    private static let hardwareUsageByLabel: [String: UInt16] = {
        var usages: [String: UInt16] = [
            "0": 0x27, "-": 0x2D, "=": 0x2E, "[": 0x2F, "]": 0x30, "\\": 0x31, ";": 0x33, "'": 0x34,
            "`": 0x35, ",": 0x36, ".": 0x37, "/": 0x38, "Esc": 0x29, "⏎": 0x28, "⌫": 0x2A, "⇥": 0x2B,
            "Space": 0x2C, "→": 0x4F, "←": 0x50, "↓": 0x51, "↑": 0x52
        ]
        for (offset, letter) in "ABCDEFGHIJKLMNOPQRSTUVWXYZ".enumerated() {
            usages[String(letter)] = 0x04 + UInt16(offset)
        }
        for digit in 1 ... 9 {
            usages[String(digit)] = 0x1D + UInt16(digit)
        }
        for number in 1 ... 12 {
            usages["F\(number)"] = 0x39 + UInt16(number)
        }
        return usages
    }()

    private static let shiftedBaseByLabel: [String: String] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
        "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "~": "`", "<": ",", ">": ".",
        "?": "/"
    ]

    private static var everyLayout: [NamedLayout] {
        MacKeyboardView.Page.allCases.flatMap { page in
            MacKeyboardView.FunctionRow.allCases.flatMap { functionRow in
                MacKeyboardView.WidthClass.allCases.map { width in
                    NamedLayout(
                        name: "\(page) page, \(functionRow) row, \(width) width",
                        page: page,
                        rows: MacKeyboardView.layout(page: page, functionRow: functionRow, width: width)
                    )
                }
            }
        }
    }

    @Test(
        "No two keys on a page share a keycode, outside the paired modifiers [control:keyboard-unique-keycodes]"
    )
    func keysOnEachPageSendDistinctKeycodes() {
        for layout in Self.everyLayout {
            let sharedKeycodes = Dictionary(grouping: layout.caps, by: \.scancode).filter { $0.value.count > 1 }
            #expect(sharedKeycodes.isEmpty, "\(layout.name) shares \(sharedKeycodes.values.map { $0.map(\.label) })")

            let modifierKeys = layout.keys.compactMap(\.modifierKey)
            let repeatedModifierSides = Dictionary(grouping: modifierKeys) { "\($0.modifier.rawValue)-\($0.side)" }
                .filter { $0.value.count > 1 }
            #expect(repeatedModifierSides.isEmpty, "\(layout.name) repeats a modifier on one side")

            let systemActions = layout.keys.compactMap(\.systemAction)
            #expect(Set(systemActions).count == systemActions.count, "\(layout.name) repeats a system action")

            if layout.page == .letters {
                let labels = Set(layout.caps.map(\.label))
                #expect(
                    labels.isSuperset(of: "ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890".map(String.init)),
                    "\(layout.name)"
                )
            }
        }
    }

    @Test("The four arrow keys send 0x7B to 0x7E on each page and width [control:keyboard-arrow-keycodes]")
    func arrowKeysSendMacArrowKeycodes() {
        for layout in Self.everyLayout {
            let arrows = layout.caps.filter { ["←", "→", "↓", "↑"].contains($0.label) }
            let keycodes = Dictionary(uniqueKeysWithValues: arrows.map { ($0.label, $0.scancode) })
            #expect(keycodes == ["←": 0x7B, "→": 0x7C, "↓": 0x7D, "↑": 0x7E], "\(layout.name)")
            #expect(arrows.allSatisfy { $0.extraModifiers.isEmpty }, "\(layout.name)")
        }
    }

    @Test("Each character key sends the keycode that a hardware keyboard sends for the same character")
    func characterKeysMatchHardwareKeyboardKeycodes() throws {
        var coveredLabels: Set<String> = []
        for layout in Self.everyLayout {
            for cap in layout.caps {
                coveredLabels.insert(cap.label)
                if let usage = Self.hardwareUsageByLabel[cap.label] {
                    #expect(cap.scancode == MacKeycodeMap.macVirtualKey(forHIDUsage: usage), "\(cap.label)")
                    #expect(cap.extraModifiers.isEmpty, "\(cap.label)")
                } else {
                    let base = try #require(Self.shiftedBaseByLabel[cap.label], "\(cap.label) has no hardware key")
                    let usage = try #require(Self.hardwareUsageByLabel[base])
                    #expect(cap.scancode == MacKeycodeMap.macVirtualKey(forHIDUsage: usage), "\(cap.label)")
                    #expect(cap.extraModifiers == [.shift], "\(cap.label)")
                }
            }
        }
        let expectedLabels = Set(Self.hardwareUsageByLabel.keys).union(Self.shiftedBaseByLabel.keys)
        #expect(
            expectedLabels.subtracting(coveredLabels).isEmpty,
            "missing \(expectedLabels.subtracting(coveredLabels))"
        )
    }

    @Test("After a page change, a latched Shift and Command reach the next key, also an arrow on a symbol page")
    func pageChangeKeepsTheLatchedShiftForAnArrow() throws {
        struct PageCase {
            let page: MacKeyboardView.Page
            let label: String
            let sent: KeyModifiers
        }
        let cases = [
            PageCase(page: .symbols, label: "→", sent: [.shift, .command]),
            PageCase(page: .shiftedSymbols, label: "→", sent: [.shift, .command]),
            PageCase(page: .letters, label: "A", sent: [.shift, .command])
        ]
        for width in MacKeyboardView.WidthClass.allCases {
            for pageCase in cases {
                var forwarder = PhysicalKeyboardForwarder()
                forwarder.toggleOnScreenModifier(.shift)
                forwarder.toggleOnScreenModifier(.command)
                forwarder.limitOnScreenModifiers(
                    to: MacKeyboardView.shownModifiers(page: pageCase.page, functionRow: .systemActions, width: width)
                )
                let rows = MacKeyboardView.layout(page: pageCase.page, functionRow: .systemActions, width: width)
                let cap = try #require(rows.flatMap(\.keys).compactMap(\.cap).first { $0.label == pageCase.label })
                let events = forwarder.tapOnScreenKey(scancode: cap.scancode, extraModifiers: cap.extraModifiers)
                #expect(
                    events.first == .key(scancode: cap.scancode, isDown: true, modifiers: pageCase.sent),
                    "\(pageCase.label) on the \(pageCase.page) page, \(width) width"
                )
            }
        }
    }

    @Test(
        "Function row cycles system actions, media controls, and F1 to F12 [control:keyboard-media-row-layout]"
    )
    func functionRowSwitchesBetweenSystemActionsAndFunctionKeys() throws {
        #expect(MacKeyboardView.FunctionRow.allCases == [.systemActions, .mediaControls, .functionKeys])
        #expect(MacKeyboardView.FunctionRow.systemActions.toggled == .mediaControls)
        #expect(MacKeyboardView.FunctionRow.mediaControls.toggled == .functionKeys)
        #expect(MacKeyboardView.FunctionRow.functionKeys.toggled == .systemActions)

        for width in MacKeyboardView.WidthClass.allCases {
            let systemRow = try #require(
                MacKeyboardView.layout(page: .letters, functionRow: .systemActions, width: width).first
            )
            #expect(systemRow.keys.first?.role == .functionRowToggle)
            #expect(systemRow.keys.compactMap(\.cap).map(\.label) == ["Esc"])
            #expect(
                systemRow.keys.compactMap(\.systemAction)
                    == [.spotlight, .missionControl, .spaceLeft, .spaceRight, .appSwitcher]
            )

            let mediaRow = try #require(
                MacKeyboardView.layout(page: .letters, functionRow: .mediaControls, width: width).first
            )
            #expect(mediaRow.keys.first?.role == .functionRowToggle)
            #expect(mediaRow.keys.compactMap(\.cap).map(\.label) == ["Esc"])
            #expect(
                mediaRow.keys.compactMap(\.systemAction)
                    == [
                        .brightnessDown,
                        .brightnessUp,
                        .mediaPrevious,
                        .mediaPlayPause,
                        .mediaNext,
                        .volumeMute,
                        .volumeDown,
                        .volumeUp
                    ]
            )

            let functionKeyRow = try #require(
                MacKeyboardView.layout(page: .letters, functionRow: .functionKeys, width: width).first
            )
            #expect(functionKeyRow.keys.first?.role == .functionRowToggle)
            #expect(functionKeyRow.keys.compactMap(\.cap).map(\.label) == ["Esc"] + (1 ... 12).map { "F\($0)" })
            #expect(functionKeyRow.keys.compactMap(\.systemAction).isEmpty)
        }
    }

    @MainActor
    @Test("Media controls row fits 320 pt portrait width with non-overlapping key frames")
    func mediaControlsRowFitsNarrowPortraitWidth() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            enableBonjour: false
        )
        let suiteName = "vetro.test.keyboard.media.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(MacKeyboardView.FunctionRow.mediaControls.rawValue, forKey: MacKeyboardView.functionRowStorageKey)

        let mediaNames = [
            "Brightness Down", "Brightness Up",
            "Previous Track", "Play or Pause", "Next Track",
            "Mute", "Volume Down", "Volume Up"
        ]
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 320)) { window in
            var observedFrames: [String: CGRect] = [:]
            let measured = MacKeyboardView(store: store)
                .defaultAppStorage(defaults)
                .onPreferenceChange(MacKeyboardKeyFramesKey.self) { frames in
                    observedFrames = frames
                }
            let host = UIHostingController(rootView: measured)
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()

            let deadline = ContinuousClock.now + .seconds(2)
            while !mediaNames.allSatisfy({ observedFrames[$0] != nil }), ContinuousClock.now < deadline {
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(10))
            }

            let mediaFrames = try mediaNames.map { name -> CGRect in
                let frame = try #require(observedFrames[name], "Missing frame for \(name)")
                #expect(frame.width >= 22)
                #expect(frame.height >= 24)
                #expect(frame.minX >= -1)
                #expect(frame.maxX <= 321)
                return frame
            }
            for pair in zip(mediaFrames, mediaFrames.dropFirst()) {
                #expect(pair.0.maxX <= pair.1.minX + 0.5)
            }
        }
    }

    @MainActor
    @Test("Media, brightness, and volume actions forward over an active session and stop when view-only")
    func mediaActionsForwardOverActiveSessionAndStopWhenViewOnly() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let transport = GatedOrderTransport(pauseFirstInput: false)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport }
        )
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()
        try await store.connect(to: host)

        let deadline = ContinuousClock.now + .seconds(2)
        while store.readyInputSurfaceRevision == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.readyInputSurfaceRevision != nil)

        await store.triggerSystemAction(.mediaPlayPause)
        await store.triggerSystemAction(.brightnessUp)
        await store.triggerSystemAction(.volumeDown)
        let sent = await transport.sentInputEvents
        #expect(
            sent == [
                .systemAction(.mediaPlayPause),
                .systemAction(.brightnessUp),
                .systemAction(.volumeDown)
            ]
        )

        let display = DisplayDescriptor(id: 1, name: "Main", width: 1920, height: 1080, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: false)
        await store.triggerSystemAction(.volumeUp)
        #expect(await transport.sentInputEvents == sent)
        await store.disconnect(reason: "test complete")
    }
}
