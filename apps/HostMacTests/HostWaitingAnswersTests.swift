import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("Answers That Wait", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostWaitingAnswersTests {
    private final class Log {
        var numbers: [Int] = []
    }

    private static let requests = (0 ..< 20).map { _ in UUID() }

    @Test("One piece of work runs, and only the newest one waits [control:answers-newest-work]")
    func onlyTheNewestWorkWaits() async {
        let work = NewestWork()
        let log = Log()
        for last in [19, 20] {
            await withCheckedContinuation { done in
                for number in (last == 19 ? 0 : 20) ... last {
                    work.run {
                        await Task.yield()
                        log.numbers.append(number)
                        if number == last {
                            done.resume()
                        }
                    }
                }
            }
        }
        #expect(log.numbers == [0, 19, 20])
    }

    @Test("Of many scans, only the newest one gives a list [control:answers-scan]")
    func onlyTheNewestScanAnswers() async throws {
        let mac = try await CleanMacSession.start()
        let peer = try mac.peer
        for id in Self.requests {
            _ = await mac.controller.handleCareControlMessage(
                .cleanup(.scan(requestID: id)),
                sessionID: peer.sessionID,
                on: peer.host
            )
        }
        var answered: [UUID] = []
        while true {
            let (id, event) = try await mac.receive { message -> (UUID, CleanupScanEvent)? in
                if case let .cleanup(.scanEvent(id, event)) = message { (id, event) } else { nil }
            }
            if answered.last != id {
                answered.append(id)
            }
            if id == Self.requests.last, case .ready = event {
                break
            }
        }
        #expect(answered.count <= 2)
        #expect(mac.controller.care.cleanupRun == nil)
        await mac.end()
    }

    @Test("A scan that waits does not start on a Mac that locked itself [control:answers-scan-locked]")
    func waitingScanNeedsAnOpenMac() async throws {
        let mac = try await CleanMacSession.start()
        let (waiting, goOn) = try await holdAScan(on: mac)
        mac.fixture.power.setScreenLocked(true)
        goOn.signal()

        #expect(try await mac.next(for: waiting) == .refused(requestID: waiting, .refusedNotReady))
        await mac.end()
    }

    @Test("A scan that waits and that the phone cancels does not start")
    func cancelledScanDoesNotStart() async throws {
        let mac = try await CleanMacSession.start()
        let (waiting, goOn) = try await holdAScan(on: mac)
        try await mac.controller.handleCleanup(.cancel(requestID: waiting), peer: mac.peer)
        goOn.signal()
        try await waitForMac { mac.records(of: "cleanup_preview").contains { $0.result == "cancelled" } }

        _ = try await mac.scan()
        #expect(!mac.log.snapshot().contains { $0.requestID == waiting.uuidString })
        await mac.end()
    }

    private func holdAScan(on mac: CleanMacSession) async throws -> (waiting: UUID, goOn: DispatchSemaphore) {
        let (first, waiting) = (UUID(), UUID())
        let goOn = DispatchSemaphore(value: 0)
        mac.fixture.system.change { $0.beforeSimulators = { _ = goOn.wait(timeout: .now() + 30) } }
        try await mac.send(.scan(requestID: first))
        _ = try await mac.receive { message in
            if case .cleanup(.scanEvent(first, .measuring(.simulators, _))) = message { true } else { nil }
        }
        mac.fixture.system.change { $0.beforeSimulators = {} }
        try await mac.controller.handleCleanup(.scan(requestID: waiting), peer: mac.peer)
        return (waiting, goOn)
    }

    @Test("Of many window lists, only the first and the newest one go [control:answers-windows]")
    func onlyTheNewestWindowListWaits() async throws {
        let mac = try await WindowMac.start()
        defer { Task { await mac.harness.stop() } }
        let controller = mac.harness.controller
        let session = try #require(controller.activeSessionID)
        let host = try #require(controller.sessionArbiter)
        for id in Self.requests {
            #expect(controller.handleWindowsControlMessage(
                .windows(.list(requestID: id)),
                sessionID: session,
                on: host
            ))
        }
        var answered: [UUID] = []
        while answered.last != Self.requests.last {
            try await answered.append(mac.harness.awaitMessage { message in
                if case let .windows(.listed(id, _)) = message { id } else { nil }
            })
        }
        #expect(answered == [Self.requests[0], Self.requests[19]])
    }
}
