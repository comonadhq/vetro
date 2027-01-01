import CoreProtocol
import CryptoNoise
import Foundation

@MainActor
struct ApprovingPhone {
    let peer: SessionPeer
    let auditWriter: CareAuditWriter
    let isAllowed: @MainActor () -> Bool
    let isPaired: @MainActor () async -> Bool
    let send: @MainActor (ControlMessage) async -> Void
}

enum ApprovalNotAsked: Equatable, Sendable {
    case noDevice
    case alertNotSent
    case nobodyConnected
    case olderDevice
    case viewOnly
    case refused(ApprovalRefusal)
    case tooManyAlerts
}

enum ApprovalOutcome: Equatable, Sendable {
    case ended(ApprovalEnd)
    case notAsked(ApprovalNotAsked)
}

enum ApprovalAuditResult: Equatable, Sendable {
    case ended(ApprovalEnd)
    case wrongAnswer

    var end: ApprovalEnd {
        switch self {
        case let .ended(end): end
        case .wrongAnswer: .failed
        }
    }

    var label: String {
        switch self {
        case .ended(.done): "done"
        case .ended(.denied): "denied"
        case .ended(.expired): "expired"
        case .ended(.withdrawn): "withdrawn"
        case .ended(.changed): "changed"
        case .ended(.failed): "failed"
        case .wrongAnswer: "wrong_answer"
        }
    }
}

private enum ApprovalEvent: Sendable {
    case approved
    case refused(ApprovalAuditResult)
}

@MainActor
final class HostApprovalDesk {
    typealias IsInTime = @Sendable () -> Bool
    typealias Act = @MainActor (@escaping IsInTime) async -> ApprovalEnd
    typealias DenyAct = @MainActor (@escaping IsInTime) async -> ApprovalEnd

    private static let longestLogWait = Duration.seconds(2)

    private let nonceGenerator: @Sendable () -> Data
    private let clock: any Clock<Duration>
    let monotonicNow: @Sendable () -> ContinuousClock.Instant
    let limit: WorkLimit

    private var ledger = ApprovalLedger()
    private var events: AsyncStream<ApprovalEvent>.Continuation?
    private var openSessionID: UUID?
    private var openSubject: ApprovalSubject?
    private(set) var isWithdrawn = false

    var isAsking: Bool {
        openSessionID != nil
    }

    var isAskingMacPrompt: Bool {
        if case .macPrompt = openSubject { return true }
        return false
    }

    init(services: HostUnlockServices) {
        nonceGenerator = services.nonceGenerator ?? HostUnlockPasswordTyper.generateNonce
        clock = services.unlockClock
        monotonicNow = services.monotonicNow
        limit = WorkLimit(clock: services.unlockClock, now: services.monotonicNow)
    }

    func ask(
        _ subject: ApprovalSubject,
        on phone: ApprovingPhone,
        within time: Duration = .seconds(120),
        requestID: UUID = UUID(),
        onDeny: DenyAct? = nil,
        act: Act
    ) async -> ApprovalOutcome {
        let seconds = UInt8(clamping: time.components.seconds)
        guard let request = try? ApprovalRequest(
            id: requestID,
            nonce: nonceGenerator(),
            secondsLeft: min(seconds, ApprovalRequest.secondsRange.upperBound),
            subject: subject
        ) else {
            return .ended(.failed)
        }
        let start = monotonicNow()
        let endsAt = start + .seconds(Int64(request.secondsLeft))
        do {
            try ledger.open(request, for: phone.peer.holder, at: start)
        } catch {
            return .notAsked(.refused(error))
        }
        let (stream, continuation) = AsyncStream.makeStream(
            of: ApprovalEvent.self,
            bufferingPolicy: .bufferingOldest(1)
        )
        events = continuation
        openSessionID = phone.peer.sessionID
        openSubject = subject
        isWithdrawn = false
        let timer = expire(continuation, after: .seconds(Int64(request.secondsLeft)))
        defer {
            timer.cancel()
            events = nil
            openSessionID = nil
            openSubject = nil
            ledger.close(request.id)
        }
        await phone.send(.approvalRequest(request))
        var answers = stream.makeAsyncIterator()
        let end: ApprovalEnd = switch await answers.next() {
        case .approved: await runPhysicalAction(on: request, phone: phone, until: endsAt, successEnd: .done, act: act)
        case .refused(.ended(.denied)): await denyOnce(on: request, phone: phone, until: endsAt, onDeny: onDeny)
        case let .refused(result): await record(result, of: request, phone: phone)
        case nil: await record(.ended(.withdrawn), of: request, phone: phone)
        }
        await phone.send(.approvalEnded(id: request.id, end))
        return .ended(end)
    }

