import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import NetworkAdapters
@testable import VetroHost

@Suite("The time and the right of an answer count from the tap", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostJobAnswerTests {
    @Test("An answer with a number that is older than 4 seconds presses nothing [control:host-job-old-sign]")
    func oldNumberPressesNothing() async throws {
        let mac = try await JobMac.start(showing: [.sheet(JobMac.question)])
        defer { Task { await mac.harness.stop() } }
        try await mac.follow()
        let dialog = try await mac.nextDialog()
        let old = try await mac.nextSign(for: dialog.id)

        mac.harness.clockBox.advance(by: 5)
        for number in [old, 0, .max] {
            #expect(try await mac.answer(.press(button: 0), to: dialog.id, sign: number) == .notReady)
        }
        #expect(mac.windows.pressed.isEmpty)
        #expect(mac.harness.auditLog.readEntries().isEmpty)

        let young = try await mac.nextSign(for: dialog.id, after: old)
        mac.harness.clockBox.advance(by: 1)
        #expect(try await mac.answer(.press(button: 0), to: dialog.id, sign: young) == .done)
        #expect(mac.windows.pressed == ["Replace"])
    }

    @Test(
        "A right that ends in the last moment stops the press [control:host-job-last-right]",
        arguments: LostRight.allCases
    )
    func rightThatEndsStopsThePress(right: LostRight) async throws {
        let mac = try await JobMac.start(showing: [.sheet(JobMac.question)], interval: .seconds(30))
        defer { Task { await mac.harness.stop() } }
        try await mac.follow()
        let dialog = try await mac.nextDialog()
        let take = right.taking(from: mac.harness.controller)
        let auditLog = mac.harness.auditLog
        mac.windows.state.withLock { state in
            state.beforeWindowPart = {
                if !auditLog.readEntries().isEmpty {
                    take()
                }
            }
        }

        #expect(try await mac.answer(.press(button: 0), to: dialog.id) == .notReady)
        #expect(mac.windows.pressed.isEmpty)
    }

    @Test("View-Only that came and went stops the answer that waits [control:host-job-view-only]")
    func viewOnlyStopsTheAnswerThatWaits() async throws {
        let mac = try await JobMac.start(showing: [.sheet(JobMac.question)])
        defer { Task { await mac.harness.stop() } }
        let hold = mac.holdLog(at: \.onReserve).hold
        try await mac.follow()
        let dialog = try await mac.nextDialog()
        try await mac.sendAnswer(.press(button: 0), to: dialog.id, sign: mac.nextSign(for: dialog.id))
        try await waitUntilMain { mac.harness.controller.productivity.job?.answering != nil }

        await mac.harness.controller.setViewOnly(true)
        await mac.harness.controller.setViewOnly(false)
        hold.signal()

        #expect(try await mac.nextResult(for: dialog.id) == .notReady)
        #expect(mac.windows.pressed.isEmpty)
    }

    @Test("A slow log holds neither the input nor a second answer [control:host-job-log-apart]")
    func slowLogHoldsNoInput() async throws {
        let mac = try await JobMac.start(showing: [.sheet(JobMac.question)])
        defer { Task { await mac.harness.stop() } }
        let hold = mac.holdLog(at: \.onReserve).hold
        try await mac.follow()
        let dialog = try await mac.nextDialog()

        try await mac.sendAnswer(.press(button: 0), to: dialog.id, sign: mac.nextSign(for: dialog.id))
        try await mac.send(.ping(timestampMs: 7))
        try await mac.nextPong(7)
        #expect(try await mac.answer(.press(button: 1), to: dialog.id) == .notReady)
        hold.signal()

        #expect(try await mac.nextResult(for: dialog.id) == .done)
        #expect(mac.windows.pressed == ["Replace"])
    }

    @Test("On a full connection, only the newest answer waits behind a result [control:host-job-one-waits]")
    func fullConnectionKeepsOneAnswer() async throws {
        let mac = try await JobMac.start(showing: [.sheet(JobMac.question)], interval: .seconds(30))
        defer { Task { await mac.harness.stop() } }
        try await mac.follow()
        _ = try await mac.nextSign(for: mac.nextDialog().id)
        let controller = mac.harness.controller
        let fullConnection = HostBoundedPauseGate()
        try await #require(controller.sessionArbiter)
            .setControlWriteInterceptorForTesting { _, proceed async throws(NetworkAdapterError) in
                await fullConnection.pauseOnce()
                try await proceed()
            }
        let host = try #require(controller.sessionArbiter)
        let session = try #require(controller.activeSessionID)
        let questions = (0 ..< 20).map { _ in UUID() }

        try await fullConnection.releasingOnExit {
            for id in questions {
                let answer = try JobAnswer(
                    jobID: mac.jobID, dialogID: id, surfaceRevision: mac.revision, sign: 1, action: .press(button: 0)
                )
                #expect(await controller.handleJobControlMessage(
                    .jobRequest(.answer(answer)), sessionID: session, on: host
                ))
                try await waitUntilMain { !controller.productivity.isJobAnswerPressing }
            }
        }
        var answered: [UUID] = []
        while answered.last != questions[19] {
            if case let .jobAnswerResult(id, _) = try await mac.harness.nextControlMessage() {
                answered.append(id)
            }
        }
        #expect(answered == [questions[0], questions[19]])
        #expect(mac.windows.pressed.isEmpty)
    }

    @Test("A log that does not end after the press keeps no result back [control:host-job-log-end]")
    func logThatDoesNotEndKeepsNoResultBack() async throws {
        let mac = try await JobMac.start(showing: [.sheet(JobMac.question)])
        defer { Task { await mac.harness.stop() } }
        let (log, hold) = mac.holdLog(at: \.onComplete)
        #expect(mac.harness.controller.approvalDesk.longestLogWait == .seconds(2))
        mac.harness.controller.approvalDesk.longestLogWait = .milliseconds(30)
        try await mac.follow()
        let dialog = try await mac.nextDialog()

        #expect(try await mac.answer(.press(button: 0), to: dialog.id) == .done)
        #expect(log.entries.map(\.result) == ["started"])
        hold.signal()
    }

    @Test("A look that started before the end of the press brings no question back [control:host-job-old-look]")
    func oldLookBringsNoQuestionBack() async throws {
        let mac = try await JobMac.start(showing: [.sheet(JobMac.question)])
        defer { Task { await mac.harness.stop() } }
        try await mac.follow()
        let dialog = try await mac.nextDialog()
        let look = HeldLook()
        mac.windows.state.withLock { state in
            state.afterPress = { look.holdTheNext() }
            state.beforeWindowPart = { look.readPart() }
        }

        #expect(try await mac.answer(.press(button: 0), to: dialog.id) == .done)
        mac.windows.changeFirst([.window("Film.mov", [.bar(70)])])
        look.release()

        #expect(try await mac.nextPhase() == .running(.percent(70)))
    }

    @Test("Names that a short block took away come back after it [control:host-job-short-block]")
    func namesComeBackAfterAShortBlock() async throws {
        let mac = try await JobMac.start(showing: [.bar(20)])
        defer { Task { await mac.harness.stop() } }
        try await mac.follow()
        #expect(try await mac.nextState().title == "Film.mov")
        let sharing = mac.harness.controller.surfaceState.sharingMirror

        sharing.setAllowed(false)
        mac.windows.changeFirst([.window("Film.mov", [.bar(60)])])
        #expect(try await mac.nextState().title.isEmpty)

        sharing.setAllowed(true)
        #expect(try await mac.nextState().title == "Film.mov")
    }
}

private final class HeldLook: Sendable {
    private let parts = Mutex<Int?>(nil)
    private let isHeld = DispatchSemaphore(value: 0)
    private let goesOn = DispatchSemaphore(value: 0)

    func holdTheNext() {
        parts.withLock { $0 = 0 }
        isHeld.wait()
    }

    func readPart() {
        let count = parts.withLock { count in
            count = count.map { $0 + 1 }
            return count
        }
        if count == 2 {
            isHeld.signal()
            goesOn.wait()
        }
    }

    func release() {
        goesOn.signal()
    }
}

enum LostRight: CaseIterable {
    case viewOnly
    case sharing

    @MainActor
    func taking(from controller: HostSessionController) -> @Sendable () -> Void {
        let mirror = switch self {
        case .viewOnly: controller.interactivePolicyAllowedMirror
        case .sharing: controller.surfaceState.sharingMirror
        }
        return { mirror.setAllowed(false) }
    }
}
