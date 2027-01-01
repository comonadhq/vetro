import CoreProtocol
import Foundation
import Testing

@Suite("Drawn Keys on the Wire")
struct KeyLabelProtocolTests {
    @Test("A drawn key is tag 9 with the body of tag 4 [control:key-label-wire]")
    func drawnKeyHasItsOwnTag() throws {
        #expect(ProtocolFeatureSet.keyLabels.rawValue == UInt64(1) << 50)
        #expect(ProtocolFeatureSet.v1Baseline.contains(.keyLabels))
        #expect(
            try InputEvent.key(scancode: 0x2C, isDown: true, modifiers: [.command, .shift]).encode()
                == Data([4, 0, 0x2C, 1, 0x09])
        )
        for scancode in USKeyLabel.scancodes {
            for isDown in [true, false] {
                let event = InputEvent.key(
                    scancode: scancode, isDown: isDown, modifiers: [.command, .shift], names: .usLabel
                )
                let encoded = try event.encode()
                #expect(encoded == Data([9, 0, UInt8(scancode), isDown ? 1 : 0, 0x09]))
                #expect(try InputEvent.decode(encoded) == event)
                for length in 1 ..< encoded.count {
                    #expect(throws: ProtocolError.truncatedFrame) {
                        _ = try InputEvent.decode(encoded.prefix(length))
                    }
                }
                #expect(throws: ProtocolError.trailingBytes(1)) {
                    _ = try InputEvent.decode(encoded + Data([0]))
                }
            }
        }
    }

    @Test(
        "A key with no label and an unknown modifier are refused [control:key-label-refused]",
        arguments: [
            (UInt16(0x24), UInt8(0), "key 36 has no US label"),
            (0x7E, 0, "key 126 has no US label"),
            (0x0100, 0, "key 256 has no US label"),
            (0x00, 0x20, "unknown key modifiers 32"),
            (0x00, 0x80, "unknown key modifiers 128")
        ]
    )
    func otherKeysAreRefused(scancode: UInt16, modifiers: UInt8, reason: String) {
        #expect(throws: ProtocolError.valueOutOfRange(reason)) {
            _ = try InputEvent.key(
                scancode: scancode, isDown: true, modifiers: KeyModifiers(rawValue: modifiers), names: .usLabel
            ).encode()
        }
        #expect(throws: ProtocolError.valueOutOfRange(reason)) {
            _ = try InputEvent.decode(Data([9, UInt8(scancode >> 8), UInt8(scancode & 0xFF), 1, modifiers]))
        }
    }

    @Test("Only a Mac that agreed on bit 50 gets a drawn key [control:key-label-negotiated]")
    func olderMacsGetThePosition() throws {
        let drawn = InputEvent.key(scancode: 0x06, isDown: true, modifiers: .command, names: .usLabel)
        let position = InputEvent.key(scancode: 0x06, isDown: true, modifiers: .command)
        #expect(drawn.written(for: .v1Baseline) == drawn)
        for features in [nil, .v1Baseline.subtracting(.keyLabels)] as [ProtocolFeatureSet?] {
            #expect(drawn.written(for: features) == position)
            #expect(position.written(for: features) == position)
        }

        let input = try SurfaceInput(surfaceRevision: 1, event: drawn)
        let frame = try WireFrame(channel: .input, payload: input.encode())
        var current = try host(clientFeatures: .v1Baseline)
        #expect(try current.handleIncomingFrame(frame) == .acceptInput(input))
        var older = try host(clientFeatures: .v1Baseline.subtracting(.keyLabels))
        #expect(throws: ProtocolError.invalidState(expected: "inputFeature", actual: "featureNotNegotiated")) {
            _ = try older.handleIncomingFrame(frame)
        }
    }

    @Test("A shortcut with a sign is a drawn key, and an arrow keeps its position [control:shortcut-key-label]")
    func shortcutsNameTheirLabel() {
        for preset in ShortcutPreset.allCases {
            for binding in preset.bindings {
                let key = binding.keyStroke
                #expect(key.inputEvents == [
                    .key(scancode: key.scancode, isDown: true, modifiers: key.modifiers, names: .usLabel),
                    .key(scancode: key.scancode, isDown: false, modifiers: [], names: .usLabel)
                ])
            }
        }
        #expect(ShortcutKeyStroke(scancode: 0x7E, modifiers: .command).inputEvents == [
            .key(scancode: 0x7E, isDown: true, modifiers: .command),
            .key(scancode: 0x7E, isDown: false, modifiers: [])
        ])
    }

    private func host(clientFeatures: ProtocolFeatureSet) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: .host, requiresNegotiation: true, localFeatures: .v1Baseline)
        try machine.completeHandshake(peerID: "iphone", inputEnabled: true)
        _ = try machine.handleIncomingFrame(WireFrame(channel: .control, payload: ControlMessage.hello(
            HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: clientFeatures)
        ).encode()))
        return machine
    }
}
