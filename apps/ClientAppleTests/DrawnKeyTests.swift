import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@MainActor
@Suite("Drawn keys name their label", .serialized, .timeLimit(.minutes(1)))
struct DrawnKeyTests {
    @Test("Each drawn key with a sign has the label of the protocol [control:client-key-label-table]")
    func drawnCapsHaveTheLabelsOfTheProtocol() {
        let keys = MacKeyboardView.Layer.allCases.flatMap { layer in
            MacKeyboardView.layout(.joined, layer: layer).flatMap(\.rows).flatMap(\.self)
        }
        let caps = keys.compactMap(\.cap)
        #expect(Set(caps.map(\.scancode)).isSuperset(of: USKeyLabel.scancodes))
        for cap in caps {
            let label = USKeyLabel(scancode: cap.scancode)
            #expect((label != nil) == (cap.label.count == 1 && cap.label.unicodeScalars.allSatisfy(\.isASCII)))
            guard let label else { continue }
            let sign = cap.extraModifiers.contains(.shift) ? label.shifted : label.plain
            #expect(cap.label.lowercased() == String(sign))
            if let shifted = MacKeyboardView.KeyCap.shiftedLabels[cap.label] {
                #expect(shifted == String(label.shifted))
            }
        }
    }

    @Test("A drawn letter and a shortcut name their label, and a hardware key its position [control:client-key-label]")
    func drawnKeysNameTheirLabel() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        await phone.store.setModalPresented(false)
        await phone.store.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])
        await pressDrawnKeys(on: phone.store)
        await phone.store.handlePhysicalKeyUp(hidUsageCode: 0x04, modifiers: [])

        #expect(await events(of: phone) == [
            .key(scancode: 0x00, isDown: true, modifiers: []),
            .key(scancode: 0x00, isDown: true, modifiers: [], names: .usLabel),
            .key(scancode: 0x00, isDown: false, modifiers: [], names: .usLabel),
            .key(scancode: 0x06, isDown: true, modifiers: .command, names: .usLabel),
            .key(scancode: 0x06, isDown: false, modifiers: [], names: .usLabel),
            .key(scancode: 0x7B, isDown: true, modifiers: []),
            .key(scancode: 0x7B, isDown: false, modifiers: []),
            .key(scancode: 0x00, isDown: false, modifiers: [])
        ])
        #expect(phone.store.dispatchedHeldKeys.isEmpty)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("An older Mac gets the positions of before [control:client-key-label-older-mac]")
    func olderMacGetsPositions() async throws {
        let phone = try await makeDisplayFocusClientFixture(features: .v1Baseline.subtracting(.keyLabels))
        await phone.store.setModalPresented(false)
        await pressDrawnKeys(on: phone.store)

        #expect(await events(of: phone) == [
            .key(scancode: 0x00, isDown: true, modifiers: []),
            .key(scancode: 0x00, isDown: false, modifiers: []),
            .key(scancode: 0x06, isDown: true, modifiers: .command),
            .key(scancode: 0x06, isDown: false, modifiers: []),
            .key(scancode: 0x7B, isDown: true, modifiers: []),
            .key(scancode: 0x7B, isDown: false, modifiers: [])
        ])
        #expect(phone.store.dispatchedHeldKeys.isEmpty)
        await phone.store.disconnect(reason: "test complete")
    }

    private func pressDrawnKeys(on store: WorkspaceStore) async {
        await store.tapOnScreenKey(scancode: MacKeycodeMap.keyA)?.value
        await store.triggerShortcut(.undo)
        await store.tapOnScreenKey(scancode: MacKeycodeMap.leftArrow)?.value
    }

    private func events(of phone: DisplayFocusClientFixture) async -> [InputEvent] {
        await phone.store.sendQueueTail?.value
        return await phone.transport.sentSurfaceInputs.map(\.event)
    }
}
