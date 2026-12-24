import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

extension DirectPictureTouchTests {
    @Test("An open approval panel sends no key, tap or drag to the Mac [control:approval-panel-input]")
    func openPanelSendsNoInput() async throws {
        let (store, transport) = try await makeConnectedStore(pauseFirstInput: false)
        defer { Task { await store.disconnect(reason: "test complete") } }
        let request = try ApprovalRequest.sample()
        store.applyApprovalControl(.approvalRequest(request))

        await store.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])
        await store.handlePhysicalKeyUp(hidUsageCode: 0x04, modifiers: [])
        let typedBeforeReview = await transport.sentInputEvents.count
        #expect(typedBeforeReview == 2)

        store.openApproval(request.id)
        await store.handlePhysicalKeyDown(hidUsageCode: 0x05, modifiers: [])
        let view = IndirectPointerCaptureUIView(store: store)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let finger = SyntheticDirectTouch(location: CGPoint(x: 40, y: 90))
        view.touchesBegan([finger], with: nil)
        finger.location = CGPoint(x: 160, y: 90)
        view.touchesMoved([finger], with: nil)
        view.touchesEnded([finger], with: nil)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.count == typedBeforeReview)

        store.leaveApproval(request.id)
        await store.reconcileWorkspaceFocus(pauseReason: .modalPresented)
        await store.handlePhysicalKeyDown(hidUsageCode: 0x06, modifiers: [])
        #expect(await transport.sentInputEvents.count == typedBeforeReview + 1)
    }

    @Test("A key that a person holds goes up when the panel opens [control:approval-panel-held-key]")
    func heldKeyGoesUp() async throws {
        let (store, transport) = try await makeConnectedStore(pauseFirstInput: false)
        defer { Task { await store.disconnect(reason: "test complete") } }
        let request = try ApprovalRequest.sample()
        store.applyApprovalControl(.approvalRequest(request))
        await store.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])

        store.openApproval(request.id)
        await store.sendQueueTail?.value

        let last = try #require(await transport.sentInputEvents.last)
        guard case .key(_, isDown: false, _) = last else {
            Issue.record("The key stayed down: \(last)")
            return
        }
    }
}

@Suite("Approval panel on the screen", .serialized)
@MainActor
struct ApprovalPanelTests {
    @Test("Approved and Denied close the panel when the Mac ended the request [control:approval-short-result]")
    func shortResultsClose() async throws {
        for end in [ApprovalEnd.done, .denied] {
            let (store, card) = try openPanel()
            try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 560)) { window in
                window.rootViewController = UIHostingController(rootView: LivePanel(store: store))
                window.makeKeyAndVisible()
                store.applyApprovalControl(.approvalEnded(id: card.id, end))
                let limit = ContinuousClock.now + .seconds(20)
                while store.approvalCard != nil, limit > .now {
                    try await Task.sleep(for: .milliseconds(50))
                }
            }
            #expect(store.approvalCard == nil, "\(end)")
        }
    }

    @Test(
        "Each end has its own words, and an unknown result never says that nothing happened [control:approval-words]",
        arguments: ResultWords.all
    )
    private func eachEndHasItsWords(words: ResultWords) throws {
        let card = try ApprovalCard.sample(in: words.phase)
        let result = try #require(card.result(on: "Studio Mac"))

        #expect(result.title.key == words.title)
        #expect(result.sentence.key == words.sentence)
        #expect(card.closesByItself == words.closes)
    }

    @Test(
        "At the largest text on the smallest iPhone, both answers show with no scroll [control:approval-large-answers]"
    )
    func bothAnswersShowAtTheLargestText() async throws {
        let (store, card) = try openPanel()
        let view = ApprovalPanelView(store: store, card: card, bottomInset: 0, trailingInset: 0)
            .environment(\.dynamicTypeSize, .accessibility5)

        let lines = try await recognizeRenderedLines(in: view, size: CGSize(width: 375, height: 647), style: .light)
        let lowerHalf = lines.filter { $0.midYFromTop > 0.5 }.map(\.text)

        #expect(lowerHalf.contains { $0.contains("Approve") }, "\(lines)")
        #expect(lowerHalf.contains { $0.contains("Deny") }, "\(lines)")
    }

    @Test("The strip names the Mac and the kind, and it holds no answer [control:approval-strip-no-answer]")
    func stripHoldsNoAnswer() async throws {
        let store = ApprovalFixture.makeConnectedStore()
        let request = try ApprovalRequest.sample()
        store.applyApprovalControl(.approvalRequest(request))
        let card = try #require(store.approvalCard)

        let lines = try await recognizeRenderedLines(
            in: ApprovalStripView(store: store, card: card).environment(\.dynamicTypeSize, .xxxLarge),
            size: CGSize(width: 402, height: 120),
            style: .light
        )
        let text = lines.map(\.text).joined(separator: " ")

        #expect(text.contains("Studio Mac asks"), "\(text)")
        #expect(text.contains("Test request"), "\(text)")
        #expect(text.contains("Review"), "\(text)")
        #expect(!text.contains("Approve") && !text.contains("Deny"), "\(text)")
    }

    private func openPanel() throws -> (WorkspaceStore, ApprovalCard) {
        let store = ApprovalFixture.makeConnectedStore()
        let request = try ApprovalRequest.sample()
        store.applyApprovalControl(.approvalRequest(request))
        store.openApproval(request.id)
        store.approvals.problem = nil
        store.approvals.canApprove = true
        return try (store, #require(store.approvalCard))
    }
}

