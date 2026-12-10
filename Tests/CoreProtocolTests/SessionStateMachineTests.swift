import Foundation
import Testing
@testable import CoreProtocol

@Suite("SessionStateMachine Security Invariants and Entitlement Mode")
struct SessionStateMachineTests {
    @Test("Unauthenticated session rejects input and control frames")
    func unauthenticatedSessionRejectsAllFrames() throws {
        var machine = SessionStateMachine()
        let inputFrame = try WireFrame(
            channel: .input,
            payload: SurfaceInput(surfaceRevision: 1, event: .pointerMove(normalizedX: 0.5, normalizedY: 0.5)).encode()
        )
        #expect(throws: ProtocolError.invalidState(expected: "active", actual: "awaitingHandshake")) {
            _ = try machine.handleIncomingFrame(inputFrame)
        }
    }

    @Test("View-only kill switch blocks input while allowing video and control [control:session-input-guard]")
    func viewOnlyKillSwitchBlocksInput() throws {
        var machine = SessionStateMachine()
        try machine.completeHandshake(peerID: "iphone-1", inputEnabled: false, initialDisplayID: 1)

        let surfaceInput = try SurfaceInput(
            surfaceRevision: 1,
            event: .pointerButton(button: .left, isDown: true, normalizedX: 0.2, normalizedY: 0.3)
        )
        let clickFrame = try WireFrame(channel: .input, payload: surfaceInput.encode())
        #expect(throws: ProtocolError.inputDisabledByHost) {
            _ = try machine.handleIncomingFrame(clickFrame)
        }

        let ping = ControlMessage.ping(timestampMs: 42)
        let pingFrame = try WireFrame(channel: .control, payload: ping.encode())
        #expect(try machine.handleIncomingFrame(pingFrame) == .acceptControl(ping))

        var clientMachine = SessionStateMachine(role: .client)
        try clientMachine.completeHandshake(peerID: "mac-1", inputEnabled: false, initialDisplayID: 1)
        let videoPacket = try VideoFramePacket(
            surfaceRevision: 1,
            sequence: 1,
            timestampUs: 16666,
            codec: .hevc,
            isKeyframe: true,
            width: 1920,
            height: 1080,
            payload: Data([1, 2, 3])
        )
        let videoFrame = try WireFrame(channel: .video, payload: videoPacket.encode())
        #expect(try clientMachine.handleIncomingFrame(videoFrame) == .acceptMedia(.acceptVideo(videoPacket)))

        try machine.setInputEnabled(true)
        #expect(try machine.handleIncomingFrame(clickFrame) == .acceptInput(surfaceInput))
    }

    @Test("Revocation closes session irreversibly")
    func revocationClosesSessionIrreversibly() throws {
        var machine = SessionStateMachine()
        try machine.completeHandshake(peerID: "ipad-1", inputEnabled: true)

        let revokeFrame = try WireFrame(
            channel: .control,
            payload: ControlMessage.revokeSession(reason: .peerRevoked).encode()
        )
        let action = try machine.handleIncomingFrame(revokeFrame)
        #expect(action == .terminate(reason: .peerRevoked))
        #expect(machine.phase == .closed(reason: RevokeSessionReason.peerRevoked.label))

        let pingFrame = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 1).encode())
        #expect(throws: ProtocolError.invalidState(expected: "active", actual: "closed")) {
            _ = try machine.handleIncomingFrame(pingFrame)
        }
    }

    @Test(
        "Unsupported protocol version is rejected on hello and welcome [control:vd-proto-version]",
        arguments: [UInt16(1), 2, 3, 4, 5, 6, 7, 8, 9, 10, 99]
    )
    func unsupportedProtocolVersionRejected(version: UInt16) throws {
        var hostMachine = SessionStateMachine(role: .host)
        try hostMachine.completeHandshake(peerID: "iphone-1", inputEnabled: true)
        let hello = try WireFrame(
            channel: .control,
            payload: ControlMessage.hello(
                HelloPayload(protocolVersion: version, deviceName: "Other", supportsHEVC: true)
            ).encode()
        )
        #expect(throws: ProtocolError.unsupportedProtocolVersion(version)) {
            _ = try hostMachine.handleIncomingFrame(hello)
        }

        var clientMachine = SessionStateMachine(role: .client)
        try clientMachine.completeHandshake(peerID: "mac-1", inputEnabled: true)
        let welcome = try WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(
                WelcomePayload(
                    protocolVersion: version,
                    hostName: "Other Mac",
                    displays: [],
                    inputEnabled: true
                )
            ).encode()
        )
        #expect(throws: ProtocolError.unsupportedProtocolVersion(version)) {
            _ = try clientMachine.handleIncomingFrame(welcome)
        }
    }

    @Test(
        "Direction and negotiation phase checks reject wrong-role and pre-hello surface frames [control:vd-proto-phase]"
    )
    func directionAndNegotiationPhaseChecks() throws {
        var hostMachine = SessionStateMachine(role: .host, requiresNegotiation: true)
        try hostMachine.completeHandshake(peerID: "iphone-1", inputEnabled: true)

        let preHelloSwitch = try WireFrame(
            channel: .control,
            payload: ControlMessage.selectDisplay(requestID: UUID(), displayID: 1).encode()
        )
        #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
            _ = try hostMachine.handleIncomingFrame(preHelloSwitch)
        }

        let wrongDirection = try WireFrame(
            channel: .control,
            payload: ControlMessage.displaysUpdated([]).encode()
        )
        #expect(throws: ProtocolError.invalidState(expected: "clientControl", actual: "hostOnlyControl")) {
            _ = try hostMachine.handleIncomingFrame(wrongDirection)
        }

        let validHello = try WireFrame(
            channel: .control,
            payload: ControlMessage.hello(
                HelloPayload(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    deviceName: "iPhone",
                    supportsHEVC: true
                )
            ).encode()
        )
        _ = try hostMachine.handleIncomingFrame(validHello)
        #expect(hostMachine.isNegotiated == true)
        #expect(try hostMachine.handleIncomingFrame(preHelloSwitch) != .terminate(reason: .peerRevoked))

        var clientMachine = SessionStateMachine(role: .client, requiresNegotiation: true)
        try clientMachine.completeHandshake(peerID: "mac-1", inputEnabled: true)
        let clientWrongDir = try WireFrame(
            channel: .control,
            payload: ControlMessage.selectDisplay(requestID: UUID(), displayID: 1).encode()
        )
        #expect(throws: ProtocolError.invalidState(expected: "hostControl", actual: "clientOnlyControl")) {
            _ = try clientMachine.handleIncomingFrame(clientWrongDir)
        }
    }

    @Test("Only the Host takes a Client sign-in request, and only after hello")
    func clientSignInRequestNeedsHostAfterHello() throws {
        let request = ControlMessage.clientSignInRequest(url: "https://login.tailscale.com/a/1a2b3c4d5e6f")
        let requestFrame = try WireFrame(channel: .control, payload: request.encode())
        let hello = try WireFrame(
            channel: .control,
            payload: ControlMessage.hello(
                HelloPayload(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    deviceName: "iPhone",
                    supportsHEVC: true
                )
            ).encode()
        )

        var hostMachine = SessionStateMachine(role: .host)
        try hostMachine.completeHandshake(peerID: "iphone-1", inputEnabled: true)
        #expect(throws: ProtocolError.invalidState(expected: "negotiated", actual: "awaitingNegotiation")) {
            _ = try hostMachine.handleIncomingFrame(requestFrame)
        }
        _ = try hostMachine.handleIncomingFrame(hello)
        #expect(try hostMachine.handleIncomingFrame(requestFrame) == .acceptControl(request))

        var clientMachine = SessionStateMachine(role: .client)
        try clientMachine.completeHandshake(peerID: "mac-1", inputEnabled: true)
        let welcome = try WireFrame(
            channel: .control,
            payload: ControlMessage.welcome(
                WelcomePayload(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    hostName: "Studio Mac",
                    displays: [],
                    inputEnabled: true
                )
            ).encode()
        )
        _ = try clientMachine.handleIncomingFrame(welcome)
        #expect(throws: ProtocolError.invalidState(expected: "hostControl", actual: "clientOnlyControl")) {
            _ = try clientMachine.handleIncomingFrame(requestFrame)
        }
    }

    @Test("EntitlementMode compiles to expected billing behavior [control:entitlement-self-built]")
    func entitlementModeBehavior() {
        #if VETRO_DISABLE_BILLING
            #expect(EntitlementMode.buildDefault == .selfBuilt)
            #expect(EntitlementMode.buildDefault.requiresSubscriptionCheck == false)
        #else
            #expect(EntitlementMode.buildDefault == .storeKitManaged)
            #expect(EntitlementMode.buildDefault.requiresSubscriptionCheck == true)
        #endif
    }
}
