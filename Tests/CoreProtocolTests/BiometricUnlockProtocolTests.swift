import CoreProtocol
import Foundation
import Testing

@Suite("Biometric Lock Screen Unlock Protocol")
struct BiometricUnlockProtocolTests {
    @Test("ProtocolFeatureSet allocates bit 12 for biometricLockScreenUnlock [control:biometric-unlock-protocol]")
    func featureBitAllocationAndNegotiation() {
        #expect(ProtocolFeatureSet.biometricLockScreenUnlock.rawValue == (UInt64(1) << 12))
        #expect(ProtocolFeatureSet.v1Baseline.contains(.biometricLockScreenUnlock))
        #expect((ProtocolFeatureSet.knownMask & ProtocolFeatureSet.biometricLockScreenUnlock.rawValue) != 0)

        let olderPeer = ProtocolFeatureSet.v1Baseline.subtracting(.biometricLockScreenUnlock)
        let negotiated = ProtocolFeatureSet.negotiateFeatures(.v1Baseline, olderPeer)
        #expect(!negotiated.contains(.biometricLockScreenUnlock))
    }

    @Test("Tags 46 to 50 round-trip cleanly with exact fixed wire lengths and 0 password fields")
    func unlockControlMessagesRoundTripAndExactWireSizes() throws {
        let requestID = UUID(uuidString: "11111111-2222-4333-8444-555555555555") ?? UUID()
        let challengeID = UUID(uuidString: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee") ?? UUID()
        let nonce = Data((0 ..< 32).map { UInt8($0) })

        let lockState = ControlMessage.hostLockState(
            HostLockStatePayload(
                isScreenLocked: true,
                isRemoteUnlockEnabled: true,
                isRemoteUnlockConfigured: false
            )
        )
        let encodedLockState = try lockState.encode()
        #expect(encodedLockState == Data([46, 1, 1, 0]))
        #expect(try ControlMessage.decode(encodedLockState) == lockState)

        let request = ControlMessage.requestUnlockChallenge(requestID: requestID)
        let encodedRequest = try request.encode()
        #expect(encodedRequest.count == 17)
        #expect(encodedRequest.first == 47)
        #expect(try ControlMessage.decode(encodedRequest) == request)

        let challenge = try ControlMessage.unlockChallenge(
            UnlockChallengePayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                expiresAtUnixSeconds: 1_800_000_030
            )
        )
        let encodedChallenge = try challenge.encode()
        #expect(encodedChallenge.count == 73)
        #expect(encodedChallenge.first == 48)
        #expect(try ControlMessage.decode(encodedChallenge) == challenge)

        for outcome in BiometricUnlockClientOutcome.allCases {
            let approval = try ControlMessage.submitUnlockApproval(
                UnlockApprovalPayload(
                    requestID: requestID,
                    challengeID: challengeID,
                    nonce: nonce,
                    biometricOutcome: outcome
                )
            )
            let encodedApproval = try approval.encode()
            #expect(encodedApproval.count == 66)
            #expect(encodedApproval.first == 49)
            #expect(try ControlMessage.decode(encodedApproval) == approval)
        }

        for status in UnlockActionStatus.allCases {
            let result = ControlMessage.unlockResult(
                UnlockResultPayload(requestID: requestID, status: status)
            )
            let encodedResult = try result.encode()
            #expect(encodedResult.count == 18)
            #expect(encodedResult.first == 50)
            #expect(try ControlMessage.decode(encodedResult) == result)
        }
    }