private struct ResultWords: Sendable {
    let phase: ApprovalCardPhase
    let title: String
    let sentence: String
    var closes = false

    private static let nothing = "Nothing happened on %@."

    static let all = [
        Self(phase: .ended(.done), title: "Approved", sentence: "The test worked. %@ has your answer.", closes: true),
        Self(phase: .ended(.denied), title: "Denied", sentence: nothing, closes: true),
        Self(phase: .waitingForMac(.denied), title: "Denied", sentence: nothing),
        Self(phase: .ended(.expired), title: "Time Ran Out", sentence: nothing),
        Self(phase: .ended(.withdrawn), title: "The Request Ended", sentence: nothing),
        Self(
            phase: .ended(.changed),
            title: "The Request Changed",
            sentence: "Something changed on %@, so it did nothing."
        ),
        Self(
            phase: .ended(.failed),
            title: "The Mac Could Not Finish",
            sentence: "Look at %@ before you try again."
        ),
        Self(
            phase: .unknownResult,
            title: "No Result",
            sentence: "The connection ended after your answer. Look at %@ to see what happened."
        )
    ]
}

private struct LivePanel: View {
    let store: WorkspaceStore

    var body: some View {
        if let card = store.approvalCard {
            ApprovalPanelView(store: store, card: card, bottomInset: 34, trailingInset: 0)
        }
    }
}

private extension ApprovalCard {
    static func sample(in phase: ApprovalCardPhase) throws -> Self {
        var inbox = ApprovalInbox()
        let request = try ApprovalRequest.sample()
        inbox.receive(request, at: .now)
        switch phase {
        case let .ended(end):
            inbox.receiveEnd(of: request.id, end)
        case let .waitingForMac(decision):
            _ = inbox.startCheck(of: request.id, at: .now)
            _ = inbox.prepareAnswer(to: request.id, decision, at: .now)
            _ = inbox.startSending(request.id, at: .now)
        case .unknownResult:
            _ = inbox.startCheck(of: request.id, at: .now)
            _ = inbox.prepareAnswer(to: request.id, .approved, at: .now)
            _ = inbox.startSending(request.id, at: .now)
            inbox.endSession()
        case .asking, .checkingPerson, .queued:
            break
        }
        return try #require(inbox.shown)
    }
}

extension ApprovalRequest {
    static func sample(seconds: UInt8 = 120) throws -> Self {
        try Self(
            id: UUID(),
            nonce: Data(repeating: 0x42, count: nonceByteCount),
            secondsLeft: seconds,
            subject: .test
        )
    }
}
