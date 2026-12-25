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
        let view = ApprovalPanelView(store: store, card: card, height: 647, bottomInset: 0, trailingInset: 0)
            .environment(\.dynamicTypeSize, .accessibility5)

        let lines = try await recognizeRenderedLines(in: view, size: CGSize(width: 375, height: 647), style: .light)
        let lowerHalf = lines.filter { $0.midYFromTop > 0.5 }.map(\.text)

        #expect(lowerHalf.contains { $0.contains("Approve") }, "\(lines)")
        #expect(lowerHalf.contains { $0.contains("Deny") }, "\(lines)")
    }

    @Test(
        "At the large accessibility sizes, the reason for no Approve is beside Deny [control:approval-large-reason]",
        arguments: [DynamicTypeSize.accessibility3, .accessibility5]
    )
    func reasonShowsWithTheAnswers(size: DynamicTypeSize) async throws {
        let (store, card) = try openPanel()
        store.approvals.problem = PairingBiometrics.changed.approvalRefusal
        store.approvals.canApprove = false
        let view = ApprovalPanelView(store: store, card: card, height: 700, bottomInset: 34, trailingInset: 0)
            .environment(\.dynamicTypeSize, size)

        let lines = try await recognizeRenderedLines(in: view, size: CGSize(width: 402, height: 700), style: .light)
        let text = lines.map(\.text).joined(separator: " ")

        #expect(text.contains("Pair this Mac again"), "\(text)")
        #expect(text.contains("You can deny"), "\(text)")
        #expect(text.contains("Deny"), "\(text)")
    }

    @Test("The lock page says that a Mac waits, also behind an old result [control:approval-lock-page]")
    func lockPageSaysThatAMacWaits() async throws {
        let (store, card) = try openPanel()
        store.applyApprovalControl(.approvalEnded(id: card.id, .expired))
        for waits in [false, true] {
            if waits {
                try store.applyApprovalControl(.approvalRequest(.sample()))
            }
            let text = try await recognizeRenderedLines(
                in: PrivacyLockOverlayView(store: store), size: CGSize(width: 402, height: 874), style: .light
            ).map(\.text).joined(separator: " ")
            #expect(text.contains("Vetro Locked"), "\(text)")
            #expect(text.contains("A Mac waits") == waits, "\(text)")
        }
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

    @Test("A short command can be approved at once, and a long one after its last line [control:approval-command-end]")
    func longCommandNeedsItsLastLine() async throws {
        let long = (1 ... 60).map { "echo line \($0)" }.joined(separator: "\n")
        let middle = (1 ... 9).map { "echo line \($0)" }.joined(separator: "\n")
        try await withLivePanel(showing: "ls") { store, _ in
            try await waitForClientCondition(timeout: .seconds(20)) { store.approvalCard?.isRead == true }
        }
        for (command, size) in [(long, DynamicTypeSize.large), (middle, .accessibility1)] {
            try await withLivePanel(showing: command, at: size) { store, window in
                try await waitForClientCondition(timeout: .seconds(20)) { window.firstScrollView != nil }
                let scroll = try #require(window.firstScrollView)
                try await waitForClientCondition { scroll.contentSize.height > scroll.bounds.height }
                try await Task.sleep(for: .milliseconds(500))
                #expect(store.approvalCard?.isRead == false)
                let end = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
                try #require(end > 0)
                if command == long {
                    scroll.setContentOffset(CGPoint(x: 0, y: end / 2), animated: false)
                    try await Task.sleep(for: .milliseconds(300))
                    #expect(store.approvalCard?.isRead == false)
                }
                scroll.setContentOffset(CGPoint(x: 0, y: end), animated: false)
                try await waitForClientCondition(timeout: .seconds(20)) { store.approvalCard?.isRead == true }
            }
        }
    }

    @Test("The panel shows the folder, each line and a mark for a hidden character [control:approval-command-text]")
    func panelShowsTheWholeCommand() async throws {
        let command = "make build\necho 'a\u{202E}b' > notes.txt"
        let subject = try ApprovalSubject.agentCommand(AgentCommand(folder: "/Users/sam/garden", command: command))
        let (store, card) = try openPanel(for: subject)

        let lines = try await recognizeRenderedLines(
            in: ApprovalPanelView(store: store, card: card, height: 700, bottomInset: 0, trailingInset: 0),
            size: CGSize(width: 402, height: 700),
            style: .light
        )
        let text = lines.map(\.text).joined(separator: "\n")

        #expect(text.contains("/Users/sam/garden"), "\(text)")
        #expect(text.contains("build"), "\(text)")
        #expect(text.contains("202E"), "\(text)")
        #expect(text.contains("notes.txt"), "\(text)")
    }

    @Test("On a low screen with large text, the answers scroll with the command [control:approval-command-low-screen]")
    func lowScreenShowsTheCommand() async throws {
        let subject = try ApprovalSubject.agentCommand(AgentCommand(folder: "/Users/sam/garden", command: "deploynow"))
        let (store, card) = try openPanel(for: subject)
        let view = ApprovalPanelView(store: store, card: card, height: 390, bottomInset: 21, trailingInset: 0)

        for (size, showsAnswers) in [(DynamicTypeSize.large, true), (.xxxLarge, false)] {
            let text = try await recognizeRenderedLines(
                in: view.environment(\.dynamicTypeSize, size),
                size: CGSize(width: 330, height: 390),
                style: .light
            ).map(\.text).joined(separator: "\n")
            #expect(text.contains("Deny") == showsAnswers, "\(size) \(text)")
        }
    }

    @Test("The phone adds no hyphen at the end of a row", arguments: [DynamicTypeSize.large, .accessibility3])
    func longWordGetsNoHyphen(size: DynamicTypeSize) async throws {
        let line = ShownText(String(repeating: "customerdocuments", count: 4)).lines[0]
        let rows = try await recognizeRenderedLines(
            in: ApprovalExactLine(line: line).environment(\.dynamicTypeSize, size),
            size: CGSize(width: 346, height: 500),
            style: .light
        ).map(\.text)

        #expect(rows.count > 1)
        #expect(rows.allSatisfy { !$0.contains("-") }, "\(rows)")
    }

    @Test("A space at the end of a row shows [control:approval-command-rows]")
    func spaceAtTheEndOfARowShows() throws {
        func picture(_ text: String) throws -> Data {
            let line = ApprovalExactLine(line: ShownText(text).lines[0]).frame(width: 346)
            return try #require(ImageRenderer(content: line).uiImage?.pngData())
        }
        let folder = "rm -rf /Users/sam/Projects/garden/"

        #expect(try picture(folder + "build-cache") != picture(folder + " build-cache"))
        #expect(try picture(folder + "build-cache") == picture(folder + "build-cache"))
    }

    @Test("The strip never shows the command [control:approval-command-strip]")
    func stripHidesTheCommand() async throws {
        let store = ApprovalFixture.makeConnectedStore()
        let subject = try ApprovalSubject.agentCommand(AgentCommand(folder: "/Users/sam/garden", command: "deploy now"))
        try store.applyApprovalControl(.approvalRequest(.sample(subject: subject)))
        let card = try #require(store.approvalCard)

        let text = try await recognizeRenderedLines(
            in: ApprovalStripView(store: store, card: card).environment(\.dynamicTypeSize, .xxxLarge),
            size: CGSize(width: 402, height: 120),
            style: .light
        ).map(\.text).joined(separator: " ")

        #expect(text.contains("Run a command"), "\(text)")
        #expect(!text.contains("deploy") && !text.contains("garden"), "\(text)")
    }

    @Test("After an end with no approval, the phone names no result of a command [control:approval-command-ended]")
    func endWithNoApprovalNamesNoResult() throws {
        let subject = try ApprovalSubject.agentCommand(AgentCommand(folder: "/", command: "ls"))
        let noApproval = "This phone sent no approval. Look at %@ to see what happened."
        for (end, sentence) in [
            (ApprovalEnd.withdrawn, "The agent does not wait any more. Look at %@ to see what happened."),
            (.expired, "The agent got no approval in time. Look at %@ to see what happened."),
            (.denied, noApproval)
        ] {
            var inbox = ApprovalInbox()
            let request = try ApprovalRequest.sample(subject: subject)
            inbox.receive(request, at: .now)
            inbox.receiveEnd(of: request.id, end)

            #expect(try #require(inbox.shown?.result(on: "Studio Mac")).sentence.key == sentence)
        }
    }

    private func withLivePanel(
        showing command: String,
        at size: DynamicTypeSize = .large,
        body: @MainActor (WorkspaceStore, UIWindow) async throws -> Void
    ) async throws {
        let subject = try ApprovalSubject.agentCommand(AgentCommand(folder: "/Users/sam", command: command))
        let (store, card) = try openPanel(for: subject)
        #expect(card.isRead == false)
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 560)) { window in
            window.rootViewController = UIHostingController(
                rootView: LivePanel(store: store).environment(\.dynamicTypeSize, size)
            )
            window.makeKeyAndVisible()
            try await body(store, window)
        }
    }

    private func openPanel(for subject: ApprovalSubject = .test) throws -> (WorkspaceStore, ApprovalCard) {
        let store = ApprovalFixture.makeConnectedStore()
        let request = try ApprovalRequest.sample(subject: subject)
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
            ApprovalPanelView(store: store, card: card, height: 560, bottomInset: 34, trailingInset: 0)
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

private extension UIView {
    var firstScrollView: UIScrollView? {
        self as? UIScrollView ?? subviews.lazy.compactMap(\.firstScrollView).first
    }
}

extension ApprovalRequest {
    static func sample(seconds: UInt8 = 120, subject: ApprovalSubject = .test) throws -> Self {
        try Self(
            id: UUID(),
            nonce: Data(repeating: 0x42, count: nonceByteCount),
            secondsLeft: seconds,
            subject: subject
        )
    }
}
