import CoreProtocol
import Foundation
import Testing

@Suite("Approval Inbox Tests")
struct ApprovalInboxTests {
    private let start = ContinuousClock.now

    @Test("A new request never takes the place of the one on the screen [control:approval-no-swap]")
    func newRequestWaitsBehindTheShownOne() throws {
        var inbox = ApprovalInbox()
        let first = try request()
        let second = try request()
        inbox.receive(first, at: start)
        inbox.receiveEnd(of: first.id, .expired)
        #expect(!inbox.isWaitingForAnswer)
        inbox.receive(second, at: start)

        #expect(inbox.shown?.id == first.id)
        #expect(inbox.hasNext && inbox.isWaitingForAnswer)
        #expect(inbox.startCheck(of: first.id, at: start) == nil)

        inbox.close(first.id, at: start)
        #expect(inbox.shown?.id == second.id)
        #expect(inbox.shown?.phase == .asking)
    }

    @Test("An approval needs a finished check of the person [control:approval-needs-check]")
    func approvalNeedsACheck() throws {
        var inbox = ApprovalInbox()
        let request = try request()
        inbox.receive(request, at: start)
        inbox.noteEndWasSeen(of: request.id)

        #expect(inbox.prepareAnswer(to: request.id, .approved, at: start) == nil)
        #expect(inbox.startCheck(of: request.id, at: start) == request)
        #expect(inbox.startCheck(of: request.id, at: start) == nil)

        let answer = inbox.prepareAnswer(to: request.id, .approved, at: start)
        #expect(try answer == ApprovalAnswer(id: request.id, nonce: request.nonce, decision: .approved))
        #expect(inbox.prepareAnswer(to: request.id, .denied, at: start) == nil)
    }

    @Test("Each approval needs the end of its text, and a denial does not [control:approval-read-first]")
    func approvalNeedsReading() throws {
        let target = try AskTarget(
            name: "Next Page",
            kind: .button,
            frame: PictureFrame(x: 100, y: 100, width: 900, height: 400),
            isInWebPage: false
        )
        let prompt = try MacPromptApproval(
            prompt: .permission,
            title: "“Terminal” would like to access files in your Desktop folder.",
            message: "",
            allowLabel: "Allow",
            denyLabel: "Don’t Allow"
        )
        for subject in try [
            ApprovalSubject.test,
            .agentCommand(AgentCommand(folder: "/a", command: "ls")),
            .askStep(AskStep(app: "Letter", target: target, action: .press, isFoundByAI: false)),
            .askStep(AskStep(app: "Letter", target: target, action: .press, isFoundByAI: true)),
            .macPrompt(prompt)
        ] {
            var inbox = ApprovalInbox()
            let request = try request(subject: subject)
            inbox.receive(request, at: start)
            var unread = inbox

            #expect(inbox.shown?.isRead == false, "\(subject)")
            #expect(inbox.startCheck(of: request.id, at: start) == nil, "\(subject)")
            #expect(unread.prepareAnswer(to: request.id, .denied, at: start)?.decision == .denied)

            inbox.noteEndWasSeen(of: UUID())
            #expect(inbox.startCheck(of: request.id, at: start) == nil, "\(subject)")
            inbox.noteEndWasSeen(of: request.id)
            #expect(inbox.startCheck(of: request.id, at: start) == request, "\(subject)")
        }
    }

    @Test("A failed check keeps the request open for another try or a denial [control:approval-try-again]")
    func failedCheckKeepsTheRequest() throws {
        var inbox = ApprovalInbox()
        let request = try request()
        inbox.receive(request, at: start)
        inbox.noteEndWasSeen(of: request.id)
        _ = inbox.startCheck(of: request.id, at: start)

        inbox.returnToAsking(request.id)

        #expect(inbox.shown?.phase == .asking)
        #expect(inbox.prepareAnswer(to: request.id, .denied, at: start)?.decision == .denied)
    }