    func receive(_ answer: ApprovalAnswer, from peer: SessionPeer) -> ApprovalEnd? {
        switch ledger.take(answer, from: peer.holder, at: monotonicNow()) {
        case .approved: events?.yield(.approved)
        case .denied: events?.yield(.refused(.ended(.denied)))
        case .expired: events?.yield(.refused(.ended(.expired)))
        case .wrongAnswer: events?.yield(.refused(.wrongAnswer))
        case .answeredBefore: break
        case .notOpen: return .expired
        }
        return nil
    }

    func withdraw(forSession sessionID: UUID? = nil) {
        guard let openSessionID, sessionID == nil || sessionID == openSessionID else {
            return
        }
        isWithdrawn = true
        events?.yield(.refused(.ended(.withdrawn)))
    }

    private func expire(
        _ events: AsyncStream<ApprovalEvent>.Continuation,
        after time: Duration
    ) -> Task<Void, Never> {
        let clock = clock
        return Task {
            guard await (try? sleepPowerClock(on: clock, duration: time)) != nil else {
                return
            }
            events.yield(.refused(.ended(.expired)))
        }
    }

    private func denyOnce(
        on request: ApprovalRequest,
        phone: ApprovingPhone,
        until endsAt: ContinuousClock.Instant,
        onDeny: DenyAct?
    ) async -> ApprovalEnd {
        guard let onDeny else {
            return await record(.ended(.denied), of: request, phone: phone)
        }
        return await runPhysicalAction(
            on: request,
            phone: phone,
            until: endsAt,
            successEnd: .denied,
            act: onDeny
        )
    }

    private func runPhysicalAction(
        on request: ApprovalRequest,
        phone: ApprovingPhone,
        until endsAt: ContinuousClock.Instant,
        successEnd: ApprovalEnd,
        act: Act
    ) async -> ApprovalEnd {
        guard let isPaired = await limit.value(until: endsAt, of: phone.isPaired) else {
            return await record(.ended(endWithNoValue), of: request, phone: phone)
        }
        guard isPaired, isStillAllowed(on: phone) else {
            return await record(.ended(.withdrawn), of: request, phone: phone)
        }
        let writer = phone.auditWriter
        let started = line(.started, request, phone)
        let reserving = Task { await writer.reserveForConfirm(started) }
        guard let answer = await limit.value(until: endsAt, of: { await reserving.value }) else {
            let end = endWithNoValue
            let unused = line(.approval(.ended(end)), request, phone)
            Task {
                if let late = await reserving.value {
                    _ = await writer.completeConfirm(unused, reservation: late)
                }
            }
            return end
        }
        guard let reservation = answer else {
            return .failed
        }
        let rawEnd = await lastLook(on: phone, until: endsAt, act: act)
        let end: ApprovalEnd = rawEnd == .done ? successEnd : rawEnd
        let finished = line(.approval(.ended(end)), request, phone)
        await waitForLog { await writer.completeConfirm(finished, reservation: reservation) }
        return end
    }

    private func lastLook(
        on phone: ApprovingPhone,
        until endsAt: ContinuousClock.Instant,
        act: Act
    ) async -> ApprovalEnd {
        let now = monotonicNow
        guard isStillAllowed(on: phone), !Task.isCancelled else {
            return .withdrawn
        }
        return now() <= endsAt ? await act { now() <= endsAt } : .expired
    }

    private var endWithNoValue: ApprovalEnd {
        Task.isCancelled ? .withdrawn : .expired
    }

    func waitForLog(_ write: @escaping @MainActor () async -> Bool) async {
        _ = await limit.value(until: monotonicNow() + Self.longestLogWait, of: write)
    }

    private func isStillAllowed(on phone: ApprovingPhone) -> Bool {
        !isWithdrawn && phone.isAllowed()
    }

    private func record(
        _ result: ApprovalAuditResult,
        of request: ApprovalRequest,
        phone: ApprovingPhone
    ) async -> ApprovalEnd {
        let writer = phone.auditWriter
        let refused = line(.approval(result), request, phone)
        await waitForLog { await writer.record(refused) }
        return result.end
    }

    private func line(
        _ outcome: CareAuditOutcome,
        _ request: ApprovalRequest,
        _ phone: ApprovingPhone
    ) -> CareAuditAttempt {
        CareAuditAttempt(
            deviceName: phone.peer.deviceName,
            peerKeyFingerprint: phone.peer.peerKeyFingerprint,
            sessionID: phone.peer.sessionID,
            requestID: request.id,
            auditAction: .approval(request.subject),
            paths: request.subject.place.map { [$0] } ?? [],
            outcome: outcome
        )
    }
}
