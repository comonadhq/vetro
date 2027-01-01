import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters
@testable import VetroHost

@Suite("Power requests keep their authority until the Mac acts")
@MainActor
struct HostPowerAuthorityTests {
    @Test("A Session that ends before the lock does not lock the Mac [control:session-lock-authority]")
    func sessionThatEndsBeforeTheLockDoesNotLock() async throws {
        let harness = try HostPowerAuthorityHarness()
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let client = try await harness.openSession()
        let sessionID = try #require(controller.activeSessionID)
        let arbiter = try #require(controller.sessionArbiter)
        let checks = try await harness.countChecksBeforeTheLock {
            await controller.handleLockMac(requestID: UUID(), sessionID: sessionID, on: arbiter)
        }
        #expect(harness.port.lockCalls == 1)

        harness.checker.runDuringCheck(harness.checker.mainThreadChecks + checks) {
            await arbiter.terminateSession(sessionID, cause: .connectionClosed)
        }
        await controller.handleLockMac(requestID: UUID(), sessionID: sessionID, on: arbiter)

        #expect(harness.port.lockCalls == 1)
        await client.close()
        await controller.stopHosting()
    }

    @Test("A phone that loses its permission before the lock does not lock the Mac [control:quick-lock-authority]")
    func revokedPhoneDoesNotLock() async throws {
        let harness = try HostPowerAuthorityHarness()
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let listeningPort = controller.listeningPort
        let arbiter = try #require(controller.sessionArbiter)
        let phone = harness.quickPhoneKey
        let checks = try await harness.countChecksBeforeTheLock {
            let status = try await harness.sendQuick(.lock, from: phone, to: listeningPort)
            #expect(status == .done)
        }

        harness.checker.runDuringCheck(harness.checker.mainThreadChecks + checks) {
            try? await arbiter.revokePeer(publicKey: phone.publicKey)
        }
        let status = try await harness.sendQuick(.lock, from: phone, to: listeningPort)

        #expect(status == .refusedNotReady)
        #expect(harness.port.lockCalls == 1)
        await controller.stopHosting()
    }

    @Test("A quick Sleep keeps the holds of the Session while the Mac checks the phone [control:quick-sleep-holds]")
    func quickSleepKeepsTheHoldsDuringTheCheck() async throws {
        let harness = try HostPowerAuthorityHarness(port: ManualPowerControlPort(sleepSucceeds: false))
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let listeningPort = controller.listeningPort
        let arbiter = try #require(controller.sessionArbiter)
        let client = try await harness.openSession()
        let phone = harness.quickPhoneKey
        let bothHolds: Set<HostPowerAssertionKind> = [.systemIdleSleep, .displayIdleSleep]
        let holdsAtEachRead = Mutex<[Set<HostPowerAssertionKind>]>([])
        let assertions = harness.assertions
        await harness.peers.observeReads { _ in
            holdsAtEachRead.withLock { $0.append(assertions.activeKinds()) }
        }
        #expect(try await harness.sendQuick(.sleep, from: phone, to: listeningPort) == .failed)
        let holdsBefore = holdsAtEachRead.withLock { $0 }
        #expect(holdsBefore.allSatisfy { $0 == bothHolds })
        #expect(harness.port.sleepCalls == 1)
        harness.port.setLocked(false)

        await harness.peers.observeReads { read in
            holdsAtEachRead.withLock { $0.append(assertions.activeKinds()) }
            if read == holdsBefore.count {
                try? await arbiter.revokePeer(publicKey: phone.publicKey)
            }
        }
        #expect(try await harness.sendQuick(.sleep, from: phone, to: listeningPort) == .refusedNotReady)

        #expect(holdsAtEachRead.withLock { $0 }.allSatisfy { $0 == bothHolds })
        #expect(assertions.activeKinds() == bothHolds)
        #expect(harness.port.sleepCalls == 1)
        await client.close()
        await controller.stopHosting()
    }

    @Test("A Session that opens during a rejected quick Sleep keeps its holds [control:quick-sleep-late-session]")
    func rejectedSleepRestoresALateSession() async throws {
        let harness = try HostPowerAuthorityHarness(port: ManualPowerControlPort(sleepSucceeds: false))
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let listeningPort = controller.listeningPort
        let lastRead = Mutex(0)
        await harness.peers.observeReads { read in lastRead.withLock { $0 = read } }
        #expect(try await harness.sendQuick(.sleep, from: harness.quickPhoneKey, to: listeningPort) == .failed)
        harness.port.setLocked(false)
        let readsOfOneSleep = lastRead.withLock { $0 }
        let pause = HostBoundedPauseGate()
        await harness.peers.observeReads { read in
            if read == readsOfOneSleep {
                await pause.pauseOnce()
            }
        }

        let sleep = Task { try await harness.sendQuick(.sleep, from: harness.quickPhoneKey, to: listeningPort) }
        #expect(await pause.waitUntilEntered())
        let client = try await harness.openSession()
        pause.release()

        #expect(try await sleep.value == .failed)
        #expect(harness.assertions.activeKinds() == [.systemIdleSleep, .displayIdleSleep])
        await client.close()
        await controller.stopHosting()
    }

    @Test("A revoke that starts during the lock waits until the lock ends [control:power-call-one-step]")
    func revokeWaitsForTheRunningCall() async throws {
        let harness = try HostPowerAuthorityHarness()
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let listeningPort = controller.listeningPort
        let arbiter = try #require(controller.sessionArbiter)
        let phone = harness.quickPhoneKey
        let endedDuringTheLock = Mutex(false)
        let revoke = Mutex<Task<Void, Never>?>(nil)
        harness.port.setOnLock {
            let ended = DispatchSemaphore(value: 0)
            let task = Task.detached {
                try? await arbiter.revokePeer(publicKey: phone.publicKey)
                ended.signal()
            }
            revoke.withLock { $0 = task }
            endedDuringTheLock.withLock { $0 = ended.wait(timeout: .now() + 0.05) == .success }
        }

        #expect(try await harness.sendQuick(.lock, from: phone, to: listeningPort) == .done)
        await revoke.withLock { $0 }?.value

        #expect(!endedDuringTheLock.withLock { $0 })
        await controller.stopHosting()
    }

