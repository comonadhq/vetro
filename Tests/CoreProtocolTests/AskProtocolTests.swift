import CoreProtocol
import Foundation
import Testing

@Suite("Ask Protocol Tests")
struct AskProtocolTests {
    private let id = UUID(uuid: (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16))
    private var idBytes: Data { Data(1 ... 16) }

    @Test("Each request keeps its exact bytes [control:ask-wire]")
    func requestsKeepTheirBytes() throws {
        let cases: [(AskRequest, Data)] = try [
            (.start(AskText("ä")), Data([1, 0, 2, 0xC3, 0xA4])),
            (.locate(AskText("ä")), Data([6, 0, 2, 0xC3, 0xA4])),
            (.choose(4), Data([2, 4])),
            (.text("ok"), Data([3, 0, 2]) + "ok".utf8),
            (.alive, Data([4])),
            (.stop, Data([5]))
        ]
        for (request, bytes) in cases {
            let message = ControlMessage.askRequest(id: id, request)
            #expect(try message.encode() == Data([106]) + idBytes + bytes)
            #expect(try ControlMessage.decode(message.encode()) == message)
        }
    }

    @Test("Each state, each end and each step comes back the same")
    func statesComeBackTheSame() throws {
        let target = try target()
        let ends: [AskEnd] = [
            .done, .unconfirmed, .denied, .stopped, .changed, .nothingFound, .unclear, .alreadySet,
            .forYourFinger(target, isFoundByAI: true),
            .turnedOff, .protectedApp, .noWindow, .notInPicture, .modelNotOnThisMac, .modelTurnedOff, .modelNotReady,
            .otherLanguage, .modelRefused, .fingerTookOver, .lost, .failed, .blocked(.screenLocked),
            .otherRequestOpen
        ]
        let states: [AskState] = [.looking, .choose([target, target]), .needsText(target), .proposed] + ends
            .map(AskState.ended)
        for state in states {
            let message = ControlMessage.askState(id: id, state)
            #expect(try ControlMessage.decode(message.encode()) == message)
        }
        for action in [AskAction.press, .turnOn, .turnOff, .type("Oat\nmilk")] {
            let step = try AskStep(app: "Letter", target: target, action: action, isFoundByAI: true)
            let message = try ControlMessage.approvalRequest(ApprovalRequest(
                id: id, nonce: Data(count: 32), secondsLeft: 9, subject: .askStep(step)
            ))
            #expect(try ControlMessage.decode(message.encode()) == message)
        }
    }

