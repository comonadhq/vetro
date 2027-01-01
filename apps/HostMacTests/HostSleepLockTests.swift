import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("Sleep from the phone locks the Mac first", .timeLimit(.minutes(1)))
@MainActor
struct HostSleepLockTests {
    enum Way: CaseIterable, Sendable {
        case openSession
        case quickAction
    }

    @Test(
        "The Mac sleeps only after macOS reports the lock, with each choice [control:phone-sleep-locks-first]",
        arguments: [(Way.openSession, SessionEndAction.nothing), (.openSession, .sleep), (.quickAction, .lock)]
    )
    func sleepWaitsForTheLock(way: Way, choice: SessionEndAction) async throws {
        let harness = try HostPowerAuthorityHarness(port: ManualPowerControlPort(locksAtOnce: false))
        let controller = harness.controller
        controller.setSessionEndAction(choice)
        try await controller.startHosting(port: 0)
        let client = try await harness.openSession()
        let answer = Task { try await sleep(way, harness, client) }

        try await waitUntilMain(timeout: .seconds(20)) { !harness.port.calls.isEmpty }
        #expect(harness.port.calls == [.lock])
        #expect(controller.activeSessionID != nil)
        harness.port.setLocked(true)

        #expect(try await answer.value == .done)
        #expect(harness.port.calls == [.lock, .sleep])
        try await waitUntilMain(timeout: .seconds(20)) { controller.activeSessionID == nil }
        await client.close()
        await controller.stopHosting()
    }

    @Test(
        "A Mac that does not lock stays awake, and the phone learns it [control:phone-sleep-no-lock]",
        arguments: Way.allCases
    )
    func noLockMeansNoSleep(way: Way) async throws {
        let port = ManualPowerControlPort(locksAtOnce: false)
        let harness = try HostPowerAuthorityHarness(port: port, lockPollAttempts: 3)
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let client = try await harness.openSession()

        #expect(try await sleep(way, harness, client) == .failed)

        #expect(port.calls == [.lock])
        #expect(controller.activeSessionID != nil)
        #expect(harness.assertions.activeKinds() == [.systemIdleSleep, .displayIdleSleep])
        await client.close()
        await controller.stopHosting()
    }

    @Test("A Mac that is locked already sleeps at once [control:phone-sleep-locked-mac]", arguments: Way.allCases)
    func lockedMacSleepsAtOnce(way: Way) async throws {
        let harness = try HostPowerAuthorityHarness()
        harness.port.setLocked(true)
        try await harness.controller.startHosting(port: 0)
        let client = try await harness.openSession()

        #expect(try await sleep(way, harness, client) == .done)

        #expect(harness.port.calls == [.sleep])
        await client.close()
        await harness.controller.stopHosting()
    }

    @Test("An unlock between the lock and the sleep stops the sleep [control:phone-sleep-unlocked-again]")
    func unlockBeforeTheSleepStopsIt() async throws {
        let harness = try HostPowerAuthorityHarness(port: ManualPowerControlPort(sleepSucceeds: false))
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let listeningPort = controller.listeningPort
        let lastRead = Mutex(0)
        await harness.peers.observeReads { read in lastRead.withLock { $0 = read } }
        #expect(try await harness.sendQuick(.sleep, from: harness.quickPhoneKey, to: listeningPort) == .failed)
        #expect(harness.port.calls == [.lock, .sleep])
        harness.port.setLocked(false)
        let readsOfOneSleep = lastRead.withLock { $0 }
        await harness.peers.observeReads { [port = harness.port] read in
            if read == readsOfOneSleep {
                port.setLocked(false)
            }
        }

        #expect(try await harness.sendQuick(.sleep, from: harness.quickPhoneKey, to: listeningPort) == .failed)

        #expect(harness.port.calls == [.lock, .sleep, .lock])
        await controller.stopHosting()
    }

    private func sleep(
        _ way: Way,
        _ harness: HostPowerAuthorityHarness,
        _ client: ClientQuicTransport
    ) async throws -> PowerActionStatus? {
        switch way {
        case .openSession:
            let requestID = UUID()
            try await client.sendFrame(WireFrame(
                channel: .control,
                payload: ControlMessage.sleepMac(requestID: requestID).encode()
            ))
            return await harness.answerOfTheMac(to: requestID, on: client)
        case .quickAction:
            return try await harness.sendQuick(
                .sleep,
                from: harness.quickPhoneKey,
                to: harness.controller.listeningPort
            )
        }
    }
}
