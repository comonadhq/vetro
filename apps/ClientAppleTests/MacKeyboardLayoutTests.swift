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
        let arrangement: MacKeyboardView.Arrangement
        let layer: MacKeyboardView.Layer

        var keys: [MacKeyboardView.Key] {
            MacKeyboardView.layout(arrangement, layer: layer).flatMap(\.rows).flatMap(\.self)
        }

        var caps: [MacKeyboardView.KeyCap] {
            keys.compactMap(\.cap)
        }
    }

    private static let hardwareUsageByLabel: [String: UInt16] = {
        var usages: [String: UInt16] = [
            "0": 0x27, "-": 0x2D, "=": 0x2E, "[": 0x2F, "]": 0x30, "\\": 0x31, ";": 0x33, "'": 0x34,
            "`": 0x35, ",": 0x36, ".": 0x37, "/": 0x38, "Esc": 0x29, "⏎": 0x28, "⌫": 0x2A, "⇥": 0x2B,
            "Space": 0x2C, "→": 0x4F, "←": 0x50, "↓": 0x51, "↑": 0x52, "↖": 0x4A, "⇞": 0x4B, "⌦": 0x4C,
            "↘": 0x4D, "⇟": 0x4E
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
        MacKeyboardView.Arrangement.allCases.flatMap { arrangement in
            MacKeyboardView.Layer.allCases.map { layer in
                NamedLayout(name: "\(arrangement), \(layer)", arrangement: arrangement, layer: layer)
            }
        }
    }

    @Test("Only the two Space keys of the halves send the same key [control:keyboard-unique-keycodes]")
    func keysOnEachLayerSendDistinctKeys() {
        for layout in Self.everyLayout {
            let ids = layout.keys.map(\.id)
            #expect(Set(ids).count == ids.count, "\(layout.name)")
            let spaces = layout.caps.filter { $0.label == "Space" }
            #expect(spaces.count == (layout.arrangement == .halves ? 2 : 1), "\(layout.name)")
            let labels = layout.caps.map(\.label).filter { $0 != "Space" }
            #expect(Set(labels).count == labels.count, "\(layout.name)")
        }
    }

    @Test("The arrows move the cursor, and with fn they move by page [control:keyboard-arrow-keycodes]")
    func arrowKeysSendMacKeycodes() {
        for layout in Self.everyLayout {
            let expected: [String: UInt16] = layout.layer == .base
                ? ["←": 0x7B, "→": 0x7C, "↓": 0x7D, "↑": 0x7E]
                : ["↖": 0x73, "↘": 0x77, "⇟": 0x79, "⇞": 0x74]
            let sent = layout.caps.filter { expected[$0.label] != nil }.map { ($0.label, $0.scancode) }
            #expect(Dictionary(uniqueKeysWithValues: sent) == expected, "\(layout.name)")
        }
    }

    @Test("Each key sends the keycode of a hardware keyboard, and each character has a key")
    func characterKeysMatchHardwareKeyboardKeycodes() throws {
        for arrangement in MacKeyboardView.Arrangement.allCases {
            var reachable: Set<String> = []
            for layout in Self.everyLayout where layout.arrangement == arrangement {
                for cap in layout.caps {
                    reachable.insert(cap.label)
                    let base = Self.shiftedBaseByLabel[cap.label] ?? cap.label
                    let usage = try #require(Self.hardwareUsageByLabel[base], "\(cap.label) has no hardware key")
                    #expect(cap.scancode == MacKeycodeMap.macVirtualKey(forHIDUsage: usage), "\(cap.label)")
                    #expect(cap.extraModifiers == (base == cap.label ? [] : [.shift]), "\(cap.label)")
                    if let shifted = MacKeyboardView.KeyCap.shiftedLabels[cap.label] {
                        reachable.insert(shifted)
                        #expect(Self.shiftedBaseByLabel[shifted] == cap.label)
                    }
                }
            }
            let missing = Set(Self.hardwareUsageByLabel.keys).union(Self.shiftedBaseByLabel.keys).subtracting(reachable)
            #expect(missing.isEmpty, "\(arrangement) has no \(missing)")
        }
    }

    @Test(
        "Letters, digits, comma and period need no second layer, and fn holds every action [control:keyboard-fn-layer]"
    )
    func baseLayerIsForWritingAndFunctionLayerForTheRest() {
        for arrangement in MacKeyboardView.Arrangement.allCases {
            let keys = { (layer: MacKeyboardView.Layer) in
                MacKeyboardView.layout(arrangement, layer: layer).flatMap(\.rows).flatMap(\.self)
            }
            let base = Set(keys(.base).compactMap(\.cap?.label))
            #expect(base.isSuperset(of: "ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890,.".map(String.init)))
            #expect(keys(.base).contains { $0.role == .dictation })
            let function = keys(.function)
            #expect(Set(function.compactMap(\.systemAction)) == [
                .spotlight, .missionControl, .spaceLeft, .spaceRight, .appSwitcher, .brightnessDown, .brightnessUp,
                .mediaPrevious, .mediaPlayPause, .mediaNext, .volumeMute, .volumeDown, .volumeUp
            ])
            #expect(Set(function.compactMap(\.cap?.label)).isSuperset(of: (1 ... 12).map { "F\($0)" }))
            for layer in MacKeyboardView.Layer.allCases {
                #expect(Set(keys(layer).compactMap(\.modifier?.rawValue)) == [1, 2, 4, 8])
            }
        }
    }

    @Test("Command is on the right half, so one thumb holds it and the other presses Tab or C")
    func commandIsOppositeToTheShortcutLetters() {
        let halves = MacKeyboardView.layout(.halves, layer: .base).map { $0.rows.flatMap(\.self) }
        #expect(halves[1].contains { $0.modifier == .command })
        #expect(!halves[0].contains { $0.modifier == .command })
        let left = Set(halves[0].compactMap(\.cap?.label))
        #expect(left.isSuperset(of: ["⇥", "C", "V", "X", "Z", "A", "S", "W", "Q", "F", "T"]))
    }

    @Test("Shift shows the second mark of each key")
    func shiftShowsTheSecondMark() {
        let shown = MacKeyboardView.layout(.halves, layer: .base)
            .flatMap(\.rows).flatMap(\.self)
            .filter { $0.cap.map { ["1", "/", "'", "Q"].contains($0.label) } == true }
            .map { MacKeyboardKeyFace(role: $0.role, isShifted: true).text }
        #expect(Set(shown) == ["!", "?", "\"", "Q"])
    }

    @Test(
        "Each row fills its panel, no key overlaps, and a touch in a gap finds a key [control:keyboard-nearest-key]",
        arguments: [
            KeyboardPlacement(
                arrangement: .block,
                panels: [CGRect(x: 0, y: 514, width: 402, height: 360)],
                bottomInset: 34
            ),
            KeyboardPlacement(
                arrangement: .joined,
                panels: [CGRect(x: 0, y: 898, width: 834, height: 312)],
                bottomInset: 20
            ),
            KeyboardPlacement(
                arrangement: .halves,
                panels: [
                    CGRect(x: 62, y: 179, width: 270, height: 202),
                    CGRect(x: 542, y: 179, width: 270, height: 202)
                ]
            )
        ]
    )
    func planPlacesEachKey(placement: KeyboardPlacement) throws {
        let plan = KeyboardPlan(placement: placement, layer: .base, toolbar: .default)
        let frames = plan.keys.map(\.frame)
        for (index, frame) in frames.enumerated() {
            #expect(plan.panels.contains { $0.contains(frame) })
            #expect(frame.width >= 35)
            #expect(frame.height >= 34)
            #expect(!frames[(index + 1)...].contains { $0.intersects(frame) })
        }
        let q = try #require(plan.keys.first { $0.id == "q" })
        let w = try #require(plan.keys.first { $0.id == "w" })
        #expect(plan.key(at: CGPoint(x: q.frame.maxX + 1, y: q.frame.midY)) == q.key)
        #expect(plan.key(at: CGPoint(x: w.frame.minX - 1, y: q.frame.midY)) == w.key)
        #expect(plan.key(at: CGPoint(x: q.frame.midX, y: q.frame.minY - 200)) == nil)
    }

    @Test("The iPhone keyboard keeps the measured key size of the design")
    func blockKeySize() throws {
        let plan = KeyboardPlan(
            placement: KeyboardPlacement(
                arrangement: .block,
                panels: [CGRect(x: 0, y: 514, width: 402, height: 360)],
                bottomInset: 34
            ),
            layer: .base,
            toolbar: .default
        )
        let a = try #require(plan.keys.first { $0.id == "a" }).frame
        let space = try #require(plan.keys.first { $0.id == "space" }).frame
        #expect(abs(a.width - 35.8) < 0.01)
        #expect(a.height == 48)
        #expect(514 + a.midY == 651)
        #expect(space.width > 115)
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

        await store.triggerSystemAction(.mediaPlayPause)?.value
        await store.triggerSystemAction(.brightnessUp)?.value
        await store.triggerSystemAction(.volumeDown)?.value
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
        await store.triggerSystemAction(.volumeUp)?.value
        #expect(await transport.sentInputEvents == sent)
        await store.disconnect(reason: "test complete")
    }
}
