import CoreProtocol
import Foundation
import Testing

@Suite("Menu Command Protocol Tests")
struct MenuCommandProtocolTests {
    @Test("A search and a run keep their exact bytes [control:menu-command-wire]")
    func requestsKeepTheirBytes() throws {
        let search = try ControlMessage.searchMenuCommands(requestID: requestID, text: MenuSearchText("save"))
        #expect(try search.encode() == Data([52] + idBytes + [0, 4] + Array("save".utf8)))

        let run = try ControlMessage.runMenuCommand(requestID: requestID, surfaceRevision: 7, command(["File", "Save"]))
        let path: [UInt8] = [2, 0, 4] + Array("File".utf8) + [0, 4] + Array("Save".utf8)
        #expect(try run.encode() == Data([54] + idBytes + [0, 0, 0, 0, 0, 0, 0, 7, 0, 5] + Array("a.b.c".utf8) + path))
    }

    @Test("Each search answer comes back as it was [control:menu-command-wire]")
    func answersComeBack() throws {
        let app = try MenuApp(bundleID: appID(), name: "Editor")
        let rows = try [
            MenuCommandMatch(
                command: command(["File", "Save As…"]),
                isAvailable: true,
                shortcut: MenuShortcut(modifiers: [.shift, .command], key: "S")
            ),
            MenuCommandMatch(command: command(["File", "Export", "Save for Web"]), isAvailable: false, shortcut: nil)
        ]
        let outcomes: [MenuSearchOutcome] = try [
            .found(MenuMatches(app: app, rows: rows, hasMore: true)),
            .inputBlocked(.screenLocked),
            .noMenus,
            .accessNeeded(app),
            .notResponding(app)
        ]
        for outcome in outcomes {
            let message = ControlMessage.menuSearchAnswer(requestID: requestID, outcome)
            #expect(try ControlMessage.decode(message.encode()) == message)
        }
    }

    @Test(
        "Each run result keeps its byte [control:menu-command-wire]",
        arguments: [
            (.pressed, [1]),
            (.unconfirmed, [2]),
            (.inputBlocked(.viewOnly), [3, 1]),
            (.notReady, [4]),
            (.appNotInFront, [5]),
            (.commandNotFound, [6]),
            (.commandOff, [7]),
            (.accessNeeded, [8]),
            (.notResponding, [9])
        ] as [(MenuRunOutcome, [UInt8])]
    )
    func resultKeepsItsByte(outcome: MenuRunOutcome, bytes: [UInt8]) throws {
        let message = ControlMessage.menuRunResult(requestID: requestID, outcome)
        #expect(try message.encode() == Data([55] + idBytes + bytes))
        #expect(try ControlMessage.decode(message.encode()) == message)
    }

    @Test("The largest answer fits in one frame, and one more row is refused [control:menu-command-limits]")
    func largestAnswerFits() throws {
        let title = String(repeating: "x", count: MenuWireLimits.maxTitleBytes - 2)
        let rows = try (10 ..< 30).map { index in
            try MenuCommandMatch(
                command: command(Array(repeating: title, count: 5) + ["\(title)\(index)"]),
                isAvailable: true,
                shortcut: MenuShortcut(modifiers: [.command], key: "Page Up")
            )
        }
        let app = try MenuApp(bundleID: appID(), name: title)
        let message = try ControlMessage.menuSearchAnswer(
            requestID: requestID,
            .found(MenuMatches(app: app, rows: rows, hasMore: true))
        )
        let frame = try WireFrame(channel: .control, payload: message.encode())
        #expect(try ControlMessage.decode(frame.payload) == message)

        let oneMore = try rows + [MenuCommandMatch(
            command: command(["File", "Save"]),
            isAvailable: true,
            shortcut: nil
        )]
        #expect(throws: ProtocolError.valueOutOfRange("too many menu matches")) {
            _ = try MenuMatches(app: app, rows: oneMore, hasMore: true)
        }
    }

    @Test("Text outside the limits is refused [control:menu-command-limits]")
    func textOutsideTheLimitsIsRefused() throws {
        #expect(throws: ProtocolError.self) { _ = try MenuSearchText("") }
        #expect(throws: ProtocolError.self) { _ = try MenuSearchText(String(repeating: "a", count: 129)) }
        #expect(try MenuSearchText(String(repeating: "a", count: 128)).value.count == 128)
        #expect(throws: ProtocolError.self) { _ = try command(["File"]) }
        #expect(throws: ProtocolError.self) { _ = try command(Array(repeating: "Menu", count: 7)) }
        #expect(throws: ProtocolError.self) { _ = try command(["File", "Two\nlines"]) }
        #expect(throws: ProtocolError.self) { _ = try MenuShortcut(modifiers: [.capsLock], key: "S") }

        let other = try MenuApp(bundleID: FrontmostAppBundleID("x.y"), name: "Other")
        let row = try MenuCommandMatch(command: command(["File", "Save"]), isAvailable: true, shortcut: nil)
        #expect(throws: ProtocolError.self) { _ = try MenuMatches(app: other, rows: [row], hasMore: false) }
        let app = try MenuApp(bundleID: appID(), name: "Editor")
        #expect(throws: ProtocolError.self) { _ = try MenuMatches(app: app, rows: [row, row], hasMore: false) }
    }

    @Test("A Host takes only a search and a run, after both sides agree on bit 14 [control:menu-command-direction]")
    func directionAndFeature() throws {
        #expect(ProtocolFeatureSet.menuCommands.rawValue == UInt64(1) << 14)
        let search = try ControlMessage.searchMenuCommands(requestID: requestID, text: MenuSearchText("save"))
        let answer = ControlMessage.menuSearchAnswer(requestID: requestID, .noMenus)

        var host = try host(clientFeatures: .v1Baseline)
        #expect(try host.handleIncomingFrame(frame(search)) == .acceptControl(search))
        #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
            _ = try host.handleIncomingFrame(frame(answer))
        }
        var olderClient = try self.host(clientFeatures: .v1Baseline.subtracting(.menuCommands))
        #expect(throws: ProtocolError.invalidState(expected: "menuCommands", actual: "featureNotNegotiated")) {
            _ = try olderClient.handleIncomingFrame(frame(search))
        }
    }

    private let requestID = UUID(uuid: (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16))
    private let idBytes: [UInt8] = Array(1 ... 16)

    private func appID() throws -> FrontmostAppBundleID {
        try FrontmostAppBundleID("a.b.c")
    }

    private func command(_ path: [String]) throws -> MenuCommandName {
        try MenuCommandName(app: appID(), path: path)
    }

    private func frame(_ message: ControlMessage) throws -> WireFrame {
        try WireFrame(channel: .control, payload: message.encode())
    }

    private func host(clientFeatures: ProtocolFeatureSet) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: .host, requiresNegotiation: true)
        try machine.completeHandshake(peerID: "iphone", inputEnabled: true)
        _ = try machine.handleIncomingFrame(frame(
            .hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: clientFeatures))
        ))
        return machine
    }
}
