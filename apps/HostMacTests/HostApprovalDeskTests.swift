import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import VetroHost

@Suite("The Mac acts on an approval one time or not at all", .timeLimit(.minutes(1)))
@MainActor
struct HostApprovalDeskTests {
    @Test("Two approvals of one request act one time [control:host-approval-once]")
    func twoApprovalsActOnce() async throws {
        let mac = ApprovalMac()
        let request = try await mac.startAsking()

        #expect(try mac.answer(request, .approved) == nil)
        #expect(try mac.answer(request, .approved) == nil)

        #expect(await mac.outcome() == .ended(.done))
        #expect(mac.acts == 1)
        #expect(mac.sent == [.approvalRequest(request), .approvalEnded(id: request.id, .done)])
        #expect(mac.lines == ["started", "done"])
    }

    @Test(
        "A refusal, a wrong answer and no answer act 0 times [control:host-approval-refusals]",
        arguments: ApprovalRefusalCase.allCases
    )
    func refusalsActZeroTimes(refusal: ApprovalRefusalCase) async throws {
        let mac = ApprovalMac()
        let request = try await mac.startAsking()

        switch refusal {
        case .denied: _ = try mac.answer(request, .denied)
        case .wrongAnswer: _ = try mac.answer(request, .approved, nonce: Data(count: 32))
        case .noAnswer:
            await mac.clock.waitForSleeps(1)
            #expect(mac.clock.pendingDeadlines == [.seconds(120)])
            mac.clock.advance(by: .seconds(120))
        case .withdrawn: mac.desk.withdraw()
        case .removedPhone:
            mac.isPaired = false
            _ = try mac.answer(request, .approved)
        }

        #expect(await mac.outcome() == .ended(refusal.end))
        #expect(mac.acts == 0)
        #expect(mac.sent.last == .approvalEnded(id: request.id, refusal.end))
        #expect(mac.lines == [refusal.line])
    }

    @Test("A right that ends while the Mac writes its log stops the act [control:host-approval-last-look]")
    func rightThatEndsDuringTheLogStopsTheAct() async throws {
        let mac = ApprovalMac()
        let permission = mac.permission
        mac.log.onReserve = { permission.end() }
        let request = try await mac.startAsking()

        _ = try mac.answer(request, .approved)

        #expect(await mac.outcome() == .ended(.withdrawn))
        #expect(mac.acts == 0)
        #expect(mac.lines == ["started", "withdrawn"])
    }

    @Test("A request that ends after its approval stays ended [control:host-approval-withdrawn-late]")
    func requestThatEndsAfterItsApprovalStaysEnded() async throws {
        let mac = ApprovalMac()
        mac.onPairingCheck = { mac.desk.withdraw() }
        let request = try await mac.startAsking()

        _ = try mac.answer(request, .approved)

        #expect(await mac.outcome() == .ended(.withdrawn))
        #expect(mac.acts == 0)

        mac.onPairingCheck = {}
        _ = try await mac.answer(mac.startAsking(), .approved)
        #expect(await mac.outcome() == .ended(.done))
        #expect(mac.acts == 1)
    }

    @Test(
        "A slow step after the approval ends in time, and the Mac acts 0 times [control:host-approval-late-act]",
        arguments: SlowStep.allCases
    )
    func slowStepEndsWithTheRequest(step: SlowStep) async throws {
        let mac = ApprovalMac()
        let hold = DispatchSemaphore(value: 0)
        let clock = mac.clock
        let isLogOpen = Mutex(false)
        switch step {
        case .pairing: mac.pairingDelay = .seconds(300)
        case .log:
            mac.log.onReserve = {
                isLogOpen.withLock { $0 = true }
                hold.wait()
            }
        case .lastMoment: mac.log.onReserve = { clock.advance(by: .seconds(121)) }
        }
        let request = try await mac.startAsking()
        _ = try mac.answer(request, .approved)
        if step != .lastMoment {
            if step == .log {
                try await waitUntilMain { isLogOpen.withLock { $0 } && clock.pendingDeadlines.count == 2 }
            } else {
                await clock.waitForSleeps(3)
            }
            clock.advance(by: .seconds(121))
        }

        #expect(await mac.outcome() == .ended(.expired))
        #expect(mac.sent.last == .approvalEnded(id: request.id, .expired))
        hold.signal()
        mac.log.onReserve = {}
        mac.pairingDelay = .zero
        try await waitUntilMain { mac.lines == (step == .pairing ? ["expired"] : ["started", "expired"]) }
        clock.advance(by: .seconds(300))
        #expect(mac.acts == 0)

        _ = try await mac.answer(mac.startAsking(), .approved)
        #expect(await mac.outcome() == .ended(.done))
        #expect(mac.acts == 1)
    }

