import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("Each power request gets its answer at once")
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

    @Test("A Sleep from a Session gets an answer while a quick Sleep runs [control:session-sleep-answer]")
    func sessionSleepGetsAnAnswerDuringAQuickSleep() async throws {
        let harness = try HostPowerAuthorityHarness(port: ManualPowerControlPort(sleepSucceeds: false))
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let listeningPort = controller.listeningPort
        let arbiter = try #require(controller.sessionArbiter)
        let client = try await harness.openSession()
        let sessionID = try #require(controller.activeSessionID)
        let lastRead = Mutex(0)
        await harness.peers.observeReads { read in lastRead.withLock { $0 = read } }
        #expect(try await harness.sendQuick(.sleep, from: harness.quickPhoneKey, to: listeningPort) == .failed)
        let readsOfOneSleep = lastRead.withLock { $0 }
        let pause = HostBoundedPauseGate()
        await harness.peers.observeReads { read in
            if read == readsOfOneSleep {
                await pause.pauseOnce()
            }
        }

        let quickSleep = Task { try await harness.sendQuick(.sleep, from: harness.quickPhoneKey, to: listeningPort) }
        #expect(await pause.waitUntilEntered())
        let requestID = UUID()
        await controller.handleSleepMac(requestID: requestID, sessionID: sessionID, on: arbiter)
        pause.release()

        #expect(try await quickSleep.value == .failed)
        #expect(await answerOfTheMac(to: requestID, on: client) == .refusedNotReady)
        #expect(controller.activeSessionID == sessionID)
        await client.close()
        await controller.stopHosting()
    }

    @Test(
        "A quick action that finds no Accessibility permission answers at once [control:lost-permission-answer]",
        arguments: [PowerActionKind.lock, .sleep]
    )
    func lostPermissionGetsAnAnswerAtOnce(action: PowerActionKind) async throws {
        let harness = try HostPowerAuthorityHarness()
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let listeningPort = controller.listeningPort
        let client = try await harness.openSession()
        let stalledWrite = try await harness.stallControlWrites()
        defer { stalledWrite.release() }
        harness.checker.removePermission()

        let answer = try await harness.sendQuick(action, from: harness.quickPhoneKey, to: listeningPort)

        #expect(answer == .refusedViewOnly)
        #expect(controller.isForcedViewOnly)
        #expect(await stalledWrite.waitUntilEntered())
        #expect(harness.port.lockCalls + harness.port.sleepCalls == 0)
        stalledWrite.release()
        await client.close()
        await controller.stopHosting()
    }

    private func answerOfTheMac(to requestID: UUID, on client: ClientQuicTransport) async -> PowerActionStatus? {
        for _ in 0 ..< 20 {
            guard let frame = await receiveFrameWithTimeout(on: client) else {
                return nil
            }
            if frame.channel == .control,
               case let .powerActionResult(result)? = try? ControlMessage.decode(frame.payload),
               result.requestID == requestID {
                return result.status
            }
        }
        return nil
    }
}
