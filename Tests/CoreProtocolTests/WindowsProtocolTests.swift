import CoreProtocol
import Foundation
import Testing

@Suite("Windows Protocol")
struct WindowsProtocolTests {
    private static let requestID = UUID(uuid: (0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15))

    @Test("Each window message keeps its bytes and refuses a cut and a tail [control:windows-wire]")
    func wire() throws {
        let list = try ControlMessage.windows(.list(requestID: Self.requestID)).encode()
        #expect(list == Data([63, 1] + Array(0 ... 15)))
        for message in try Self.messages() {
            let bytes = try ControlMessage.windows(message).encode()
            #expect(try ControlMessage.decode(bytes) == .windows(message))
            #expect(throws: ProtocolError.self) { try ControlMessage.decode(bytes.dropLast()) }
            #expect(throws: ProtocolError.self) { try ControlMessage.decode(bytes + [0]) }
        }
    }

    @Test("Unknown kinds, a full board and one window two times are refused [control:windows-limits]")
    func limits() throws {
        #expect(throws: ProtocolError.valueOutOfRange("unknown windows message 7")) {
            try ControlMessage.decode(Data([63, 7] + Array(0 ... 15)))
        }
        #expect(throws: ProtocolError.valueOutOfRange("unknown window arrangement 4")) {
            try ControlMessage.decode(Data([63, 3] + Array(0 ... 15) + [0, 0, 0, 1, 4]))
        }
        let window = try Self.window(1)
        #expect(throws: ProtocolError.valueOutOfRange("two windows must be different")) {
            let twice = WindowsMessage.arrange(requestID: UUID(), displayID: 1, .two(window.identity, window.identity))
            return try ControlMessage.decode(ControlMessage.windows(twice).encode())
        }
        let entry = BoardWindow(window: window, displayID: 1)
        #expect(throws: ProtocolError.valueOutOfRange("window board exceeds 64 windows")) {
            try WindowBoard(revision: 1, layout: .none, windows: Array(repeating: entry, count: 65))
        }
        #expect(throws: ProtocolError.valueOutOfRange("window board revision must be positive")) {
            try WindowBoard(revision: 0, layout: .none, windows: [])
        }
    }

    @Test("The phone asks and the Mac answers, and both need bit 17 [control:windows-direction]")
    func direction() throws {
        for message in try Self.messages() {
            let frame = try WireFrame(channel: .control, payload: ControlMessage.windows(message).encode())
            for role in [SessionRole.host, .client] {
                let isAllowed = message.isFromClient == (role == .host)
                var session = try Self.session(role, features: .v1Baseline)
                if isAllowed {
                    #expect(try session.handleIncomingFrame(frame) == .acceptControl(.windows(message)))
                } else {
                    #expect(throws: ProtocolError.self) { try session.handleIncomingFrame(frame) }
                }
                var older = try Self.session(role, features: .v1Baseline.subtracting(.windowArrangement))
                #expect(throws: ProtocolError.self) { try older.handleIncomingFrame(frame) }
            }
        }
    }

    @Test("Icon replies need their own feature and a bounded request from the phone [control:windows-icons-wire]")
    func icons() throws {
        let window = try Self.window(1).identity
        let other = try WindowIdentity(windowID: 9, ownerPID: 2, catalogRevision: 10)
        let png = Data([137, 80, 78, 71, 13, 10, 26, 10])
        let request = try WindowIconRequest([window])
        let icon = try WindowIcon(window: window, png: png)
        let messages: [WindowsMessage] = [
            .icons(requestID: Self.requestID, request),
            .icon(requestID: Self.requestID, icon)
        ]
        for (message, receiver) in zip(messages, [SessionRole.host, .client]) {
            let bytes = try ControlMessage.windows(message).encode()
            let frame = try WireFrame(channel: .control, payload: bytes)
            var allowed = try Self.session(receiver, features: .v1Baseline.subtracting(.windowArrangement))
            #expect(try allowed.handleIncomingFrame(frame) == .acceptControl(.windows(message)))
            var old = try Self.session(receiver, features: .v1Baseline.subtracting(.windowIcons))
            #expect(throws: ProtocolError.self) { try old.handleIncomingFrame(frame) }
            var wrong = try Self.session(receiver == .host ? .client : .host, features: .v1Baseline)
            #expect(throws: ProtocolError.self) { try wrong.handleIncomingFrame(frame) }
            #expect(throws: ProtocolError.self) { try ControlMessage.decode(bytes.dropLast()) }
            #expect(throws: ProtocolError.self) { try ControlMessage.decode(bytes + [0]) }
        }
        #expect(throws: ProtocolError.self) { try WindowIconRequest([]) }
        #expect(throws: ProtocolError.self) { try WindowIconRequest([window, Self.window(2).identity]) }
        #expect(throws: ProtocolError.self) { try WindowIconRequest([window, other]) }
        #expect(throws: ProtocolError.self) { try ControlMessage.decode(Data([63, 5] + Array(0 ... 15) + [25])) }
        #expect(throws: ProtocolError.self) { try WindowIcon(window: window, png: Data([0])) }
        let huge = png + Data(count: WindowIcon.maxBytes)
        #expect(throws: ProtocolError.self) { try WindowIcon(window: window, png: huge) }
    }

    @Test("Only a Mac can send its icon after both ends agree [control:mac-hardware-wire]")
    func macHardwareIcon() throws {
        let png = Data([137, 80, 78, 71, 13, 10, 26, 10])
        let message = try ControlMessage.device(.macHardwareIcon(MacHardwareIcon(png: png)))
        let bytes = try message.encode()
        let frame = try WireFrame(channel: .control, payload: bytes)
        var client = try Self.session(.client, features: .v1Baseline)
        #expect(try client.handleIncomingFrame(frame) == .acceptControl(message))
        var old = try Self.session(.client, features: .v1Baseline.subtracting(.macHardwareIcon))
        var host = try Self.session(.host, features: .v1Baseline)
        let request = ControlMessage.device(.requestMacHardwareIcon)
        let ask = try WireFrame(channel: .control, payload: request.encode())
        #expect(try host.handleIncomingFrame(ask) == .acceptControl(request))
        var olderHost = try Self.session(.host, features: .v1Baseline.subtracting(.macHardwareIcon))
        #expect(throws: ProtocolError.self) { try olderHost.handleIncomingFrame(ask) }
        #expect(throws: ProtocolError.self) { try client.handleIncomingFrame(ask) }
        #expect(throws: ProtocolError.self) { try old.handleIncomingFrame(frame) }
        #expect(throws: ProtocolError.self) { try host.handleIncomingFrame(frame) }
        #expect(throws: ProtocolError.self) { try ControlMessage.decode(bytes.dropLast()) }
        #expect(throws: ProtocolError.self) { try ControlMessage.decode(bytes + [0]) }
        #expect(throws: ProtocolError.self) { try MacHardwareIcon(png: Data([0])) }
        #expect(throws: ProtocolError.self) { try MacHardwareIcon(png: png + Data(count: MacHardwareIcon.maxBytes)) }
    }

    @Test("Two windows are side by side on a wide or square display, and stacked on a tall one")
    func split() {
        #expect(TwoWindowSplit(width: 1920, height: 1080) == .sideBySide)
        #expect(TwoWindowSplit(width: 800, height: 800) == .sideBySide)
        #expect(TwoWindowSplit(width: 640, height: 1138) == .stacked)
    }

    private static func messages() throws -> [WindowsMessage] {
        let first = try window(1)
        let second = try window(2)
        let board = try WindowBoard(
            revision: 9,
            layout: .two(1, 2),
            windows: [BoardWindow(window: first, displayID: 1), BoardWindow(window: second, displayID: 7)]
        )
        let empty = try WindowBoard(revision: 1, layout: .one(4), windows: [])
        let outcomes: [WindowArrangeOutcome] = WindowRefusal.allCases.map { .refused($0, windowID: 1) }
            + [.done, .displayGone, .blocked(.screenLocked)]
        return [
            .list(requestID: requestID),
            .listed(requestID: requestID, .board(board)),
            .listed(requestID: requestID, .board(empty)),
            .listed(requestID: requestID, .blocked(.viewOnly)),
            .arrange(requestID: requestID, displayID: 7, .one(first.identity)),
            .arrange(requestID: requestID, displayID: 7, .two(first.identity, second.identity)),
            .arrange(requestID: requestID, displayID: 7, .bringHere(second.identity))
        ] + outcomes.map { .arranged(requestID: requestID, $0) }
    }

    private static func window(_ id: UInt32) throws -> WindowDescriptor {
        try WindowDescriptor(
            identity: WindowIdentity(windowID: id, ownerPID: 100, catalogRevision: 9),
            title: "Window \(id)",
            applicationName: "Editor",
            bundleID: id == 1 ? "com.example.editor" : nil,
            availability: .visible
        )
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