    @Test(
        "A task that stops after the approval ends as withdrawn, not as late [control:host-approval-cancelled]",
        arguments: [SlowStep.pairing, .log]
    )
    func stoppedTaskIsNotLate(step: SlowStep) async throws {
        let mac = ApprovalMac()
        let hold = DispatchSemaphore(value: 0)
        if step == .pairing {
            mac.pairingDelay = .seconds(300)
        } else {
            mac.log.onReserve = { hold.wait() }
        }
        let request = try await mac.startAsking()
        _ = try mac.answer(request, .approved)
        await mac.clock.waitForSleeps(step == .pairing ? 3 : 2)

        mac.stopAsking()

        #expect(await mac.outcome() == .ended(.withdrawn))
        #expect(mac.sent.last == .approvalEnded(id: request.id, .withdrawn))
        hold.signal()
        try await waitUntilMain { mac.lines.last == "withdrawn" }
        #expect(mac.acts == 0)
    }

    @Test("The Mac also looks at the time after the log line [control:host-approval-last-time]")
    func lastLookAtTheTimeComesAfterTheLog() async throws {
        let mac = ApprovalMac()
        let clock = mac.clock
        let request = try await mac.startAsking()
        mac.permission.onLook { look in
            if look == 2 {
                clock.advance(by: .seconds(121))
            }
        }

        _ = try mac.answer(request, .approved)

        #expect(await mac.outcome() == .ended(.expired))
        #expect(mac.acts == 0)
        #expect(mac.lines == ["started", "expired"])
    }

    @Test("A Mac that cannot write its log does nothing [control:host-approval-log-first]")
    func macThatCannotWriteItsLogDoesNothing() async throws {
        let mac = ApprovalMac()
        mac.log.isFull = true
        let request = try await mac.startAsking()

        _ = try mac.answer(request, .approved)

        #expect(await mac.outcome() == .ended(.failed))
        #expect(mac.acts == 0)
    }

    @Test("A late answer gets the end of its own request and leaves the open one [control:host-approval-late]")
    func lateAnswerGetsItsEnd() async throws {
        let mac = ApprovalMac()
        let first = try await mac.startAsking()
        _ = try mac.answer(first, .denied)
        #expect(await mac.outcome() == .ended(.denied))
        let second = try await mac.startAsking()

        #expect(try mac.answer(first, .approved) == .expired)
        _ = try mac.answer(second, .approved)

        #expect(await mac.outcome() == .ended(.done))
        #expect(mac.acts == 1)
    }

    @Test("Each log line has the kind, the result and the phone, and no other text [control:host-approval-log]")
    func logLineHasTheKindTheResultAndThePhone() async throws {
        let mac = ApprovalMac()
        let request = try await mac.startAsking()
        _ = try mac.answer(request, .approved)
        _ = await mac.outcome()

        #expect(mac.lines == ["started", "done"])
        for entry in mac.log.entries {
            #expect(entry.action == "approval_test")
            #expect(entry.deviceName == "Owner iPhone")
            #expect(entry.peerKeyFingerprint == mac.peer.peerKeyFingerprint)
            #expect(entry.sessionID == mac.peer.sessionID.uuidString)
            #expect(entry.requestID == request.id.uuidString)
            #expect(entry.paths.isEmpty && entry.denials.isEmpty)
        }
    }
}

enum SlowStep: CaseIterable {
    case pairing
    case log
    case lastMoment
}

enum ApprovalRefusalCase: CaseIterable {
    case denied
    case wrongAnswer
    case noAnswer
    case withdrawn
    case removedPhone

    var end: ApprovalEnd {
        switch self {
        case .denied: .denied
        case .wrongAnswer: .failed
        case .noAnswer: .expired
        case .withdrawn, .removedPhone: .withdrawn
        }
    }

    var line: String {
        switch self {
        case .denied: "denied"
        case .wrongAnswer: "wrong_answer"
        case .noAnswer: "expired"
        case .withdrawn, .removedPhone: "withdrawn"
        }
    }
}

