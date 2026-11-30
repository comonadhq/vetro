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
            payload: InputEvent.pointerMove(normalizedX: 0.5, normalizedY: 0.5).encode()
        )
        #expect(throws: ProtocolError.invalidState(expected: "active", actual: "awaitingHandshake")) {
            _ = try machine.handleIncomingFrame(inputFrame)
        }
    }

    @Test("View-only kill switch blocks input while allowing video and control [control:session-input-guard]")
    func viewOnlyKillSwitchBlocksInput() throws {
        var machine = SessionStateMachine()
        try machine.completeHandshake(peerID: "iphone-1", inputEnabled: false, initialDisplayID: 1)

        let clickFrame = try WireFrame(
            channel: .input,
            payload: InputEvent.pointerButton(button: .left, isDown: true, normalizedX: 0.2, normalizedY: 0.3).encode()
        )
        #expect(throws: ProtocolError.inputDisabledByHost) {
            _ = try machine.handleIncomingFrame(clickFrame)
        }

        let videoFrame = try WireFrame(channel: .video, payload: Data([1, 2, 3]))
        #expect(try machine.handleIncomingFrame(videoFrame) == .acceptMediaFrame(.video))

        try machine.setInputEnabled(true)
        #expect(try machine.handleIncomingFrame(clickFrame) == .acceptInput(
            .pointerButton(button: .left, isDown: true, normalizedX: 0.2, normalizedY: 0.3)
        ))
    }

    @Test("Revocation closes session irreversibly")
    func revocationClosesSessionIrreversibly() throws {
        var machine = SessionStateMachine()
        try machine.completeHandshake(peerID: "ipad-1", inputEnabled: true)

        let revokeFrame = try WireFrame(
            channel: .control,
            payload: ControlMessage.revokeSession(reason: "owner disconnected").encode()
        )
        let action = try machine.handleIncomingFrame(revokeFrame)
        #expect(action == .terminate(reason: "owner disconnected"))
        #expect(machine.phase == .closed(reason: "owner disconnected"))

        let pingFrame = try WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 1).encode())
        #expect(throws: ProtocolError.invalidState(expected: "active", actual: "closed")) {
            _ = try machine.handleIncomingFrame(pingFrame)
        }
    }

    @Test("Unsupported protocol version is rejected")
    func unsupportedProtocolVersionRejected() throws {
        var machine = SessionStateMachine()
        try machine.completeHandshake(peerID: "iphone-1", inputEnabled: true)

        let badHello = try WireFrame(
            channel: .control,
            payload: ControlMessage.hello(protocolVersion: 99, deviceName: "Future", supportsHEVC: true).encode()
        )
        #expect(throws: ProtocolError.unsupportedProtocolVersion(99)) {
            _ = try machine.handleIncomingFrame(badHello)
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