    @Test("Invalid nonces, zero expiry, out-of-range enums, truncation, and trailing bytes fail decode")
    func malformedUnlockPayloadsFailValidation() throws {
        let requestID = UUID()
        let challengeID = UUID()
        let validNonce = Data(repeating: 0xAA, count: 32)

        #expect(throws: ProtocolError.self) {
            _ = try UnlockChallengePayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: Data(repeating: 0xAA, count: 31),
                expiresAtUnixSeconds: 100
            )
        }
        #expect(throws: ProtocolError.self) {
            _ = try UnlockChallengePayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: validNonce,
                expiresAtUnixSeconds: 0
            )
        }
        #expect(throws: ProtocolError.self) {
            _ = try UnlockApprovalPayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: Data(repeating: 0xAA, count: 33),
                biometricOutcome: .authenticated
            )
        }

        var invalidOutcome = try ControlMessage.submitUnlockApproval(
            UnlockApprovalPayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: validNonce,
                biometricOutcome: .authenticated
            )
        ).encode()
        invalidOutcome[invalidOutcome.count - 1] = 0
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(invalidOutcome) }
        invalidOutcome[invalidOutcome.count - 1] = 5
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(invalidOutcome) }

        var invalidStatus = try ControlMessage.unlockResult(
            UnlockResultPayload(requestID: requestID, status: .unlocked)
        ).encode()
        invalidStatus[invalidStatus.count - 1] = 0
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(invalidStatus) }
        invalidStatus[invalidStatus.count - 1] = 11
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(invalidStatus) }

        let validState = try ControlMessage.hostLockState(
            HostLockStatePayload(
                isScreenLocked: false,
                isRemoteUnlockEnabled: false,
                isRemoteUnlockConfigured: false
            )
        ).encode()
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(Data([46, 2, 0, 0])) }
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(validState.dropLast()) }
        #expect(throws: ProtocolError.self) { _ = try ControlMessage.decode(validState + Data([0])) }
    }

    @Test("SessionStateMachine enforces direction, post-handshake phase, and bit 12 for tags 46 to 50")
    func sessionStateMachineGuardsUnlockFrames() throws {
        let messages = try makeUnlockDirectionMessages()
        let handshakes = try makeNegotiationFrames()
        try assertHostGuards(
            clientToHostMessages: messages.clientToHost,
            hostToClientMessages: messages.hostToClient,
            modernHello: handshakes.modernHello,
            legacyHello: handshakes.legacyHello
        )
        try assertClientGuards(
            hostToClientMessages: messages.hostToClient,
            clientToHostMessages: messages.clientToHost,
            modernWelcome: handshakes.modernWelcome,
            legacyWelcome: handshakes.legacyWelcome
        )
    }

    private func makeUnlockDirectionMessages() throws
        -> (hostToClient: [ControlMessage], clientToHost: [ControlMessage]) {
        let requestID = UUID()
        let challengeID = UUID()
        let nonce = Data(repeating: 0x77, count: 32)
        let hostToClient: [ControlMessage] = try [
            .hostLockState(HostLockStatePayload(
                isScreenLocked: true,
                isRemoteUnlockEnabled: true,
                isRemoteUnlockConfigured: true
            )),
            .unlockChallenge(UnlockChallengePayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                expiresAtUnixSeconds: 1_800_000_030
            )),
            .unlockResult(UnlockResultPayload(requestID: requestID, status: .unlocked))
        ]
        let clientToHost: [ControlMessage] = try [
            .requestUnlockChallenge(requestID: requestID),
            .submitUnlockApproval(UnlockApprovalPayload(
                requestID: requestID,
                challengeID: challengeID,
                nonce: nonce,
                biometricOutcome: .authenticated
            ))
        ]
        return (hostToClient, clientToHost)
    }

    private func makeNegotiationFrames() throws -> NegotiationFrames {
        let legacyFeatures = ProtocolFeatureSet.v1Baseline.subtracting(.biometricLockScreenUnlock)
        return try NegotiationFrames(
            modernHello: WireFrame(
                channel: .control,
                payload: ControlMessage.hello(HelloPayload(deviceName: "iPhone", supportsHEVC: true)).encode()
            ),
            legacyHello: WireFrame(
                channel: .control,
                payload: ControlMessage.hello(
                    HelloPayload(deviceName: "iPhone", supportsHEVC: true, features: legacyFeatures)
                ).encode()
            ),
            modernWelcome: WireFrame(
                channel: .control,
                payload: ControlMessage.welcome(
                    WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: .v1Baseline)
                ).encode()
            ),
            legacyWelcome: WireFrame(
                channel: .control,
                payload: ControlMessage.welcome(
                    WelcomePayload(hostName: "Mac", displays: [], inputEnabled: true, features: legacyFeatures)
                ).encode()
            )
        )
    }

    private func assertHostGuards(
        clientToHostMessages: [ControlMessage],
        hostToClientMessages: [ControlMessage],
        modernHello: WireFrame,
        legacyHello: WireFrame
    ) throws {
        var hostBeforeHello = SessionStateMachine(role: .host, requiresNegotiation: true)
        try hostBeforeHello.completeHandshake(peerID: "iphone", inputEnabled: true)
        for message in clientToHostMessages {
            let frame = try WireFrame(channel: .control, payload: message.encode())
            #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
                _ = try hostBeforeHello.handleIncomingFrame(frame)
            }
        }

        var hostLegacy = SessionStateMachine(role: .host, requiresNegotiation: true)
        try hostLegacy.completeHandshake(peerID: "iphone", inputEnabled: true)
        _ = try hostLegacy.handleIncomingFrame(legacyHello)
        for message in clientToHostMessages {
            let frame = try WireFrame(channel: .control, payload: message.encode())
            #expect(throws: ProtocolError.invalidState(
                expected: "biometricLockScreenUnlock",
                actual: "featureNotNegotiated"
            )) {
                _ = try hostLegacy.handleIncomingFrame(frame)
            }
        }

        var hostModern = SessionStateMachine(role: .host, requiresNegotiation: true)
        try hostModern.completeHandshake(peerID: "iphone", inputEnabled: true)
        _ = try hostModern.handleIncomingFrame(modernHello)
        for message in hostToClientMessages {
            let frame = try WireFrame(channel: .control, payload: message.encode())
            #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
                _ = try hostModern.handleIncomingFrame(frame)
            }
        }
        for message in clientToHostMessages {
            let frame = try WireFrame(channel: .control, payload: message.encode())
            #expect(try hostModern.handleIncomingFrame(frame) == .acceptControl(message))
        }
    }

    private func assertClientGuards(
        hostToClientMessages: [ControlMessage],
        clientToHostMessages: [ControlMessage],
        modernWelcome: WireFrame,
        legacyWelcome: WireFrame
    ) throws {
        var clientBeforeWelcome = SessionStateMachine(role: .client, requiresNegotiation: true)
        try clientBeforeWelcome.completeHandshake(peerID: "mac", inputEnabled: true)
        for message in hostToClientMessages {
            let frame = try WireFrame(channel: .control, payload: message.encode())
            #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
                _ = try clientBeforeWelcome.handleIncomingFrame(frame)
            }
        }

        var clientLegacy = SessionStateMachine(role: .client, requiresNegotiation: true)
        try clientLegacy.completeHandshake(peerID: "mac", inputEnabled: true)
        _ = try clientLegacy.handleIncomingFrame(legacyWelcome)
        for message in hostToClientMessages {
            let frame = try WireFrame(channel: .control, payload: message.encode())
            #expect(throws: ProtocolError.invalidState(
                expected: "biometricLockScreenUnlock",
                actual: "featureNotNegotiated"
            )) {
                _ = try clientLegacy.handleIncomingFrame(frame)
            }
        }

        var clientModern = SessionStateMachine(role: .client, requiresNegotiation: true)
        try clientModern.completeHandshake(peerID: "mac", inputEnabled: true)
        _ = try clientModern.handleIncomingFrame(modernWelcome)
        for message in clientToHostMessages {
            let frame = try WireFrame(channel: .control, payload: message.encode())
            #expect(throws: ProtocolError.invalidState(expected: "hostControl", actual: "clientOnlyControl")) {
                _ = try clientModern.handleIncomingFrame(frame)
            }
        }
        for message in hostToClientMessages {
            let frame = try WireFrame(channel: .control, payload: message.encode())
            #expect(try clientModern.handleIncomingFrame(frame) == .acceptControl(message))
        }
    }
}

private struct NegotiationFrames {
    let modernHello: WireFrame
    let legacyHello: WireFrame
    let modernWelcome: WireFrame
    let legacyWelcome: WireFrame
}