    @Test("Two quick Locks at the same time lock the Mac one time, and both phones read done [control:quick-lock-once]")
    func overlappingQuickLocksLockOnce() async throws {
        let port = ManualPowerControlPort(locksAtOnce: false)
        let harness = try HostPowerAuthorityHarness(port: port)
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let listeningPort = controller.listeningPort
        let first = Task { try await harness.sendQuick(.lock, from: harness.quickPhoneKey, to: listeningPort) }
        try await waitUntilMain { port.lockCalls == 1 }
        let checksOfTheFirst = harness.checker.mainThreadChecks
        let second = Task { try await harness.sendQuick(.lock, from: harness.secondQuickPhoneKey, to: listeningPort) }
        try await waitUntilMain { harness.checker.mainThreadChecks > checksOfTheFirst }
        port.setLocked(true)

        #expect(try await first.value == .done)
        #expect(try await second.value == .done)
        #expect(port.lockCalls == 1)
        await controller.stopHosting()
    }

    @Test("A quick Lock answers and locks again while the phone of the Session stalls [control:quick-lock-fresh]")
    func quickLockDoesNotWaitForTheSessionPhone() async throws {
        let harness = try HostPowerAuthorityHarness()
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let listeningPort = controller.listeningPort
        let arbiter = try #require(controller.sessionArbiter)
        let client = try await harness.openSession()
        let stalledWrite = HostBoundedPauseGate()
        await arbiter.setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
            await stalledWrite.pauseOnce()
            try await proceed()
        }

        #expect(try await harness.sendQuick(.lock, from: harness.quickPhoneKey, to: listeningPort) == .done)
        #expect(await stalledWrite.waitUntilEntered())
        harness.port.setLocked(false)
        #expect(try await harness.sendQuick(.lock, from: harness.secondQuickPhoneKey, to: listeningPort) == .done)

        #expect(harness.port.lockCalls == 2)
        stalledWrite.release()
        await client.close()
        await controller.stopHosting()
    }

    @Test("A quick Lock that waits for a refused one locks the Mac itself [control:quick-lock-after-refusal]")
    func quickLockAfterARefusedOneStillLocks() async throws {
        let harness = try HostPowerAuthorityHarness()
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let listeningPort = controller.listeningPort
        let arbiter = try #require(controller.sessionArbiter)
        let refusedPhone = harness.quickPhoneKey
        let lastRead = Mutex(0)
        await harness.peers.observeReads { read in lastRead.withLock { $0 = read } }
        #expect(try await harness.sendQuick(.lock, from: refusedPhone, to: listeningPort) == .done)
        let readsOfOneLock = lastRead.withLock { $0 }
        let pause = HostBoundedPauseGate()
        await harness.peers.observeReads { read in
            if read == readsOfOneLock {
                await pause.pauseOnce()
            }
        }

        let refused = Task { try await harness.sendQuick(.lock, from: refusedPhone, to: listeningPort) }
        #expect(await pause.waitUntilEntered())
        let checksOfTheFirst = harness.checker.mainThreadChecks
        let waiting = Task { try await harness.sendQuick(.lock, from: harness.secondQuickPhoneKey, to: listeningPort) }
        try await waitUntilMain { harness.checker.mainThreadChecks > checksOfTheFirst }
        try await arbiter.revokePeer(publicKey: refusedPhone.publicKey)
        pause.release()

        #expect(try await refused.value == .refusedNotReady)
        #expect(try await waiting.value == .done)
        #expect(harness.port.lockCalls == 2)
        await controller.stopHosting()
    }

    @Test(
        "Control that ends during the check of a quick Sleep stops the Sleep [control:quick-sleep-view-only]",
        arguments: [
            (EndOfControl.viewOnly, PowerActionStatus.refusedViewOnly),
            (.accessibilityPermission, .refusedViewOnly),
            (.stopSharing, .refusedNotReady)
        ]
    )
    func endOfControlDuringAQuickSleepStopsIt(end: EndOfControl, answer: PowerActionStatus) async throws {
        let harness = try HostPowerAuthorityHarness(port: ManualPowerControlPort(sleepSucceeds: false))
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let listeningPort = controller.listeningPort
        let lastRead = Mutex(0)
        await harness.peers.observeReads { read in lastRead.withLock { $0 = read } }
        #expect(try await harness.sendQuick(.sleep, from: harness.quickPhoneKey, to: listeningPort) == .failed)
        harness.port.setLocked(false)
        let readsOfOneSleep = lastRead.withLock { $0 }

        await harness.peers.observeReads { read in
            if read == readsOfOneSleep {
                await end.apply(to: controller, checker: harness.checker)
            }
        }
        let status = try await harness.sendQuick(.sleep, from: harness.quickPhoneKey, to: listeningPort)

        #expect(status == answer)
        #expect(harness.port.sleepCalls == 1)
        await controller.stopHosting()
    }

    enum EndOfControl {
        case viewOnly
        case accessibilityPermission
        case stopSharing

        @MainActor
        func apply(to controller: HostSessionController, checker: MainThreadTrapChecker) async {
            switch self {
            case .viewOnly:
                await controller.setViewOnly(true)
            case .accessibilityPermission:
                checker.removePermission()
            case .stopSharing:
                _ = controller.markHostingStopped()
            }
        }
    }
}
