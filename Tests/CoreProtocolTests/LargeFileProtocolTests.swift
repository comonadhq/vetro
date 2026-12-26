import Foundation
import Testing
@testable import CoreProtocol

@Suite("Large File Protocol")
struct LargeFileProtocolTests {
    private static let id = FileTransferID(UUID(uuidString: "00000000-0000-4000-8000-000000000519") ?? UUID())
    private static let session = UUID(uuidString: "00000000-0000-4000-8000-000000000520") ?? UUID()

    @Test("A file has 2 GB at most, and the missing space has its own message [control:large-file-wire]")
    func limits() throws {
        #expect(FileByteCount.maximum == 2_147_483_648)
        let largest = try BulkFrame.offer(Self.offer(FileByteCount.maximum))
        #expect(try BulkFrame.decode(largest.encode()) == largest)
        #expect(throws: ProtocolError.self) { try FileByteCount(FileByteCount.maximum + 1) }
        let end = try FileChunk(transferID: Self.id, offset: FileByteCount.maximum - 1, bytes: Data([1]))
        #expect(try BulkFrame.decode(BulkFrame.chunk(end).encode()) == .chunk(end))

        let credit = ControlMessage.fileTransfer(.credit(Self.id, creditLimit: FileByteCount.maximum))
        let missing = ControlMessage.fileTransfer(.needsSpace(Self.id, missingBytes: 3_200_000_000))
        for message in [credit, missing] {
            #expect(try ControlMessage.decode(message.encode()) == message)
        }
        #expect(throws: ProtocolError.self) {
            try ControlMessage.fileTransfer(.needsSpace(Self.id, missingBytes: 0)).encode()
        }
        var zero = try missing.encode()
        zero.replaceSubrange((zero.count - 8)..., with: Data(count: 8))
        #expect(throws: ProtocolError.self) { try ControlMessage.decode(zero) }
    }

    @Test("Without bit 19, a file keeps 100 MB, and no side sends the new message [control:large-file-bit]")
    func olderAppsKeepTheirLimit() throws {
        let older = ProtocolFeatureSet.v1Baseline.subtracting(.largeFiles)
        #expect(FileByteCount.maximum(for: older) == 100 * 1024 * 1024)
        #expect(FileByteCount.maximum(for: .v1Baseline) == FileByteCount.maximum)
        let small = try BulkFrame.offer(Self.offer(100 * 1024 * 1024))
        let large = try BulkFrame.offer(Self.offer(100 * 1024 * 1024 + 1))
        #expect(try Self.accepts(.bulk, small.encode(), role: .host, features: older))
        #expect(try !Self.accepts(.bulk, large.encode(), role: .host, features: older))
        #expect(try Self.accepts(.bulk, large.encode(), role: .host, features: .v1Baseline))

        let missing = try ControlMessage.fileTransfer(.needsSpace(Self.id, missingBytes: 1)).encode()
        let failed = try ControlMessage.fileTransfer(.failed(Self.id, .storage)).encode()
        #expect(try Self.accepts(.control, missing, role: .client, features: .v1Baseline))
        #expect(try !Self.accepts(.control, missing, role: .host, features: .v1Baseline))
        #expect(try !Self.accepts(.control, missing, role: .client, features: older))
        #expect(try Self.accepts(.control, failed, role: .client, features: older))
        for locked in [
            ControlMessage.fileTransfer(.failed(Self.id, .screenLocked)),
            .clipboardPushResult(requestID: Self.session, .screenLocked)
        ] {
            #expect(try ControlMessage.decode(locked.encode()) == locked)
            #expect(try Self.accepts(.control, locked.encode(), role: .client, features: .v1Baseline))
            #expect(try !Self.accepts(.control, locked.encode(), role: .client, features: older))
        }
    }

    @Test("For all 2 GB, 128 KB at most are on the way [control:large-file-window]")
    func windowStaysSmall() throws {
        var ledger = FileReceiveLedger()
        let authority = FileWriteAuthority.interactive(sessionID: Self.session)
        let total = FileByteCount.maximum
        guard case let .openStaging(_, .credit(_, first)) = try ledger.apply(
            .offer(Self.offer(total)),
            authority: authority
        ) else {
            Issue.record("The offer got no credit")
            return
        }
        var limit = first
        var next: UInt64 = 0
        var largest = limit
        let piece = Data(count: FileChunk.maxBytes)
        while next < total {
            let count = Int(min(UInt64(piece.count), min(limit, total) - next))
            try #require(count > 0)
            let chunk = try FileChunk(transferID: Self.id, offset: next, bytes: piece.prefix(count))
            guard case let .append(taken, grant) = ledger.apply(.chunk(chunk), authority: authority) else {
                Issue.record("The Mac refused the part at \(next)")
                return
            }
            next = taken.endOffset
            if case let .credit(_, more) = grant {
                limit = more
            }
            largest = max(largest, limit - next)
        }
        #expect(largest == FileReceiveLedger.creditWindowBytes)
        #expect(limit == total)
        guard case .verifyAndCommit = ledger.apply(.complete(Self.id), authority: authority) else {
            Issue.record("The Mac did not check the file")
            return
        }
    }

    private static func offer(_ bytes: UInt64) throws -> FileOffer {
        try FileOffer(
            transferID: id,
            name: TransferBasename("holiday.mov"),
            size: FileByteCount(bytes),
            digest: FileSHA256Digest(Data(repeating: 7, count: FileSHA256Digest.byteCount))
        )
    }

    private static func accepts(
        _ channel: ChannelKind,
        _ payload: Data,
        role: SessionRole,
        features: ProtocolFeatureSet
    ) throws -> Bool {
        var machine = SessionStateMachine(role: role, requiresNegotiation: true)
        try machine.completeHandshake(peerID: "peer", inputEnabled: true)
        let greeting: ControlMessage = role == .host
            ? .hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features))
            : .welcome(WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: features))
        _ = try machine.handleIncomingFrame(WireFrame(channel: .control, payload: greeting.encode()))
        let frame = try WireFrame(channel: channel, payload: payload)
        return (try? machine.handleIncomingFrame(frame)) != nil
    }
}