    @Test("Frames, texts and choices stay in their limits [control:ask-limits]")
    func limitsHold() throws {
        #expect(throws: ProtocolError.self) { _ = try AskText(" ") }
        #expect(throws: ProtocolError.self) { _ = try AskText("a\nb") }
        #expect(throws: ProtocolError.self) { _ = try AskText(String(repeating: "x", count: 513)) }
        #expect(throws: ProtocolError.self) { _ = try PictureFrame(x: 1, y: 0, width: 65535, height: 1) }
        #expect(throws: ProtocolError.self) { _ = try PictureFrame(x: 0, y: 0, width: 0, height: 1) }
        let button = try target(kind: .button)
        let field = try target()
        #expect(throws: ProtocolError.self) {
            _ = try AskStep(app: "Letter", target: button, action: .type("a"), isFoundByAI: false)
        }
        for text in ["", String(repeating: "x", count: 1025)] {
            #expect(throws: ProtocolError.self) {
                _ = try AskStep(app: "Letter", target: field, action: .type(text), isFoundByAI: false)
            }
        }
        for targets in [[], Array(repeating: field, count: 6)] {
            #expect(throws: ProtocolError.self) { _ = try ControlMessage.askState(id: id, .choose(targets)).encode() }
        }
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(Data([106]) + idBytes + Data([2, 5])) }
    }

    @Test("Only the phone asks, only the Mac tells, and both agreed on bit 29 [control:ask-direction]")
    func directionAndFeature() throws {
        #expect(ProtocolFeatureSet.ask.rawValue == UInt64(1) << 29)
        let request = ControlMessage.askRequest(id: id, .alive)
        let state = ControlMessage.askState(id: id, .looking)
        let proposal = try AskStep(app: "Letter", target: target(), action: .press, isFoundByAI: false)
        let step = try ControlMessage.approvalRequest(
            ApprovalRequest(id: id, nonce: Data(count: 32), secondsLeft: 9, subject: .askStep(proposal))
        )
        var mac = try machine(.host, features: .v1Baseline)
        var phone = try machine(.client, features: .v1Baseline)
        #expect(try mac.handleIncomingFrame(frame(request)) == .acceptControl(request))
        #expect(try phone.handleIncomingFrame(frame(state)) == .acceptControl(state))
        #expect(try phone.handleIncomingFrame(frame(step)) == .acceptControl(step))
        #expect(throws: ProtocolError.self) { _ = try mac.handleIncomingFrame(frame(state)) }
        #expect(throws: ProtocolError.self) { _ = try phone.handleIncomingFrame(frame(request)) }

        let locate = try ControlMessage.askRequest(id: id, .locate(AskText("Preview")))
        #expect(try mac.handleIncomingFrame(frame(locate)) == .acceptControl(locate))
        for feature in [ProtocolFeatureSet.askGuidance, .ask] {
            var previous = try machine(.host, features: .v1Baseline.subtracting(feature))
            #expect(throws: ProtocolError.invalidState(expected: "askGuidance", actual: "featureNotNegotiated")) {
                _ = try previous.handleIncomingFrame(frame(locate))
            }
        }
        var older = try machine(.client, features: .v1Baseline.subtracting(.ask))
        for message in [state, step] {
            #expect(throws: ProtocolError.invalidState(expected: "ask", actual: "featureNotNegotiated")) {
                _ = try older.handleIncomingFrame(frame(message))
            }
        }
    }

    @Test("An installed assistant requires agreement and a valid direction [control:companion-wire]")
    func companion() throws {
        let shortcut = ShortcutKeyStroke(scancode: 49, modifiers: .control)
        let commands: [CompanionCommand] = try [.open, .shortcut(shortcut), .insert(field: 2, AskText("Open notes"))]
        var mac = try machine(.host, features: .v1Baseline)
        var phone = try machine(.client, features: .v1Baseline)
        var older = try machine(.host, features: .v1Baseline.subtracting(.companion))
        for command in commands {
            let request = ControlMessage.device(.companion(id: id, revision: 5, command))
            #expect(try mac.handleIncomingFrame(frame(request)) == .acceptControl(request))
            #expect(throws: ProtocolError.self) { _ = try phone.handleIncomingFrame(frame(request)) }
            #expect(throws: ProtocolError.invalidState(expected: "companion", actual: "featureNotNegotiated")) {
                _ = try older.handleIncomingFrame(frame(request))
            }
        }
        for result in CompanionResult.allCases {
            let reply = ControlMessage.device(.companionResult(id: id, result))
            #expect(try phone.handleIncomingFrame(frame(reply)) == .acceptControl(reply))
            #expect(throws: ProtocolError.self) { _ = try mac.handleIncomingFrame(frame(reply)) }
        }
        let bad = ControlMessage.device(.companion(id: id, revision: 5, .shortcut(.init(scancode: 36, modifiers: []))))
        #expect(throws: ProtocolError.self) { _ = try bad.encode() }
        let valid = ControlMessage.device(.companion(id: id, revision: 5, .shortcut(shortcut)))
        let bytes = try valid.encode().dropLast() + Data([255])
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(bytes) }
    }

    private func target(kind: AskTargetKind = .field) throws -> AskTarget {
        try AskTarget(
            name: "Größe", kind: kind, frame: PictureFrame(x: 1, y: 2, width: 3, height: 4), isInWebPage: true
        )
    }

    private func frame(_ message: ControlMessage) throws -> WireFrame {
        try WireFrame(channel: .control, payload: message.encode())
    }

    private func machine(_ role: SessionRole, features: ProtocolFeatureSet) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: role, requiresNegotiation: true)
        try machine.completeHandshake(peerID: "peer", inputEnabled: true)
        let first: ControlMessage = role == .host
            ? .hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features))
            : .welcome(WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: features))
        _ = try machine.handleIncomingFrame(frame(first))
        return machine
    }
}