@MainActor
private final class ApprovalMac {
    let clock = HostManualClock()
    let log = ApprovalLogDouble()
    let desk: HostApprovalDesk
    let peer = SessionPeer(
        sessionID: UUID(),
        peerPublicKey: NoisePrivateKey().publicKey,
        deviceName: "Owner iPhone"
    )
    let permission = ApprovalPermission()
    var onPairingCheck: @MainActor () -> Void = {}
    var isPaired = true
    var pairingDelay = Duration.zero
    private(set) var acts = 0
    private(set) var sent: [ControlMessage] = []
    private var asking: Task<ApprovalOutcome, Never>?

    init() {
        let start = ContinuousClock.now
        desk = HostApprovalDesk(services: HostUnlockServices(unlockClock: clock, monotonicNow: { [clock] in
            start + clock.now.offset
        }))
    }

    var lines: [String] {
        log.entries.map(\.result)
    }

    func startAsking() async throws -> ApprovalRequest {
        let earlier = sent.count
        let phone = ApprovingPhone(
            peer: peer,
            auditWriter: CareAuditWriter(auditLog: log),
            isAllowed: { [permission] in permission.isAllowed },
            isPaired: { [weak self, clock] in
                self?.onPairingCheck()
                if let delay = self?.pairingDelay, delay > .zero {
                    try? await clock.sleep(for: delay)
                }
                return self?.isPaired == true
            },
            send: { [weak self] message in self?.sent.append(message) }
        )
        asking = Task {
            await desk.ask(.test, on: phone) { _ in
                self.acts += 1
                return .done
            }
        }
        try await waitUntilMain { sent.count > earlier }
        guard case let .approvalRequest(request) = sent.last else {
            throw ProtocolError.truncatedFrame
        }
        return request
    }

    func answer(
        _ request: ApprovalRequest,
        _ decision: ApprovalDecision,
        nonce: Data? = nil
    ) throws -> ApprovalEnd? {
        try desk.receive(
            ApprovalAnswer(id: request.id, nonce: nonce ?? request.nonce, decision: decision),
            from: peer
        )
    }

    func stopAsking() {
        asking?.cancel()
    }

    func outcome() async -> ApprovalOutcome? {
        await asking?.value
    }
}

private final class ApprovalPermission: Sendable {
    private struct State {
        var isOpen = true
        var looks = 0
        var onLook: @Sendable (Int) -> Void = { _ in }
    }

    private let state = Mutex(State())

    var isAllowed: Bool {
        let (looks, onLook) = state.withLock { state in
            state.looks += 1
            return (state.looks, state.onLook)
        }
        onLook(looks)
        return state.withLock { $0.isOpen }
    }

    func onLook(_ action: @escaping @Sendable (Int) -> Void) {
        state.withLock { $0.onLook = action }
    }

    func end() {
        state.withLock { $0.isOpen = false }
    }
}

final class ApprovalLogDouble: CareAuditLogging {
    private struct State {
        var entries: [CareAuditEntry] = []
        var onReserve: @Sendable () -> Void = {}
        var onComplete: @Sendable () -> Void = {}
        var onRecord: @Sendable () -> Void = {}
        var isFull = false
    }

    let protectedDirectoryPath = "/var/empty/vetro-approvals"
    private let state = Mutex(State())

    var entries: [CareAuditEntry] {
        state.withLock { $0.entries }
    }

    var onReserve: @Sendable () -> Void {
        get { state.withLock { $0.onReserve } }
        set { state.withLock { $0.onReserve = newValue } }
    }

    var onComplete: @Sendable () -> Void {
        get { state.withLock { $0.onComplete } }
        set { state.withLock { $0.onComplete = newValue } }
    }

    var onRecord: @Sendable () -> Void {
        get { state.withLock { $0.onRecord } }
        set { state.withLock { $0.onRecord = newValue } }
    }

    var isFull: Bool {
        get { state.withLock { $0.isFull } }
        set { state.withLock { $0.isFull = newValue } }
    }

    func reserveForConfirm(_ attempt: CareAuditAttempt) -> CareAuditReservationToken? {
        onReserve()
        return record(attempt) ? CareAuditReservationToken() : nil
    }

    func completeConfirm(_ attempt: CareAuditAttempt, reservation _: CareAuditReservationToken) -> Bool {
        onComplete()
        return record(attempt)
    }

    func record(_ attempt: CareAuditAttempt) -> Bool {
        onRecord()
        return state.withLock { state in
            guard !state.isFull else {
                return false
            }
            state.entries.append(makeCareAuditEntry(from: attempt, timestamp: Date()))
            return true
        }
    }
}
