import CoreProtocol
import Foundation
import Testing

@Suite("Approval Ledger Tests")
struct ApprovalLedgerTests {
    private let start = ContinuousClock.now
    private let phone = ChallengeHolder(sessionID: UUID(), peerKeyHex: "aa")

    @Test("The first answer to a request is the only one that counts [control:approval-one-answer]")
    func firstAnswerIsTheOnlyOne() throws {
        for (decision, verdict) in [
            (ApprovalDecision.approved, ApprovalVerdict.approved), (.denied, .denied)
        ] {
            var ledger = ApprovalLedger()
            let request = try request()
            try ledger.open(request, for: phone, at: start)

            #expect(try ledger.take(answer(to: request, decision), from: phone, at: start) == verdict)
            #expect(try ledger.take(answer(to: request, .approved), from: phone, at: start) == .answeredBefore)
            ledger.close(request.id)
            #expect(try ledger.take(answer(to: request, .approved), from: phone, at: start) == .notOpen)
        }
    }

    @Test("A wrong value, phone or Session ends the request with no approval [control:approval-wrong-answer]")
    func wrongAnswerEndsTheRequest() throws {
        let request = try request()
        let forged = try ApprovalAnswer(id: request.id, nonce: Data(repeating: 1, count: 32), decision: .approved)
        let right = try answer(to: request, .approved)
        let otherSession = ChallengeHolder(sessionID: UUID(), peerKeyHex: "aa")
        let otherPhone = ChallengeHolder(sessionID: phone.sessionID, peerKeyHex: "bb")

        for (wrong, sender) in [(forged, phone), (right, otherSession), (right, otherPhone)] {
            var ledger = ApprovalLedger()
            try ledger.open(request, for: phone, at: start)
            #expect(ledger.take(wrong, from: sender, at: start) == .wrongAnswer)
            #expect(ledger.take(right, from: phone, at: start) == .answeredBefore)
        }
    }

    @Test("A late answer to an earlier request leaves the next one open [control:approval-late-answer]")
    func lateAnswerLeavesTheNextRequest() throws {
        var ledger = ApprovalLedger()
        let first = try request()
        let second = try request()
        try ledger.open(first, for: phone, at: start)
        ledger.close(first.id)
        try ledger.open(second, for: phone, at: start)

        #expect(try ledger.take(answer(to: first, .denied), from: phone, at: start) == .notOpen)
        ledger.close(first.id)
        #expect(ledger.openRequestID == second.id)
        #expect(try ledger.take(answer(to: second, .approved), from: phone, at: start) == .approved)
    }

    @Test("An approval after the time of the request does not count [control:approval-expired]")
    func lateApprovalDoesNotCount() throws {
        for (seconds, verdict) in [(Int64(20), ApprovalVerdict.approved), (21, .expired)] {
            var ledger = ApprovalLedger()
            let request = try request(seconds: 20)
            try ledger.open(request, for: phone, at: start)
            #expect(
                try ledger.take(answer(to: request, .approved), from: phone, at: start + .seconds(seconds)) == verdict
            )
        }
    }

    @Test("One request is open until it closes, also while the Mac acts [control:approval-one-open]")
    func oneRequestIsOpen() throws {
        var ledger = ApprovalLedger()
        let first = try request()
        let second = try request()
        try ledger.open(first, for: phone, at: start)
        #expect(throws: ApprovalRefusal.busy) { try ledger.open(second, for: phone, at: start) }

        _ = try ledger.take(answer(to: first, .approved), from: phone, at: start)
        #expect(throws: ApprovalRefusal.busy) { try ledger.open(second, for: phone, at: start) }

        ledger.close(first.id)
        try ledger.open(second, for: phone, at: start)
        #expect(ledger.openRequestID == second.id)
    }

    @Test("Ten requests in a minute are the most [control:approval-rate]")
    func tenRequestsInAMinute() throws {
        var ledger = ApprovalLedger()
        for second in 0 ..< 10 {
            let request = try request()
            try ledger.open(request, for: phone, at: start + .seconds(second))
            ledger.close(request.id)
        }
        let next = try request()

        #expect(throws: ApprovalRefusal.tooMany) { try ledger.open(next, for: phone, at: start + .seconds(59)) }
        try ledger.open(next, for: phone, at: start + .seconds(60))
        #expect(ledger.openRequestID == next.id)
    }

    private func request(seconds: UInt8 = 120) throws -> ApprovalRequest {
        try ApprovalRequest(
            id: UUID(),
            nonce: Data((0 ..< 32).map { _ in UInt8.random(in: 0 ... 255) }),
            secondsLeft: seconds,
            subject: .test
        )
    }

    private func answer(to request: ApprovalRequest, _ decision: ApprovalDecision) throws -> ApprovalAnswer {
        try ApprovalAnswer(id: request.id, nonce: request.nonce, decision: decision)
    }
}
