import CoreProtocol
import Foundation
import Testing

@Suite("Protocol v10 Care Control Codec and State Machine Tests")
struct CareControlCodecTests {
    @Test("Protocol v10 tags 33 to 39 round-trip and reject malformed or over-cap payloads [control:wire-b14-s2-v10]")
    func careControlMessagesRoundTripAndEnforceBounds() throws {
        #expect(ControlMessage.currentProtocolVersion == 10)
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

        let helloV9 = try ControlMessage.hello(protocolVersion: 9, deviceName: "iPhone", supportsHEVC: true).encode()
        #expect(throws: ProtocolError.unsupportedProtocolVersion(9)) {
            _ = try ControlMessage.decode(helloV9)
        }
        let welcomeV9 = try ControlMessage.welcome(
            protocolVersion: 9,
            hostName: "Mac",
            displays: [],
            inputEnabled: true
        ).encode()
        #expect(throws: ProtocolError.unsupportedProtocolVersion(9)) {
            _ = try ControlMessage.decode(welcomeV9)
        }
    }

    private static func makeRoundTripCases(requestID: UUID, previewID: UUID) throws -> [(UInt8, ControlMessage)] {
        let skipped = try CareSkippedEntry(
            path: "~/Library/Caches/com.apple.Safari",
            reason: .appleOwnedPath
        )
        let cleanupPreview = try makeSampleCleanupPreview(
            requestID: requestID,
            previewID: previewID,
            skipped: skipped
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
            (36, .carePreview(.cleanup(cleanupPreview))),
            (36, .carePreview(.uninstall(uninstallPreview))),
            (37, .confirmCarePreview(requestID: requestID, previewID: previewID, kind: .cleanup)),
            (37, .confirmCarePreview(requestID: requestID, previewID: previewID, kind: .uninstall)),
            (38, .cancelCarePreview(requestID: requestID, previewID: previewID, kind: .cleanup)),
            (38, .cancelCarePreview(requestID: requestID, previewID: previewID, kind: .uninstall)),
            (39, .careActionResult(result))
        ]
    }

    private static func makeSampleCleanupPreview(
        requestID: UUID,
        previewID: UUID,
        skipped: CareSkippedEntry
    ) throws -> CleanupPreviewPayload {
        let entry = try CleanupPreviewEntry(
            path: "~/Library/Caches/com.example.tool/data.bin",
            sizeBytes: 2_097_152,
            category: .userCaches
        )
        let logEntry = try CleanupPreviewEntry(
            path: "~/Library/Logs/ExampleApp/run.log",
            sizeBytes: 131_072,
            category: .userLogs
        )
        return try CleanupPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            entries: [entry, logEntry],
            skippedEntries: [skipped],
            totalBytes: entry.sizeBytes + logEntry.sizeBytes,
            omittedEntryCount: 4,
            omittedSkippedCount: 1,
            didHitTimeLimit: true
        )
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

    @Test("A care preview over 60 KiB fails to encode and decode")
    func oversizedPreviewFailsToEncodeAndDecode() throws {
        var entries: [CleanupPreviewEntry] = []
        var totalBytes: UInt64 = 0
        let longComponent = String(repeating: "a", count: 240)
        for index in 0 ..< 260 {
            let path = "~/Library/Caches/\(longComponent)/file-\(index).cache"
            let size = UInt64(1024 + index)
            try entries.append(CleanupPreviewEntry(path: path, sizeBytes: size, category: .userCaches))
            totalBytes += size
        }
        let oversized = try CleanupPreviewPayload(
            requestID: UUID(),
            previewID: UUID(),
            entries: entries,
            skippedEntries: [],
            totalBytes: totalBytes,
            omittedEntryCount: 0,
            omittedSkippedCount: 0,
            didHitTimeLimit: false
        )
        #expect(throws: ProtocolError.valueOutOfRange("care message exceeds \(CareWireLimits.maxPayloadBytes) bytes")) {
            _ = try ControlMessage.carePreview(.cleanup(oversized)).encode()
        }

        var rawOversized = Data([36])
        rawOversized.append(Data(repeating: 0x01, count: CareWireLimits.maxPayloadBytes))
        #expect(throws: ProtocolError.valueOutOfRange("care message exceeds \(CareWireLimits.maxPayloadBytes) bytes")) {
            _ = try ControlMessage.decode(rawOversized)
        }
    }

    @Test("CleanupPreviewPayload rejects mismatched totalBytes and empty or NUL paths")
    func careValueValidationRejectsInvalidInputs() throws {
        let validEntry = try CleanupPreviewEntry(
            path: "~/Library/Caches/com.example/a.bin",
            sizeBytes: 512,
            category: .userCaches
        )
        #expect(throws: ProtocolError.self) {
            _ = try CleanupPreviewPayload(
                requestID: UUID(),
                previewID: UUID(),
                entries: [validEntry],
                skippedEntries: [],
                totalBytes: 1024,
                omittedEntryCount: 0,
                omittedSkippedCount: 0,
                didHitTimeLimit: false
            )
        }
        #expect(throws: ProtocolError.self) {
            _ = try CleanupPreviewEntry(path: "", sizeBytes: 1, category: .userCaches)
        }
        #expect(throws: ProtocolError.self) {
            _ = try CleanupPreviewEntry(path: "~/Library/Caches/bad\0name", sizeBytes: 1, category: .userCaches)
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
            .confirmCarePreview(requestID: requestID, previewID: previewID, kind: .cleanup),
            .cancelCarePreview(requestID: requestID, previewID: previewID, kind: .uninstall)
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
            payload: ControlMessage.hello(
                protocolVersion: ControlMessage.currentProtocolVersion,
                deviceName: "iPhone",
                supportsHEVC: true
            ).encode()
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
            .confirmCarePreview(requestID: requestID, previewID: previewID, kind: .cleanup),
            .cancelCarePreview(requestID: requestID, previewID: previewID, kind: .uninstall)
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
                protocolVersion: ControlMessage.currentProtocolVersion,
                hostName: "Mac",
                displays: [],
                inputEnabled: true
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
        let cleanupPreview = try CleanupPreviewPayload(
            requestID: requestID,
            previewID: previewID,
            entries: [],
            skippedEntries: [],
            totalBytes: 0,
            omittedEntryCount: 0,
            omittedSkippedCount: 0,
            didHitTimeLimit: false
        )
        let result = try CareActionResult(
            requestID: requestID,
            previewID: previewID,
            action: .cleanupCancel,
            status: .cancelled
        )
        return [
            .careAppList(appList),
            .carePreview(.cleanup(cleanupPreview)),
            .careActionResult(result)
        ]
    }
}
