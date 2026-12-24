import CoreProtocol
import CryptoNoise
import Foundation
import Testing
@testable import VetroHost

@Suite("Each Sleep request gets its answer at once")
@MainActor
struct HostPowerAnswerTests {
    @Test("A quick Sleep answers while the phone of the Session stalls [control:quick-sleep-fresh]")
    func quickSleepDoesNotWaitForTheSessionPhone() async throws {
        let harness = try HostPowerAuthorityHarness()
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let listeningPort = controller.listeningPort
        let client = try await harness.openSession()
        let stalledWrite = try await harness.stallControlWrites()
        defer { stalledWrite.release() }

        #expect(try await harness.sendQuick(.sleep, from: harness.quickPhoneKey, to: listeningPort) == .done)

        #expect(await stalledWrite.waitUntilEntered())
        stalledWrite.release()
        try await waitUntilMain { controller.activeSessionID == nil }
        #expect(harness.port.sleepCalls == 1)
        await client.close()
        await controller.stopHosting()
    }
}
