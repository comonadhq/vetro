import CoreProtocol
import Foundation
import Testing

@Suite("Password Fill and Password Text Focus Protocol Tests")
struct PasswordFillProtocolTests {
    @Test(
        "PasswordFill messages round-trip on Tag 111 with 0 password bytes [control:password-wire-and-clipboard]"
    )
    func passwordFillWireRoundTrip() throws {
        let requestID = try #require(UUID(uuidString: "11111111-2222-4333-8444-555555555555"))
        let challengeID = try #require(UUID(uuidString: "66666666-7777-4888-9999-aaaaaaaaaaaa"))
        let alertID = try #require(UUID(uuidString: "bbbbbbbb-cccc-4ddd-8eee-ffffffffffff"))
        let nonce = Data(repeating: 0x3C, count: PasswordFillChallengePayload.nonceByteCount)

        let messages: [ControlMessage] = try [
            .passwordFill(.state(PasswordFillStatePayload(
                isEnabled: true,
                isConfigured: true,
                isSecureInputActive: false
            ))),
            .passwordFill(.state(PasswordFillStatePayload(
                isEnabled: false,
                isConfigured: false,
                isSecureInputActive: true,
                activeAlertID: alertID
            ))),
            .passwordFill(.requestChallenge(requestID: requestID, target: .systemPrompt)),
            .passwordFill(.requestChallenge(requestID: requestID, target: .secureField)),
            .passwordFill(.challenge(PasswordFillChallengePayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                expiresAtUnixSeconds: 1_800_000_030,
                target: .systemPrompt
            ))),
            .passwordFill(.challenge(PasswordFillChallengePayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                expiresAtUnixSeconds: 1_800_000_030,
                target: .secureField
            ))),
            .passwordFill(.submitApproval(PasswordFillApprovalPayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                biometricOutcome: .authenticated
            ))),
            .passwordFill(.submitApproval(PasswordFillApprovalPayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                biometricOutcome: .cancelled
            )))
        ] + PasswordFillStatus.allCases.map {
            ControlMessage.passwordFill(.result(PasswordFillResultPayload(requestID: requestID, status: $0)))
        }

        for message in messages {
            let encoded = try message.encode()
            #expect(encoded.first == 111)
            #expect(try ControlMessage.decode(encoded) == message)
            #expect(throws: ProtocolError.self) {
                _ = try ControlMessage.decode(Data(encoded.dropLast()))
            }
            #expect(throws: ProtocolError.self) {
                _ = try ControlMessage.decode(encoded + Data([0]))
            }
        }
        #expect(PasswordFillTarget.systemPrompt.submitsReturn)
        #expect(!PasswordFillTarget.secureField.submitsReturn)
    }

    @Test("PasswordFill rejects unknown kinds, targets, statuses, nonces, and zero expiry")
    func passwordFillRejectsMalformedInputs() throws {
        let requestID = try #require(UUID(uuidString: "11111111-2222-4333-8444-555555555555"))
        let challengeID = try #require(UUID(uuidString: "66666666-7777-4888-9999-aaaaaaaaaaaa"))
        let nonce = Data(repeating: 0x3C, count: PasswordFillChallengePayload.nonceByteCount)

        #expect(throws: ProtocolError.valueOutOfRange("unknown password fill message 6")) {
            _ = try ControlMessage.decode(Data([111, 6]))
        }
        #expect(throws: ProtocolError.valueOutOfRange("unknown password fill target 3")) {
            var writer = BinaryWriter()
            writer.writeUInt8(111)
            writer.writeUInt8(2)
            writer.writeUUID(requestID)
            writer.writeUInt8(3)
            _ = try ControlMessage.decode(writer.data)
        }
        #expect(throws: ProtocolError.valueOutOfRange("unknown password fill status 12")) {
            var writer = BinaryWriter()
            writer.writeUInt8(111)
            writer.writeUInt8(5)
            writer.writeUUID(requestID)
            writer.writeUInt8(12)
            _ = try ControlMessage.decode(writer.data)
        }
        #expect(throws: ProtocolError.valueOutOfRange("password fill challenge nonce must be 32 bytes")) {
            _ = try PasswordFillChallengePayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: Data(repeating: 1, count: 31),
                expiresAtUnixSeconds: 100,
                target: .systemPrompt
            )
        }
        #expect(throws: ProtocolError.valueOutOfRange("password fill challenge expiry must be positive")) {
            _ = try PasswordFillChallengePayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                expiresAtUnixSeconds: 0,
                target: .systemPrompt
            )
        }
    }

    @Test("PasswordFill enforces direction and bit 45 feature negotiation")
    func passwordFillDirectionAndFeatureNegotiation() throws {
        #expect(ProtocolFeatureSet.passwordPromptFill.rawValue == UInt64(1) << 45)
        #expect(ProtocolFeatureSet.v1Baseline.contains(.passwordPromptFill))

        let requestID = UUID()
        let challengeID = UUID()
        let nonce = Data(repeating: 0x7A, count: PasswordFillChallengePayload.nonceByteCount)
        let clientMessages: [ControlMessage] = try [
            .passwordFill(.requestChallenge(requestID: requestID, target: .systemPrompt)),
            .passwordFill(.submitApproval(PasswordFillApprovalPayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                biometricOutcome: .authenticated
            )))
        ]
        let hostMessages: [ControlMessage] = try [
            .passwordFill(.state(PasswordFillStatePayload(
                isEnabled: true,
                isConfigured: true,
                isSecureInputActive: true
            ))),
            .passwordFill(.challenge(PasswordFillChallengePayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                expiresAtUnixSeconds: 1_800_000_030,
                target: .systemPrompt
            ))),
            .passwordFill(.result(PasswordFillResultPayload(requestID: requestID, status: .filled)))
        ]

        let older = ProtocolFeatureSet.v1Baseline.subtracting(.passwordPromptFill)
        var host = try negotiated(.host, features: .v1Baseline)
        var client = try negotiated(.client, features: .v1Baseline)
        var oldHost = try negotiated(.host, features: older)
        var oldClient = try negotiated(.client, features: older)

        for message in clientMessages {
            let wire = try frame(message)
            #expect(try host.handleIncomingFrame(wire) == .acceptControl(message))
            #expect(throws: ProtocolError.invalidState(expected: "hostControl", actual: "clientOnlyControl")) {
                _ = try client.handleIncomingFrame(wire)
            }
            #expect(throws: ProtocolError.invalidState(
                expected: "passwordPromptFill",
                actual: "featureNotNegotiated"
            )) {
                _ = try oldHost.handleIncomingFrame(wire)
            }
        }
        for message in hostMessages {
            let wire = try frame(message)
            #expect(try client.handleIncomingFrame(wire) == .acceptControl(message))
            #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
                _ = try host.handleIncomingFrame(wire)
            }
            #expect(throws: ProtocolError.invalidState(
                expected: "passwordPromptFill",
                actual: "featureNotNegotiated"
            )) {
                _ = try oldClient.handleIncomingFrame(wire)
            }
        }
    }

    @Test("Password TextFocus uses Tag 112 and bit 46 while Tag 56 stays byte-exact")
    func passwordTextFocusWireAndNegotiation() throws {
        #expect(ProtocolFeatureSet.passwordTextFocus.rawValue == UInt64(1) << 46)
        #expect(ProtocolFeatureSet.v1Baseline.contains(.passwordTextFocus))

        let place = try TextCursorPlace(surfaceRevision: 7, left: 0.25, top: 0.5, right: 0.25, bottom: 0.52)
        let plain = ControlMessage.textFocus(TextFocus(field: 3, isOneLine: true, cursor: place))
        let plainBytes = try plain.encode()
        #expect(plainBytes.first == 56)
        #expect(plainBytes.count == 1 + 1 + 4 + 1 + 1 + 1 + 8 + 16)
        #expect(try ControlMessage.decode(plainBytes) == plain)

        let secret = ControlMessage.textFocus(TextFocus(
            field: 3,
            isOneLine: true,
            hasSelection: true,
            isPassword: true,
            cursor: place
        ))
        let secretBytes = try secret.encode()
        #expect(secretBytes.first == 112)
        #expect(try ControlMessage.decode(secretBytes) == secret)
        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.decode(Data(secretBytes.dropLast()))
        }
        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.decode(secretBytes + Data([0]))
        }

        let secretWire = try frame(secret)
        var current = try negotiated(.client, features: .v1Baseline)
        #expect(try current.handleIncomingFrame(secretWire) == .acceptControl(secret))

        for missing in [
            ProtocolFeatureSet.v1Baseline.subtracting(.passwordTextFocus),
            ProtocolFeatureSet.v1Baseline.subtracting(.textEntry)
        ] {
            var older = try negotiated(.client, features: missing)
            #expect(throws: ProtocolError.invalidState(expected: "passwordTextFocus", actual: "featureNotNegotiated")) {
                _ = try older.handleIncomingFrame(secretWire)
            }
        }

        var host = try negotiated(.host, features: .v1Baseline)
        #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
            _ = try host.handleIncomingFrame(secretWire)
        }
    }
}

