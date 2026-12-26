import CoreProtocol
import Foundation
import Testing

@Suite("Agent Command Tests")
struct AgentCommandTests {
    private let requestID = UUID(uuid: (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16))
    private let nonce = Data(repeating: 0xA5, count: 32)

    @Test("The folder and the command keep their exact bytes [control:agent-command-wire]")
    func commandKeepsItsBytes() throws {
        let message = try request("ls ä")
        let expected = Data([100] + Array(1 ... 16)) + nonce + Data([120, 2, 0, 2] + "/a".utf8 + [0, 5] + "ls ä".utf8)

        #expect(try message.encode() == expected)
        #expect(try ControlMessage.decode(expected) == message)
        for damaged in [expected.dropLast(), expected.dropLast(5) + Data([0]), expected + Data([0])] {
            #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(Data(damaged)) }
        }
    }

    @Test("The longest command fits in one control message")
    func longestCommandFits() throws {
        let command = String(repeating: "x", count: AgentCommand.maxCommandBytes)
        let message = try request(command, folder: "/" + String(repeating: "f", count: AgentCommand.maxFolderBytes - 1))
        let frame = try WireFrame(channel: .control, payload: message.encode())

        #expect(try ControlMessage.decode(frame.payload) == message)
    }

    @Test("A phone takes a command only with bit 27, and a test also without it [control:agent-command-feature]")
    func commandNeedsItsFeature() throws {
        #expect(ProtocolFeatureSet.agentCommands.rawValue == UInt64(1) << 27)
        let command = try request("ls")
        let test = try ControlMessage.approvalRequest(
            ApprovalRequest(id: requestID, nonce: nonce, secondsLeft: 120, subject: .test)
        )
        var phone = try phone(macFeatures: .v1Baseline)
        #expect(try phone.handleIncomingFrame(frame(command)) == .acceptControl(command))

        var older = try self.phone(macFeatures: .v1Baseline.subtracting(.agentCommands))
        #expect(try older.handleIncomingFrame(frame(test)) == .acceptControl(test))
        #expect(throws: ProtocolError.invalidState(expected: "agentCommands", actual: "featureNotNegotiated")) {
            _ = try older.handleIncomingFrame(frame(command))
        }
    }

    @Test("A command keeps each character, and one byte over the limit is refused [control:agent-command-limits]")
    func commandKeepsEachCharacter() throws {
        let command = "printf 'ä\n🙂' | tee \"out file\"\t"
        #expect(try AgentCommand(folder: "/Users/a/project", command: command).command == command)

        let longest = String(repeating: "x", count: AgentCommand.maxCommandBytes)
        #expect(try AgentCommand(folder: "/", command: longest).command.utf8.count == 16384)
        #expect(throws: ProtocolError.self) { _ = try AgentCommand(folder: "/", command: longest + "x") }
        let lines = String(repeating: "\n", count: AgentCommand.maxCommandLines - 1)
        #expect(try AgentCommand(folder: "/", command: "a" + lines).command.count == 400)
        #expect(throws: ProtocolError.self) { _ = try AgentCommand(folder: "/", command: "a\r\n" + lines) }
        #expect(throws: ProtocolError.self) { _ = try AgentCommand(folder: "/", command: " \n\t") }
        #expect(throws: ProtocolError.self) { _ = try AgentCommand(folder: "project", command: "ls") }
    }

    @Test(
        "A character that a person cannot see shows as a mark [control:agent-hidden-marks]",
        arguments: [
            ("rm\u{202E}x", "rm⟨U+202E⟩x"),
            ("a\u{200B}b", "a⟨U+200B⟩b"),
            ("a\u{00A0}b", "a⟨U+00A0⟩b"),
            ("a\rb", "a⟨U+000D⟩b"),
            ("a\u{1B}[2Kb", "a⟨U+001B⟩[2Kb"),
            ("a\u{3164}b", "a⟨U+3164⟩b"),
            ("a\u{2800}b", "a⟨U+2800⟩b"),
            ("a\tb", "a⇥b"),
            ("a\nb", "a↵|b"),
            ("a\n\nb\n", "a↵|↵|b↵|"),
            ("a  b", "a··b"),
            ("a\u{1427}b\u{A78F}c\u{12562}", "a⟨U+1427⟩b⟨U+A78F⟩c⟨U+12562⟩"),
            ("a·↵⇥⟨b", "a⟨U+00B7⟩⟨U+21B5⟩⟨U+21E5⟩⟨U+27E8⟩b"),
            ("/\u{338}=\u{338}x", "/⟨U+0338⟩=⟨U+0338⟩x"),
            ("a\u{308} e\u{301}\u{338}", "a\u{308}·e⟨U+0301⟩⟨U+0338⟩"),
            ("naïve日本ー\u{0E01}\u{0E34}🙂", "naïve日本ー\u{0E01}\u{0E34}🙂"),
            ("я\u{338}\u{20DD}", "я⟨U+0338⟩⟨U+20DD⟩"),
            ("я\u{301}\u{302}\u{303}\u{304}", "я\u{301}\u{302}\u{303}⟨U+0304⟩"),
            ("\u{301}a", "⟨U+0301⟩a")
        ]
    )
    func hiddenCharacterShowsAsAMark(text: String, shown: String) {
        let lines = ShownText(text).lines
        #expect(lines.map { $0.parts.map(\.text).joined() }.joined(separator: "|") == shown)
        #expect(lines.map(\.id) == Array(lines.indices))
    }

    @Test("A sign that looks like a sign of the shell differs from the plain text [control:agent-unusual-signs]")
    func unusualSignDiffers() {
        for sign in [
            "\u{2BA}",
            "\u{201C}",
            "\u{201D}",
            "\u{2032}",
            "\u{FF02}",
            "\u{2014}",
            "\u{37E}",
            "\u{A78C}",
            "\u{144A}",
            "\u{7F4}",
            "\u{1433}",
            "\u{1C0}"
        ] {
            #expect(ShownText("a\(sign)b").lines[0].parts.map(\.kind) == [.plain, .sign, .plain], "\(sign)")
        }
        #expect(ShownText("a;b \"ü\" 'x' | ~/$1").lines[0].parts.allSatisfy { [.plain, .space].contains($0.kind) })
    }

    @Test("A very long line shows in pieces that hold each character [control:agent-long-line]")
    func longLineShowsInPieces() {
        let text = "\u{1}" + String(repeating: "x ", count: 2000)
        let lines = ShownText(text).lines

        #expect(lines.count == 5)
        #expect(lines.allSatisfy { $0.parts.map(\.text).joined().count <= ShownText.mostInOneLine + 8 })
        #expect(lines.map(\.spoken).joined() == "⟨U+0001⟩" + String(repeating: "x ", count: 2000))
        #expect(lines.map(\.id) == Array(lines.indices))

        let marks = ShownText("я" + String(repeating: "\u{301}", count: 2000)).lines
        #expect(marks.count > 1)
        #expect(marks.allSatisfy { $0.parts.map(\.text).joined().unicodeScalars.count <= ShownText.mostInOneLine + 11 })
    }

    private func request(_ command: String, folder: String = "/a") throws -> ControlMessage {
        try .approvalRequest(ApprovalRequest(
            id: requestID,
            nonce: nonce,
            secondsLeft: 120,
            subject: .agentCommand(AgentCommand(folder: folder, command: command))
        ))
    }

    private func frame(_ message: ControlMessage) throws -> WireFrame {
        try WireFrame(channel: .control, payload: message.encode())
    }

    private func phone(macFeatures: ProtocolFeatureSet) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: .client, requiresNegotiation: true)
        try machine.completeHandshake(peerID: "mac", inputEnabled: true)
        _ = try machine.handleIncomingFrame(frame(.welcome(
            WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: macFeatures)
        )))
        return machine
    }
}
