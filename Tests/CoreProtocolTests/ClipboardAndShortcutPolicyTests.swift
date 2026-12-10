import Foundation
import Testing
@testable import CoreProtocol

@Suite("Protocol v8 Clipboard, DictationChunker, and ShortcutPresets")
struct ClipboardAndShortcutPolicyTests {
    private static let fixedRequestID = UUID(uuidString: "00000000-0000-4000-8000-000000000503") ?? UUID()
    private static let secondRequestID = UUID(uuidString: "00000000-0000-4000-8000-000000000504") ?? UUID()

    @Test("Protocol v8 rejects v7 and round-trips tag 9 and tags 22 to 25 [control:wire-b05-s3-v8]")
    func protocolV8ControlsRoundTripAndRejectV7() throws {
        #expect(ControlMessage.currentProtocolVersion >= 8)

        let xcodeBundle = try FrontmostAppBundleID("com.apple.dt.Xcode")
        let messages: [(tag: UInt8, message: ControlMessage)] = [
            (9, .clipboardFromHost(generation: 1, revision: 1, text: "hello from mac")),
            (9, .clipboardFromHost(generation: 2, revision: 42, text: "")),
            (22, .setClipboardSync(enabled: true, generation: 1)),
            (22, .setClipboardSync(enabled: false, generation: 2)),
            (23, .clipboardPush(requestID: Self.fixedRequestID, text: "push from iphone")),
            (24, .clipboardPushResult(requestID: Self.fixedRequestID, .applied)),
            (24, .clipboardPushResult(requestID: Self.fixedRequestID, .viewOnly)),
            (24, .clipboardPushResult(requestID: Self.fixedRequestID, .duplicate)),
            (25, .frontmostApp(xcodeBundle)),
            (25, .frontmostApp(nil))
        ]

        for entry in messages {
            let encoded = try entry.message.encode()
            #expect(encoded.first == entry.tag)
            #expect(try ControlMessage.decode(encoded) == entry.message)
        }

        let helloV7 = try ControlMessage.hello(
            HelloPayload(protocolVersion: 7, deviceName: "iPhone", supportsHEVC: true)
        ).encode()
        #expect(throws: ProtocolError.unsupportedProtocolVersion(7)) {
            _ = try ControlMessage.decode(helloV7)
        }
        let welcomeV7 = try ControlMessage.welcome(
            WelcomePayload(
                protocolVersion: 7,
                hostName: "Mac",
                displays: [],
                inputEnabled: true
            )
        ).encode()
        #expect(throws: ProtocolError.unsupportedProtocolVersion(7)) {
            _ = try ControlMessage.decode(welcomeV7)
        }
        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.clipboardFromHost(generation: 0, revision: 1, text: "bad").encode()
        }
        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.clipboardFromHost(generation: 1, revision: 0, text: "bad").encode()
        }
        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.setClipboardSync(enabled: true, generation: 0).encode()
        }
        #expect(throws: ProtocolError.self) {
            _ = try FrontmostAppBundleID("")
        }
        #expect(throws: ProtocolError.self) {
            _ = try FrontmostAppBundleID("com.apple.Terminal\nWindow Title")
        }
        #expect(throws: ProtocolError.self) {
            _ = try FrontmostAppBundleID(String(repeating: "a", count: FrontmostAppBundleID.maxBytes + 1))
        }
    }

    @Test("Protocol v8 clipboard and frontmostApp controls enforce direction and negotiation")
    func protocolV8ControlsEnforceDirectionAndNegotiation() throws {
        let clientOnly: [ControlMessage] = [
            .setClipboardSync(enabled: true, generation: 1),
            .clipboardPush(requestID: Self.fixedRequestID, text: "clip")
        ]
        let hostOnly: [ControlMessage] = try [
            .clipboardFromHost(generation: 1, revision: 1, text: "mac"),
            .clipboardPushResult(requestID: Self.fixedRequestID, .applied),
            .frontmostApp(FrontmostAppBundleID("com.apple.Terminal"))
        ]
        try verifyDirectionAndNegotiation(
            role: .host,
            negotiationMessage: .hello(
                HelloPayload(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    deviceName: "iPhone",
                    supportsHEVC: true
                )
            ),
            allowed: clientOnly,
            forbidden: hostOnly,
            forbiddenError: .invalidState(expected: "clientControl", actual: "hostOnlyControl")
        )
        try verifyDirectionAndNegotiation(
            role: .client,
            negotiationMessage: .welcome(
                WelcomePayload(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    hostName: "Mac",
                    displays: [],
                    inputEnabled: true
                )
            ),
            allowed: hostOnly,
            forbidden: clientOnly,
            forbiddenError: .invalidState(expected: "hostControl", actual: "clientOnlyControl")
        )
    }

    private func verifyDirectionAndNegotiation(
        role: SessionRole,
        negotiationMessage: ControlMessage,
        allowed: [ControlMessage],
        forbidden: [ControlMessage],
        forbiddenError: ProtocolError
    ) throws {
        var machine = SessionStateMachine(role: role, requiresNegotiation: true)
        try machine.completeHandshake(peerID: "peer", inputEnabled: true)
        for msg in allowed {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
                _ = try machine.handleIncomingFrame(frame)
            }
        }
        _ = try machine.handleIncomingFrame(WireFrame(channel: .control, payload: negotiationMessage.encode()))
        for msg in allowed {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(try machine.handleIncomingFrame(frame) == .acceptControl(msg))
        }
        for msg in forbidden {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(throws: forbiddenError) {
                _ = try machine.handleIncomingFrame(frame)
            }
        }
    }

    @Test("DictationChunker strips breaks into UTF-8 chunks [control:dictation-chunker-utf8-no-return]")
    func dictationChunkerLawWitnesses() throws {
        let emojiSample = String(repeating: "👩‍👩‍👧‍👦 café ", count: 400)
        let input = "first line\r\nsecond\nthird\rfourth\u{2028}fifth\u{2029}\(emojiSample)"
        let chunks = DictationChunker.chunks(input, maxBytes: InputEvent.maxDictatedBytes)
        #expect(chunks.count >= 2)
        for chunk in chunks {
            #expect(!chunk.isEmpty)
            #expect(chunk.utf8.count <= InputEvent.maxDictatedBytes)
            #expect(!chunk.unicodeScalars.contains("\r"))
            #expect(!chunk.unicodeScalars.contains("\n"))
            #expect(!chunk.unicodeScalars.contains("\u{2028}"))
            #expect(!chunk.unicodeScalars.contains("\u{2029}"))
            let wire = try InputEvent.dictatedText(chunk).encode()
            #expect(try InputEvent.decode(wire) == .dictatedText(chunk))
        }
        #expect(chunks.joined() == DictationChunker.stripLineBreaks(input))
        #expect(DictationChunker.chunks("\r\n\n\r").isEmpty)
        #expect(DictationChunker.chunks("abc", maxBytes: 0).isEmpty)
    }

    @Test("Echo guard and push gate enforce clipboard policy [control:clipboard-policy-echo-and-gate]")
    func clipboardPolicyWitnesses() {
        var guardState = HostClipboardEchoGuard()
        guardState.baseline(changeCount: 10)
        #expect(guardState.shouldSend(changeCount: 10, syncEnabled: true, activity: .foreground) == false)
        #expect(guardState.shouldSend(changeCount: 11, syncEnabled: false, activity: .foreground) == false)
        #expect(guardState.shouldSend(changeCount: 11, syncEnabled: true, activity: .foreground) == true)
        #expect(guardState.shouldSend(changeCount: 11, syncEnabled: true, activity: .foreground) == false)

        guardState.recordHostWrite(changeCount: 12)
        #expect(guardState.shouldSend(changeCount: 12, syncEnabled: true, activity: .foreground) == false)

        #expect(guardState.shouldSend(changeCount: 13, syncEnabled: true, activity: .privacyLocked) == false)
        #expect(guardState.shouldSend(changeCount: 13, syncEnabled: true, activity: .foreground) == false)
        #expect(guardState.shouldSend(changeCount: 14, syncEnabled: true, activity: .foreground) == true)

        var pushGate = ClipboardPushGate()
        let sessionID = UUID()
        #expect(pushGate.decide(requestID: Self.fixedRequestID, authority: .blocked) == .viewOnly)
        #expect(
            pushGate.decide(requestID: Self.fixedRequestID, authority: .interactive(sessionID: sessionID)) == .applied
        )
        #expect(
            pushGate.decide(requestID: Self.fixedRequestID, authority: .interactive(sessionID: sessionID)) == .duplicate
        )
        #expect(
            pushGate.decide(requestID: Self.secondRequestID, authority: .interactive(sessionID: sessionID)) == .applied
        )

        let lockedPolicy = ClientClipboardPolicy(
            isClipboardSyncEnabled: true,
            isConnected: true,
            isEffectiveInputEnabled: true,
            isSceneActive: true,
            isPrivacyLocked: true
        )
        #expect(
            lockedPolicy.receiveHostClipboard(
                generation: 1,
                revision: 5,
                text: "secret",
                expectedGeneration: 1,
                lastAppliedRevision: 0
            ) == .dropPrivacyLocked
        )
        let activePolicy = ClientClipboardPolicy(
            isClipboardSyncEnabled: true,
            isConnected: true,
            isEffectiveInputEnabled: true,
            isSceneActive: true,
            isPrivacyLocked: false
        )
        #expect(
            activePolicy.receiveHostClipboard(
                generation: 1,
                revision: 5,
                text: "delayed",
                expectedGeneration: 2,
                lastAppliedRevision: 0
            ) == .dropStaleGeneration
        )
        #expect(!lockedPolicy.canReceiveHostClipboard)
        #expect(!lockedPolicy.canPushClientClipboard)
    }

    @Test("ShortcutPreset maps apps and fallback presets [control:shortcut-presets-bundle-mapping]")
    func shortcutPresetMappingAndKeystrokes() throws {
        let cases: [(String?, ShortcutPreset)] = [
            ("com.apple.Terminal", .terminal),
            ("com.googlecode.iterm2", .terminal),
            ("com.apple.dt.Xcode", .xcode),
            ("com.apple.Safari", .browser),
            ("com.google.Chrome", .browser),
            ("com.apple.finder", .finder),
            ("com.microsoft.VSCode", .codeEditor),
            ("com.todesktop.230313mzl4w4u92", .codeEditor),
            ("com.unknown.App", .universal),
            (nil, .universal)
        ]

        for (rawBundle, expected) in cases {
            let bundle = try rawBundle.map { try FrontmostAppBundleID($0) }
            #expect(ShortcutPreset.forFrontmostApp(bundle) == expected)
        }

        for preset in ShortcutPreset.allCases {
            #expect(preset.bindings.map(\.action) == preset.actions)
            #expect(!preset.bindings.isEmpty)
            for binding in preset.bindings {
                let events = binding.keyStroke.inputEvents
                #expect(events.count == 2)
                for event in events {
                    let wire = try event.encode()
                    #expect(try InputEvent.decode(wire) == event)
                }
            }
        }

        #expect(
            ShortcutPreset.xcode.keyStroke(for: .quickOpen)
                == ShortcutKeyStroke(scancode: 0x1F, modifiers: [.command, .shift])
        )
        #expect(ShortcutPreset.codeEditor.actions == [.commandPalette, .quickOpen, .find, .closeTab])
        #expect(
            ShortcutPreset.codeEditor.keyStroke(for: .quickOpen)
                == ShortcutKeyStroke(scancode: 0x23, modifiers: [.command])
        )
        #expect(
            ShortcutPreset.terminal.keyStroke(for: .interrupt)
                == ShortcutKeyStroke(scancode: 0x08, modifiers: [.control])
        )
    }
}