    @Test("The phone stops 2 seconds before the Mac, and a sent answer waits for it [control:approval-phone-time]")
    func timeEndsOnlyAnOpenQuestion() throws {
        let request = try request(seconds: 20)
        let end = start + .seconds(18)

        var open = ApprovalInbox()
        open.receive(request, at: start)
        open.passTime(to: end - .nanoseconds(1))
        #expect(open.shown?.phase == .asking)
        #expect(open.startCheck(of: request.id, at: end) == nil)
        open.passTime(to: end)
        #expect(open.shown?.phase == .ended(.expired))

        var sent = sentInbox(request, .approved)
        sent.passTime(to: end)
        #expect(sent.shown?.phase == .waitingForMac(.approved))
        sent.receiveEnd(of: request.id, .done)
        #expect(sent.shown?.phase == .ended(.done))
    }

    @Test("A lost Session says what the phone knows and no more [control:approval-lost-session]")
    func lostSessionSaysWhatThePhoneKnows() throws {
        let request = try request()
        var open = ApprovalInbox()
        open.receive(request, at: start)
        open.endSession()
        #expect(open.shown?.phase == .ended(.withdrawn))

        var approved = sentInbox(request, .approved)
        approved.endSession()
        #expect(approved.shown?.phase == .unknownResult)

        var denied = sentInbox(request, .denied)
        denied.endSession()
        #expect(denied.shown?.phase == .ended(.denied))
    }

    @Test("An answer in the send queue goes away with its request [control:approval-queue]")
    func queuedAnswerGoesAway() throws {
        let request = try request()
        var inbox = ApprovalInbox()
        inbox.receive(request, at: start)
        inbox.noteEndWasSeen(of: request.id)
        _ = inbox.startCheck(of: request.id, at: start)
        _ = inbox.prepareAnswer(to: request.id, .approved, at: start)

        var ended = inbox
        ended.receiveEnd(of: request.id, .withdrawn)
        #expect(ended.startSending(request.id, at: start) == false)
        #expect(ended.shown?.phase == .ended(.withdrawn))

        var late = inbox
        #expect(late.startSending(request.id, at: start + .seconds(120)) == false)
        #expect(late.shown?.phase == .ended(.expired))

        var lost = inbox
        lost.endSession()
        #expect(lost.shown?.phase == .ended(.withdrawn))

        #expect(inbox.startSending(request.id, at: start) == true)
        #expect(inbox.startSending(request.id, at: start) == false)
    }

    @Test("An open request stays until it ends, and a request that ended behind it never shows")
    func openRequestStays() throws {
        var inbox = ApprovalInbox()
        let first = try request()
        let second = try request()
        inbox.receive(first, at: start)
        inbox.close(first.id, at: start)
        #expect(inbox.shown?.id == first.id)

        inbox.receiveEnd(of: first.id, .denied)
        inbox.receive(second, at: start)
        inbox.receiveEnd(of: second.id, .expired)
        inbox.close(first.id, at: start)
        #expect(inbox.shown == nil)
    }

    @Test("The shown and the next request are open until each one ends [control:approval-open-ids]")
    func openIDsHoldEachRequestThatStillWaits() throws {
        var inbox = ApprovalInbox()
        #expect(inbox.openIDs.isEmpty)
        let (first, second) = try (request(), request())
        inbox.receive(first, at: start)
        inbox.receive(second, at: start)
        #expect(inbox.openIDs == [first.id, second.id])

        inbox.receiveEnd(of: first.id, .denied)
        #expect(inbox.shown?.id == first.id)
        #expect(inbox.openIDs == [second.id])

        inbox.receiveEnd(of: second.id, .withdrawn)
        #expect(inbox.openIDs.isEmpty)
        #expect(sentInbox(first, .approved).openIDs == [first.id])
    }

    private func sentInbox(_ request: ApprovalRequest, _ decision: ApprovalDecision) -> ApprovalInbox {
        var inbox = ApprovalInbox()
        inbox.receive(request, at: start)
        inbox.noteEndWasSeen(of: request.id)
        _ = inbox.startCheck(of: request.id, at: start)
        _ = inbox.prepareAnswer(to: request.id, decision, at: start)
        #expect(inbox.startSending(request.id, at: start) == true)
        #expect(inbox.shown?.phase == .waitingForMac(decision))
        return inbox
    }

    private func request(seconds: UInt8 = 120, subject: ApprovalSubject = .test) throws -> ApprovalRequest {
        try ApprovalRequest(
            id: UUID(),
            nonce: Data((0 ..< 32).map { _ in UInt8.random(in: 0 ... 255) }),
            secondsLeft: seconds,
            subject: subject
        )
    }
}
