import CoreProtocol
import Foundation
import Testing

@Suite("Job Protocol Tests")
struct JobProtocolTests {
    private let id = UUID(uuid: (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16))
    private let dialogID = UUID(uuid: (17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32))
    private var idBytes: Data { Data(1 ... 16) }
    private var dialogBytes: Data { Data(17 ... 32) }

    @Test("Each request keeps its exact bytes [control:job-wire]")
    func requestsKeepTheirBytes() throws {
        let press = try JobAnswer(
            jobID: id,
            dialogID: dialogID,
            surfaceRevision: 258,
            sign: 772,
            action: .press(button: 5)
        )
        let pressNumbers = Data([0, 0, 0, 0, 0, 0, 1, 2, 0, 0, 0, 0, 0, 0, 3, 4, 5])
        let open = try JobAnswer(jobID: id, dialogID: dialogID, surfaceRevision: 1, sign: 1, action: .open)
        let cases: [(JobRequest, Data)] = [
            (.follow(id: id), Data([1]) + idBytes),
            (.stop(id: id), Data([2]) + idBytes),
            (.answer(press), Data([3]) + idBytes + dialogBytes + pressNumbers),
            (.answer(open), Data([4]) + idBytes + dialogBytes + Data([0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1]))
        ]
        for (request, bytes) in cases {
            #expect(try ControlMessage.jobRequest(request).encode() == Data([103]) + bytes)
            #expect(try ControlMessage.decode(Data([103]) + bytes) == .jobRequest(request))
        }
    }

    @Test("Each state and each result comes back the same")
    func statesComeBackTheSame() throws {
        let buttons = try [
            DialogButton(title: "Keep Both", isEnabled: true),
            DialogButton(title: "OK", isEnabled: false)
        ]
        var phases: [JobPhase] = [
            .running(.notShown),
            .running(.working),
            .running(.percent(0)),
            .running(.percent(100))
        ]
        phases += JobEnd.allCases.map(JobPhase.ended)
        phases += try DialogOpenReason.allCases.map { try .asks(dialog(choices: .openOnly($0))) }
        phases += try [.asks(dialog(choices: .buttons(buttons)))]
        for phase in phases {
            let state = try ControlMessage.jobState(JobState(id: id, app: "Film", title: "Größe 🙂", phase: phase))
            #expect(try ControlMessage.decode(state.encode()) == state)
        }
        let results: [JobAnswerResult] = [
            .done, .unconfirmed, .dialogChanged, .buttonOff, .inputBlocked(.screenLocked), .notReady, .failed
        ]
        for result in results {
            let message = ControlMessage.jobAnswerResult(dialogID: dialogID, result)
            #expect(try ControlMessage.decode(message.encode()) == message)
        }
    }

    @Test("Texts, buttons and percent stay in their limits [control:job-limits]")
    func limitsHold() throws {
        #expect(throws: ProtocolError.self) { _ = try DialogButton(title: "", isEnabled: true) }
        #expect(throws: ProtocolError.self) { _ = try DialogButton(title: "a\u{202E}b", isEnabled: true) }
        #expect(throws: ProtocolError.self) { _ = try dialog(choices: .buttons([])) }
        let seven = try Array(repeating: DialogButton(title: "A", isEnabled: true), count: 7)
        #expect(throws: ProtocolError.self) { _ = try dialog(choices: .buttons(seven)) }
        #expect(throws: ProtocolError.self) {
            _ = try JobState(id: id, app: "Film", title: "", phase: .running(.percent(101)))
        }
        #expect(throws: ProtocolError.self) {
            _ = try JobAnswer(jobID: id, dialogID: dialogID, surfaceRevision: 1, sign: 1, action: .press(button: 6))
        }
        let long = JobText(String(repeating: "ä", count: 200))
        #expect(long.value.utf8.count == 256)
        #expect(long.isCut)
        #expect(JobText(" a\u{202E}\nb ").value == "a  b")
        #expect(JobText("a\nb", keepsLines: true).value == "a\nb")
    }

    @Test("Only the phone asks, only the Mac tells, and both agreed on bit 28 [control:job-direction]")
    func directionAndFeature() throws {
        #expect(ProtocolFeatureSet.jobs.rawValue == UInt64(1) << 28)
        let request = ControlMessage.jobRequest(.follow(id: id))
        let state = try ControlMessage.jobState(JobState(id: id, app: "Film", title: "", phase: .ended(.finished)))
        let result = ControlMessage.jobAnswerResult(dialogID: dialogID, .done)
        let sign = ControlMessage.jobSign(dialogID: dialogID, number: 258)
        #expect(try sign.encode() == Data([109]) + dialogBytes + Data([0, 0, 0, 0, 0, 0, 1, 2]))

        var mac = try machine(.host, features: .v1Baseline)
        #expect(try mac.handleIncomingFrame(frame(request)) == .acceptControl(request))
        var phone = try machine(.client, features: .v1Baseline)
        for message in [state, result, sign] {
            #expect(try phone.handleIncomingFrame(frame(message)) == .acceptControl(message))
            #expect(throws: ProtocolError.self) { _ = try mac.handleIncomingFrame(frame(message)) }
        }
        #expect(throws: ProtocolError.self) { _ = try phone.handleIncomingFrame(frame(request)) }

        var older = try machine(.host, features: .v1Baseline.subtracting(.jobs))
        #expect(throws: ProtocolError.invalidState(expected: "jobs", actual: "featureNotNegotiated")) {
            _ = try older.handleIncomingFrame(frame(request))
        }
    }

    private func dialog(choices: DialogChoices) throws -> JobDialog {
        try JobDialog(id: dialogID, title: "Replace?", message: "One\nTwo", choices: choices)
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
