import CoreProtocol
import Foundation
import Testing

@Suite("Protocol v10 Care Control Codec and State Machine Tests")
struct CareControlCodecTests {
    @Test("Protocol v10 tags 33 to 39 round-trip and reject malformed or over-cap payloads [control:wire-b14-s2-v10]")
    func careControlMessagesRoundTripAndEnforceBounds() throws {
        let cases = try Self.makeRoundTripCases(requestID: UUID(), previewID: UUID())

        for (expectedTag, message) in cases {
            let encoded = try message.encode()
            #expect(encoded.first == expectedTag)
            #expect(encoded.count <= CareWireLimits.maxPayloadBytes)
            #expect(try ControlMessage.decode(encoded) == message)

            #expect(throws: ProtocolError.self) {
                _ = try ControlMessage.decode(Data(encoded.dropLast()))
            }

            var withTrailing = encoded
            withTrailing.append(0x00)
            #expect(throws: ProtocolError.self) {
                _ = try ControlMessage.decode(withTrailing)
            }
        }
    }

    private static func makeRoundTripCases(requestID: UUID, previewID: UUID) throws -> [(UInt8, ControlMessage)] {
        let skipped = try CareSkippedEntry(
            path: "~/Library/Caches/com.apple.Safari",
            reason: .appleOwnedPath
        )
        let uninstallPreview = try UninstallPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            appName: "Sketch",
            bundleID: "com.bohemiancoding.sketch3",
            bundlePath: "/Applications/Sketch.app",
            bundleSizeBytes: 185_000_000,
            preservedData: [.documents, .containers, .caches]
        )
        let appList = try makeSampleAppList(requestID: requestID)
        let result = try CareActionResult(
            requestID: requestID,
            previewID: previewID,
            action: .cleanupConfirm,
            status: .partial,
            removedCount: 2,
            freedBytes: 2_228_224,
            skippedEntries: [skipped],
            omittedSkippedCount: 1
        )
        return [
            (33, .listCareApps(requestID: requestID)),
            (34, .careAppList(appList)),
            (35, .requestCarePreview(requestID: requestID, target: .cleanup)),
            (35, .requestCarePreview(requestID: requestID, target: .uninstall(bundlePath: "/Applications/Sketch.app"))),
            (36, .carePreview(uninstallPreview)),
            (37, .confirmCarePreview(requestID: requestID, previewID: previewID)),
            (38, .cancelCarePreview(requestID: requestID, previewID: previewID)),
            (39, .careActionResult(result))
        ]
    }

    private static func makeSampleAppList(requestID: UUID) throws -> CareAppList {
        try CareAppList(
            requestID: requestID,
            apps: [
                InstalledAppDescriptor(
                    name: "Sketch",
                    bundleID: "com.bohemiancoding.sketch3",
                    bundlePath: "/Applications/Sketch.app",
                    sizeBytes: 185_000_000,
                    denialReason: nil
                ),
                InstalledAppDescriptor(
                    name: "Safari",
                    bundleID: "com.apple.Safari",
                    bundlePath: "/System/Applications/Safari.app",
                    sizeBytes: 42_000_000,
                    denialReason: .systemProtected
                )
            ],
            omittedAppCount: 2,
            didHitTimeLimit: false
        )
    }

    @Test("A care message over 60 KiB fails to encode and decode")
    func oversizedMessageFailsToEncodeAndDecode() throws {
        let longName = String(repeating: "a", count: 240)
        let apps = try (0 ..< 260).map { index in
            try InstalledAppDescriptor(
                name: "App \(index)",
                bundleID: nil,
                bundlePath: "/Applications/\(longName)/\(index).app",
                sizeBytes: 1024,
                denialReason: nil
            )
        }
        let oversized = try CareAppList(requestID: UUID(), apps: apps, omittedAppCount: 0, didHitTimeLimit: false)
        #expect(throws: ProtocolError.valueOutOfRange("care message exceeds \(CareWireLimits.maxPayloadBytes) bytes")) {
            _ = try ControlMessage.careAppList(oversized).encode()
        }

        var rawOversized = Data([36])
        rawOversized.append(Data(repeating: 0x01, count: CareWireLimits.maxPayloadBytes))
        #expect(throws: ProtocolError.valueOutOfRange("care message exceeds \(CareWireLimits.maxPayloadBytes) bytes")) {
            _ = try ControlMessage.decode(rawOversized)
        }
    }

    @Test("A preview, a confirmation and a cancel of the old cleanup list do not decode")
    func oldCleanupKindDoesNotDecode() throws {
        let messages: [ControlMessage] = [
            .confirmCarePreview(requestID: UUID(), previewID: UUID()),
            .cancelCarePreview(requestID: UUID(), previewID: UUID())
        ]
        for message in messages {
            var bytes = try message.encode()
            #expect(bytes.popLast() == 2)
            bytes.append(1)
            #expect(throws: ProtocolError.valueOutOfRange("unknown care preview kind 1")) {
                _ = try ControlMessage.decode(bytes)
            }
        }
        #expect(throws: ProtocolError.valueOutOfRange("unknown care preview kind 1")) {
            _ = try ControlMessage.decode(Data([36, 1]))
        }
    }

    @Test("A care value rejects an empty path, a path with NUL and an empty list of kept data")
    func careValueValidationRejectsInvalidInputs() {
        #expect(throws: ProtocolError.self) {
            _ = try CareSkippedEntry(path: "", reason: .symlink)
        }
        #expect(throws: ProtocolError.self) {
            _ = try CareSkippedEntry(path: "~/Library/Caches/bad\0name", reason: .symlink)
        }
        #expect(throws: ProtocolError.self) {
            _ = try UninstallPreviewPayload(
                requestID: UUID(),
                previewID: UUID(),
                appName: "Demo",
                bundleID: nil,
                bundlePath: "/Applications/Demo.app",
                bundleSizeBytes: 10,
                preservedData: []
            )
        }
        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.requestCarePreview(requestID: UUID(), target: .uninstall(bundlePath: "")).encode()
        }
    }

    @Test("Host SessionStateMachine enforces direction and negotiation for tags 33 to 39")
    func hostCareDirectionAndNegotiationGating() throws {
        let requestID = UUID()
        let previewID = UUID()
        let clientOnly: [ControlMessage] = [
            .listCareApps(requestID: requestID),
            .requestCarePreview(requestID: requestID, target: .cleanup),
            .requestCarePreview(requestID: requestID, target: .uninstall(bundlePath: "/Applications/Demo.app")),
            .confirmCarePreview(requestID: requestID, previewID: previewID),
            .cancelCarePreview(requestID: requestID, previewID: previewID)
        ]
        let hostOnly = try Self.sampleHostOnlyMessages(requestID: requestID, previewID: previewID)

        var host = SessionStateMachine(role: .host, requiresNegotiation: true)
        try host.completeHandshake(peerID: "iphone", inputEnabled: true)
        for msg in clientOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
                _ = try host.handleIncomingFrame(frame)
            }
        }
        for msg in hostOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
                _ = try host.handleIncomingFrame(frame)
            }
        }
        let hello = try WireFrame(
            channel: .control,
            payload: ControlMessage.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true)).encode()
        )
        _ = try host.handleIncomingFrame(hello)
        for msg in clientOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(try host.handleIncomingFrame(frame) == .acceptControl(msg))
        }
    }

    @Test("Client SessionStateMachine enforces direction and negotiation for tags 33 to 39")
    func clientCareDirectionAndNegotiationGating() throws {
        let requestID = UUID()
        let previewID = UUID()
        let clientOnly: [ControlMessage] = [
            .listCareApps(requestID: requestID),
            .requestCarePreview(requestID: requestID, target: .cleanup),
            .confirmCarePreview(requestID: requestID, previewID: previewID),
            .cancelCarePreview(requestID: requestID, previewID: previewID)
        ]
        let hostOnly = try Self.sampleHostOnlyMessages(requestID: requestID, previewID: previewID)

        var client = SessionStateMachine(role: .client, requiresNegotiation: true)
        try client.completeHandshake(peerID: "mac", inputEnabled: true)
        for msg in hostOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
                _ = try client.handleIncomingFrame(frame)
            }
        }
        for msg in clientOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(throws: ProtocolError.invalidState(expected: "hostControl", actual: "clientOnlyControl")) {
                _ = try client.handleIncomingFrame(frame)
            }
        }
        let welcome = try WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(
                WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true)
            ).encode()
        )
        _ = try client.handleIncomingFrame(welcome)
        for msg in hostOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(try client.handleIncomingFrame(frame) == .acceptControl(msg))
        }
    }

    private static func sampleHostOnlyMessages(requestID: UUID, previewID: UUID) throws -> [ControlMessage] {
        let appList = try CareAppList(requestID: requestID, apps: [], omittedAppCount: 0, didHitTimeLimit: false)
        let uninstallPreview = try UninstallPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            appName: "Demo",
            bundleID: nil,
            bundlePath: "/Applications/Demo.app",
            bundleSizeBytes: 10,
            preservedData: [.documents]
        )
        let result = try CareActionResult(
            requestID: requestID,
            previewID: previewID,
            action: .cleanupCancel,
            status: .cancelled
        )
        return [
            .careAppList(appList),
            .carePreview(uninstallPreview),
            .careActionResult(result)
        ]
    }
}
