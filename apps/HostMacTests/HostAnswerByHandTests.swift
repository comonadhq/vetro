import AppKit
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroHost

@Suite("A new trust in a device needs a hand on the Mac", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostAnswerByHandTests {
    @Test("A program cannot trust a changed face or finger, and a hand can [control:biometric-reconfirm-hand]")
    func programCannotTrustAChangedFace() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitNextSurfaceOutcome()
        let controller = harness.controller
        let requestID = UUID()
        try await harness.send(.biometricReconfirm(.request(requestID: requestID)))
        try await waitUntilMain { controller.biometricReconfirm.prompt?.requestID == requestID }

        #expect(!controller.approveBiometricReconfirm(requestID: requestID, by: DesktopHand(.program)))
        try await Task.sleep(for: .milliseconds(50))
        #expect(controller.biometricReconfirm.prompt?.requestID == requestID)

        #expect(controller.approveBiometricReconfirm(requestID: requestID, by: DesktopHand(.hardware)))
        let status = try await harness.awaitMessage { message -> BiometricReconfirmStatus? in
            guard case let .biometricReconfirm(.result(id, status)) = message, id == requestID else { return nil }
            return status
        }
        #expect(status == .approved)
    }

    @Test("An old click of a person or a program does not count for a later press [control:hand-old-click]")
    func oldClickIsNoHand() throws {
        let raw = try #require(CGEvent(
            mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: .zero, mouseButton: .left
        ))
        raw.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
        let click = try #require(NSEvent(cgEvent: raw))

        func source(_ event: NSEvent?, after age: TimeInterval, hasAssistant: Bool = false) -> DesktopHand.Source {
            DesktopHand.sender(of: event, now: (event?.timestamp ?? 0) + age, hasAssistant: hasAssistant)
        }
        #expect(source(click, after: 0.5) == .hardware)
        #expect(source(click, after: 3) == .program)
        #expect(source(click, after: 3, hasAssistant: true) == .assistive)

        raw.setIntegerValueField(.eventSourceUnixProcessID, value: 4242)
        let sent = try #require(NSEvent(cgEvent: raw))
        #expect(source(sent, after: 0, hasAssistant: true) == .program)
        #expect(source(sent, after: 3) == .program)
        #expect(source(sent, after: 3, hasAssistant: true) == .assistive)
    }

    @Test(
        "A program cannot approve a new Pairing, and a hand or VoiceOver can [control:host-pair-hand]",
        arguments: [false, true]
    )
    func programCannotApproveAPairing(usesVoiceOver: Bool) async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let hostPublicKey = try #require(controller.hostPublicKey)
        let offer = try await controller.beginPairing(mode: .manualDetails)
        let client = ClientQuicTransport(clientStaticKey: NoisePrivateKey())
        let attempt = Task {
            try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostPublicKey,
                preSharedKey: offer.ticket.preSharedKey
            )
        }
        try await waitUntilMain { !controller.pendingPairingApprovals.isEmpty }
        let question = try #require(controller.pendingPairingApprovals.first)

        #expect(!controller.approvePairing(question, by: DesktopHand(.program)))
        #expect(controller.pendingPairingApprovals == [question])

        #expect(controller.approvePairing(question, by: DesktopHand(usesVoiceOver ? .assistive : .hardware)))
        #expect(controller.pendingPairingApprovals.isEmpty)
        _ = try await attempt.value
        await client.close()
        await controller.stopHosting()
    }
}
