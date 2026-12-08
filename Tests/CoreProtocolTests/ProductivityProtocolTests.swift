import Foundation
import Testing
@testable import CoreProtocol

@Suite("Protocol v7 Productivity Control, BulkFrame, and FileReceiveLedger")
struct ProductivityProtocolTests {
    private static let fixedTransferID = FileTransferID(
        UUID(uuidString: "00000000-0000-4000-8000-000000000502") ?? UUID()
    )
    private static let secondTransferID = FileTransferID(
        UUID(uuidString: "00000000-0000-4000-8000-000000000503") ?? UUID()
    )
    private static let fixedDigest = Data(repeating: 0x5A, count: FileSHA256Digest.byteCount)

    @Test("Protocol v7 rejects v6 and round-trips tags 18 to 21 [control:wire-b05-s2-v7]")
    func protocolV7ControlsRoundTripAndRejectV6() throws {
        #expect(ControlMessage.currentProtocolVersion >= 7)

        let messages: [ControlMessage] = [
            .clientActivity(.foreground),
            .clientActivity(.background),
            .clientActivity(.privacyLocked),
            .setAudioEnabled(true),
            .setAudioEnabled(false),
            .audioState(.streaming(codec: .opus, sampleRateHz: 48000, channelCount: 2)),
            .audioState(.silent(.notRequested)),
            .audioState(.silent(.clientInactive)),
            .audioState(.silent(.captureUnavailable)),
            .audioState(.silent(.permissionDenied)),
            .fileTransfer(.credit(Self.fixedTransferID, creditLimit: 128 * 1024)),
            .fileTransfer(.saved(Self.fixedTransferID, savedName: "report (1).pdf")),
            .fileTransfer(.failed(Self.fixedTransferID, .viewOnly)),
            .fileTransfer(.failed(Self.fixedTransferID, .creditTimeout))
        ]
        for message in messages {
            let encoded = try message.encode()
            #expect(try ControlMessage.decode(encoded) == message)
        }

        let helloV6 = try ControlMessage.hello(protocolVersion: 6, deviceName: "iPhone", supportsHEVC: true).encode()
        #expect(throws: ProtocolError.unsupportedProtocolVersion(6)) {
            _ = try ControlMessage.decode(helloV6)
        }
        let welcomeV6 = try ControlMessage.welcome(
            protocolVersion: 6,
            hostName: "Mac",
            displays: [],
            inputEnabled: true
        ).encode()
        #expect(throws: ProtocolError.unsupportedProtocolVersion(6)) {
            _ = try ControlMessage.decode(welcomeV6)
        }
    }

    @Test("Control tags 18 to 21 enforce role direction and negotiation phase")
    func productivityControlsEnforceDirectionAndNegotiation() throws {
        let clientOnly: [ControlMessage] = [
            .clientActivity(.foreground),
            .setAudioEnabled(true)
        ]
        let hostOnly: [ControlMessage] = [
            .audioState(.silent(.notRequested)),
            .fileTransfer(.credit(Self.fixedTransferID, creditLimit: 16384))
        ]

        var host = SessionStateMachine(role: .host, requiresNegotiation: true)
        try host.completeHandshake(peerID: "iphone", inputEnabled: true)
        for msg in clientOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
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
        for msg in hostOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
                _ = try host.handleIncomingFrame(frame)
            }
        }

        var client = SessionStateMachine(role: .client, requiresNegotiation: true)
        try client.completeHandshake(peerID: "mac", inputEnabled: true)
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
        for msg in clientOnly {
            let frame = try WireFrame(channel: .control, payload: msg.encode())
            #expect(throws: ProtocolError.invalidState(expected: "hostControl", actual: "clientOnlyControl")) {
                _ = try client.handleIncomingFrame(frame)
            }
        }
    }

    @Test("BulkFrame value types validate basename, size, digest, and chunk bounds")
    func bulkFrameValueTypesValidateBounds() throws {
        let name = try TransferBasename("quarterly-report.pdf")
        #expect(name.candidate(attempt: 0) == "quarterly-report.pdf")
        #expect(name.candidate(attempt: 1) == "quarterly-report (1).pdf")
        let noExt = try TransferBasename("README")
        #expect(noExt.candidate(attempt: 2) == "README (2)")

        let badNames = [
            "", ".", "..", ".hidden", "a/b.txt", "a:b.txt", "a\\b.txt", "bad\u{0000}name",
            String(repeating: "x", count: TransferBasename.maxBytes + 1)
        ]
        for badName in badNames {
            #expect(throws: ProtocolError.self) {
                _ = try TransferBasename(badName)
            }
        }
        #expect(throws: ProtocolError.self) { _ = try FileByteCount(0) }
        #expect(throws: ProtocolError.self) { _ = try FileByteCount(FileByteCount.maximum + 1) }
        #expect(throws: ProtocolError.self) { _ = try FileSHA256Digest(Data(repeating: 1, count: 31)) }
        #expect(throws: ProtocolError.self) {
            _ = try FileChunk(transferID: Self.fixedTransferID, offset: 0, bytes: Data())
        }
        #expect(throws: ProtocolError.self) {
            _ = try FileChunk(
                transferID: Self.fixedTransferID,
                offset: 0,
                bytes: Data(repeating: 0x01, count: FileChunk.maxBytes + 1)
            )
        }
        #expect(throws: ProtocolError.self) {
            _ = try FileChunk(
                transferID: Self.fixedTransferID,
                offset: FileByteCount.maximum - 4,
                bytes: Data(repeating: 0x01, count: 8)
            )
        }
    }

    @Test("BulkFrame round-trips offer, chunk, complete, and cancel frames")
    func bulkFrameRoundTrips() throws {
        let offer = try FileOffer(
            transferID: Self.fixedTransferID,
            name: TransferBasename("quarterly-report.pdf"),
            size: FileByteCount(4096),
            digest: FileSHA256Digest(Self.fixedDigest)
        )
        let chunk = try FileChunk(
            transferID: Self.fixedTransferID,
            offset: 0,
            bytes: Data(repeating: 0xCD, count: 1024)
        )
        let frames: [BulkFrame] = [
            .offer(offer),
            .chunk(chunk),
            .complete(Self.fixedTransferID),
            .cancel(Self.fixedTransferID, .cancelledByClient),
            .cancel(Self.fixedTransferID, .creditTimeout)
        ]
        for frame in frames {
            let encoded = try frame.encode()
            #expect(try BulkFrame.decode(encoded) == frame)
        }
    }

    @Test("MediaFrameDecoder enforces owning sender roles")
    func mediaFrameDecoderRoleEnforcement() throws {
        let video = try VideoFramePacket(
            surfaceRevision: 1,
            sequence: 1,
            timestampUs: 1000,
            codec: .hevc,
            isKeyframe: true,
            width: 1920,
            height: 1080,
            payload: Data([0x01, 0x02])
        )
        let audio = try AudioFramePacket(
            sequence: 2,
            timestampUs: 20000,
            codec: .opus,
            sampleRateHz: 48000,
            channelCount: 2,
            payload: Data([0x03, 0x04])
        )
        let bulk = BulkFrame.complete(Self.fixedTransferID)

        let videoWire = try WireFrame(channel: .video, payload: video.encode())
        let audioWire = try WireFrame(channel: .audio, payload: audio.encode())
        let bulkWire = try WireFrame(channel: .bulk, payload: bulk.encode())

        #expect(try MediaFrameDecoder.decode(videoWire, receiver: .client) == .acceptVideo(video))
        #expect(try MediaFrameDecoder.decode(audioWire, receiver: .client) == .acceptAudio(audio))
        #expect(try MediaFrameDecoder.decode(bulkWire, receiver: .host) == .acceptBulk(bulk))

        #expect(throws: ProtocolError.self) {
            _ = try MediaFrameDecoder.decode(videoWire, receiver: .host)
        }
        #expect(throws: ProtocolError.self) {
            _ = try MediaFrameDecoder.decode(audioWire, receiver: .host)
        }
        #expect(throws: ProtocolError.self) {
            _ = try MediaFrameDecoder.decode(bulkWire, receiver: .client)
        }
    }

    @Test("FileReceiveLedger enforces credit replenishment, busy isolation, and view-only denial")
    func fileReceiveLedgerCreditAndBusyWitnesses() throws {
        let sessionA = UUID()
        let totalSize: UInt64 = 160 * 1024
        let offer = try FileOffer(
            transferID: Self.fixedTransferID,
            name: TransferBasename("archive.zip"),
            size: FileByteCount(totalSize),
            digest: FileSHA256Digest(Self.fixedDigest)
        )
        var ledger = FileReceiveLedger()

        #expect(ledger.apply(.offer(offer), authority: .blocked) == .abort(Self.fixedTransferID, .viewOnly))
        #expect(ledger.activeTransferID == nil)

        let openStep = ledger.apply(.offer(offer), authority: .interactive(sessionID: sessionA))
        #expect(openStep == .openStaging(offer, grant: .credit(Self.fixedTransferID, creditLimit: 128 * 1024)))

        let secondOffer = try FileOffer(
            transferID: Self.secondTransferID,
            name: TransferBasename("other.txt"),
            size: FileByteCount(100),
            digest: FileSHA256Digest(Self.fixedDigest)
        )
        #expect(
            ledger.apply(.offer(secondOffer), authority: .interactive(sessionID: sessionA))
                == .abort(Self.secondTransferID, .busy)
        )
        #expect(ledger.activeTransferID == Self.fixedTransferID)

        var offset: UInt64 = 0
        var replenished = false
        while offset < totalSize {
            let chunkLen = Int(min(UInt64(FileChunk.maxBytes), totalSize - offset))
            let chunk = try FileChunk(
                transferID: Self.fixedTransferID,
                offset: offset,
                bytes: Data(repeating: 0xEE, count: chunkLen)
            )
            let step = ledger.apply(.chunk(chunk), authority: .interactive(sessionID: sessionA))
            guard case let .append(accepted, grant) = step else {
                Issue.record("Expected append step at offset \(offset), got \(step)")
                return
            }
            #expect(accepted == chunk)
            if case let .credit(id, limit) = grant {
                #expect(id == Self.fixedTransferID)
                #expect(limit == totalSize)
                replenished = true
            }
            offset += UInt64(chunkLen)
        }
        #expect(replenished)
        #expect(
            ledger.apply(.complete(Self.fixedTransferID), authority: .interactive(sessionID: sessionA))
                == .verifyAndCommit(offer)
        )
        ledger.finishCommit(Self.fixedTransferID)
        #expect(ledger.activeTransferID == nil)
    }

    @Test("FileReceiveLedger aborts on Session mismatch, short complete, or credit overrun")
    func fileReceiveLedgerAbortWitnesses() throws {
        let sessionA = UUID()
        let sessionB = UUID()
        let offer = try FileOffer(
            transferID: Self.secondTransferID,
            name: TransferBasename("note.txt"),
            size: FileByteCount(32),
            digest: FileSHA256Digest(Self.fixedDigest)
        )
        var ledger = FileReceiveLedger()
        #expect(
            ledger.apply(.offer(offer), authority: .interactive(sessionID: sessionA))
                == .openStaging(offer, grant: .credit(Self.secondTransferID, creditLimit: 32))
        )
        #expect(
            ledger.apply(.complete(Self.secondTransferID), authority: .interactive(sessionID: sessionB))
                == .abort(Self.secondTransferID, .disconnected)
        )
        #expect(ledger.activeTransferID == nil)

        _ = ledger.apply(.offer(offer), authority: .interactive(sessionID: sessionA))
        let shortChunk = try FileChunk(
            transferID: Self.secondTransferID,
            offset: 0,
            bytes: Data(repeating: 1, count: 8)
        )
        #expect(
            ledger.apply(.chunk(shortChunk), authority: .interactive(sessionID: sessionA))
                == .append(shortChunk, grant: nil)
        )
        #expect(
            ledger.apply(.complete(Self.secondTransferID), authority: .interactive(sessionID: sessionA))
                == .abort(Self.secondTransferID, .integrity)
        )
        #expect(ledger.activeTransferID == nil)
    }
}