extension PasswordFillProtocolTests {
    @Test("MacPromptApproval round-trips and enforces bit 47 feature negotiation")
    func macPromptApprovalWireAndNegotiation() throws {
        #expect(ProtocolFeatureSet.macPromptApprovals.rawValue == UInt64(1) << 47)
        #expect(ProtocolFeatureSet.v1Baseline.contains(.macPromptApprovals))

        let approval = try MacPromptApproval(
            prompt: .permission,
            title: "“Terminal” would like to access files in your Desktop folder.",
            message: "Allow access to Desktop?",
            allowLabel: "Allow",
            denyLabel: "Don’t Allow"
        )
        let request = try ApprovalRequest(
            id: UUID(),
            nonce: Data(repeating: 0x42, count: ApprovalRequest.nonceByteCount),
            secondsLeft: 60,
            subject: .macPrompt(approval)
        )
        let message = ControlMessage.approvalRequest(request)
        let encoded = try message.encode()
        #expect(try ControlMessage.decode(encoded) == message)
        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.decode(Data(encoded.dropLast()))
        }
        #expect(throws: ProtocolError.self) {
            _ = try ControlMessage.decode(encoded + Data([0]))
        }
        #expect(throws: ProtocolError.self) {
            _ = try MacPromptApproval(
                prompt: .password,
                title: "Password",
                message: "",
                allowLabel: "OK",
                denyLabel: "Cancel"
            )
        }
        #expect(throws: ProtocolError.self) {
            _ = try MacPromptApproval(
                prompt: .permission,
                title: " ",
                message: "",
                allowLabel: "Allow",
                denyLabel: "Don’t Allow"
            )
        }

        let wire = try frame(message)
        var current = try negotiated(.client, features: .v1Baseline)
        #expect(try current.handleIncomingFrame(wire) == .acceptControl(message))

        for missing in [
            ProtocolFeatureSet.v1Baseline.subtracting(.macPromptApprovals),
            ProtocolFeatureSet.v1Baseline.subtracting(.macPrompts),
            ProtocolFeatureSet.v1Baseline.subtracting(.approvals)
        ] {
            var older = try negotiated(.client, features: missing)
            #expect(throws: ProtocolError.invalidState(
                expected: "macPromptApprovals",
                actual: "featureNotNegotiated"
            )) {
                _ = try older.handleIncomingFrame(wire)
            }
        }
    }

    @Test("MacPrompt splits permission flags, Host clipboard pause, biometric fill, and dialog action eligibility")
    func macPromptPredicates() {
        #expect(!MacPrompt.password.isPermissionPrompt)
        #expect(MacPrompt.password.pausesHostClipboardSync)
        #expect(MacPrompt.password.supportsBiometricPasswordFill)
        #expect(!MacPrompt.password.supportsRemoteDialogAction)

        #expect(!MacPrompt.touchID.isPermissionPrompt)
        #expect(MacPrompt.touchID.pausesHostClipboardSync)
        #expect(MacPrompt.touchID.supportsBiometricPasswordFill)
        #expect(!MacPrompt.touchID.supportsRemoteDialogAction)

        #expect(MacPrompt.permission.isPermissionPrompt)
        #expect(MacPrompt.permission.pausesHostClipboardSync)
        #expect(!MacPrompt.permission.supportsBiometricPasswordFill)
        #expect(MacPrompt.permission.supportsRemoteDialogAction)

        #expect(!MacPrompt.question.isPermissionPrompt)
        #expect(!MacPrompt.question.pausesHostClipboardSync)
        #expect(!MacPrompt.question.supportsBiometricPasswordFill)
        #expect(MacPrompt.question.supportsRemoteDialogAction)
    }

    private func frame(_ message: ControlMessage) throws -> WireFrame {
        try WireFrame(channel: .control, payload: message.encode())
    }

    private func negotiated(_ role: SessionRole, features: ProtocolFeatureSet) throws -> SessionStateMachine {
        var machine = SessionStateMachine(role: role, requiresNegotiation: true)
        try machine.completeHandshake(peerID: "peer", inputEnabled: true)
        let greeting: ControlMessage = role == .host
            ? .hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: features))
            : .welcome(WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: features))
        _ = try machine.handleIncomingFrame(frame(greeting))
        return machine
    }
}
