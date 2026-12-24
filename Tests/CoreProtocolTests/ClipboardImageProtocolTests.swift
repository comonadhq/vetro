import CoreProtocol
import Foundation
import Testing

@Suite("Clipboard Image Protocol")
struct ClipboardImageProtocolTests {
    private static let id = FileTransferID(UUID(uuid: (0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15)))

    @Test("Each clipboard message keeps its bytes and refuses a cut and a tail [control:clipboard-image-wire]")
    func wire() throws {
        let copy = try ClipboardRevision(generation: 3, revision: 9)
        let notice = try ControlMessage.clipboard(.notice(copy, .textTooLarge)).encode()
        #expect(notice == Data([64, 2, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 9, 1]))
        for message in try Self.messages() {
            let bytes = try ControlMessage.clipboard(message).encode()
            #expect(try ControlMessage.decode(bytes) == .clipboard(message))
            #expect(throws: ProtocolError.self) { try ControlMessage.decode(bytes.dropLast()) }
            #expect(throws: ProtocolError.self) { try ControlMessage.decode(bytes + [0]) }
        }
        for offer in try [Self.offer(copy: nil), Self.offer(copy: copy)] {
            let bytes = try BulkFrame.imageOffer(offer).encode()
            #expect(try BulkFrame.decode(bytes) == .imageOffer(offer))
            #expect(throws: ProtocolError.self) { try BulkFrame.decode(bytes.dropLast()) }
            #expect(throws: ProtocolError.self) { try BulkFrame.decode(bytes + [0]) }
        }
    }

    @Test("Only the first bytes of a PNG, a JPEG or a HEIC name an image [control:clipboard-image-start]", arguments: [
        (Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0]), ClipboardImageType.png),
        (Data([0xFF, 0xD8, 0xFF, 0xE0]), .jpeg),
        (Data([0, 0, 0, 24]) + Data("ftypheic".utf8), .heic),
        (Data([0, 0, 0, 24]) + Data("ftypisom".utf8), nil),
        (Data([0, 0, 0, 24]) + Data("ftyphei".utf8), nil),
        (Data("GIF89a".utf8), nil),
        (Data([0x4D, 0x4D, 0, 0x2A]), nil),
        (Data("%PDF-1.7".utf8), nil),
        (Data([0x89, 0x50, 0x4E]), nil),
        (Data(), nil)
    ] as [(Data, ClipboardImageType?)])
    func startNamesTheType(data: Data, type: ClipboardImageType?) {
        #expect(ClipboardImageType(startOf: data) == type)
        #expect(ClipboardImageType(startOf: (Data([1, 2]) + data).dropFirst(2)) == type)
    }

    @Test("16 MB and 50 million pixels are the largest image [control:clipboard-image-limits]")
    func limits() throws {
        let largest = ClipboardImageLimits.maxBytes
        #expect(try Self.offer(width: 10000, height: 5000, bytes: largest).size.value == largest)
        #expect(throws: ProtocolError.self) { try Self.offer(width: 10000, height: 5001) }
        #expect(throws: ProtocolError.self) { try Self.offer(bytes: largest + 1) }
        #expect(throws: ProtocolError.self) { try Self.offer(width: 0) }
        #expect(throws: ProtocolError.self) { try Self.offer(width: .max, height: .max) }
    }

    @Test("Each side sends only its own images, and both need bit 18 [control:clipboard-image-direction]")
    func direction() throws {
        let copy = try ClipboardRevision(generation: 1, revision: 1)
        let push = try BulkFrame.imageOffer(Self.offer(copy: nil))
        let hostCopy = try BulkFrame.imageOffer(Self.offer(copy: copy))
        let chunk = try BulkFrame.chunk(FileChunk(transferID: Self.id, offset: 0, bytes: Data([1])))
        let file = try BulkFrame.offer(Self.offer().fileOffer())

        #expect(try Self.accepts(push, role: .host) && !Self.accepts(hostCopy, role: .host))
        #expect(try Self.accepts(hostCopy, role: .client) && !Self.accepts(push, role: .client))
        #expect(try Self.accepts(chunk, role: .client) && !Self.accepts(file, role: .client))
        let older = ProtocolFeatureSet.v1Baseline.subtracting(.clipboardImages)
        #expect(try !Self.accepts(push, role: .host, features: older))
        #expect(try Self.accepts(file, role: .host, features: older))
        #expect(try !Self.accepts(chunk, role: .client, features: older))

        for message in try Self.messages() {
            let frame = try WireFrame(channel: .control, payload: ControlMessage.clipboard(message).encode())
            var receiver = try Self.session(message.isFromClient ? .host : .client, features: .v1Baseline)
            #expect(try receiver.handleIncomingFrame(frame) == .acceptControl(.clipboard(message)))
            var sender = try Self.session(message.isFromClient ? .client : .host, features: .v1Baseline)
            #expect(throws: ProtocolError.self) { try sender.handleIncomingFrame(frame) }
            var old = try Self.session(message.isFromClient ? .host : .client, features: older)
            #expect(throws: ProtocolError.self) { try old.handleIncomingFrame(frame) }
        }
    }

    private static func messages() throws -> [ClipboardMessage] {
        let copy = try ClipboardRevision(generation: 1, revision: 2)
        return ClipboardNotice.allCases.map { .notice(copy, $0) } + [
            .imageStatus(.credit(id, creditLimit: 5)),
            .imageStatus(.saved(id, savedName: "image.png")),
            .imageStatus(.failed(id, .tooLarge))
        ]
    }

    private static func offer(
        copy: ClipboardRevision? = nil,
        width: UInt32 = 4032,
        height: UInt32 = 3024,
        bytes: UInt64 = 4096
    ) throws -> ClipboardImageOffer {
        try ClipboardImageOffer(
            transferID: id,
            copy: copy,
            type: .heic,
            width: width,
            height: height,
            size: FileByteCount(bytes),
            digest: FileSHA256Digest(Data(repeating: 7, count: 32))
        )
    }

    private static func accepts(
        _ bulk: BulkFrame,
        role: SessionRole,
        features: ProtocolFeatureSet = .v1Baseline
    ) throws -> Bool {
        var session = try session(role, features: features)
        let frame = try WireFrame(channel: .bulk, payload: bulk.encode())
        return (try? session.handleIncomingFrame(frame)) == .acceptMedia(.acceptBulk(bulk))
    }

    private static func session(
        _ role: SessionRole,
        features: ProtocolFeatureSet
    ) throws -> SessionStateMachine {
        var session = SessionStateMachine(role: role, requiresNegotiation: true, localFeatures: features)
        try session.completeHandshake(peerID: "peer", inputEnabled: true)
        let greeting: ControlMessage = role == .host
            ? .hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true))
            : .welcome(WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true))
        _ = try session.handleIncomingFrame(WireFrame(channel: .control, payload: greeting.encode()))
        return session
    }
}
