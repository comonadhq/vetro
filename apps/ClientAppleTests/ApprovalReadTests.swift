import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Reading a request before Approve", .serialized, .timeLimit(.minutes(1)))
struct ApprovalReadTests {
    @Test(
        "Approve waits until the end of the text was on the screen, for each kind [control:approval-end-of-text]",
        arguments: ReadSubject.allCases
    )
    func approveWaitsForTheEnd(kind: ReadSubject) async throws {
        try await withPanel(kind.subject, at: .large, height: 700) { store, _ in
            try await waitForClientCondition(label: "a text that fits") { store.approvalCard?.isRead == true }
        }
        for height in [CGFloat(700), 510] {
            try await withPanel(kind.subject, at: .accessibility5, height: height) { store, window in
                try await waitForClientCondition(label: "the text") { window.firstScrollView != nil }
                let scroll = try #require(window.firstScrollView)
                try await waitForClientCondition(label: "a long text") { scroll.lowestOffset > 20 }
                try await Task.sleep(for: .milliseconds(500))
                #expect(store.approvalCard?.isRead == false, "\(height)")

                scroll.setContentOffset(CGPoint(x: 0, y: scroll.lowestOffset), animated: false)
                try await waitForClientCondition(timeout: .seconds(5), label: "the end") {
                    store.approvalCard?.isRead == true
                }
            }
        }
    }

    @Test(
        "When Approve turns on, the last line of the text is clear and not pale [control:approval-end-clear]",
        arguments: [
            DynamicTypeSize.large, .accessibility1
        ]
    )
    func lastLineIsClearWhenApproveIsOn(size: DynamicTypeSize) async throws {
        let command = try ReadSubject.command.subject
        var room = CGFloat.zero
        try await withPanel(command, at: size, height: 700) { _, window in
            try await waitForClientCondition(label: "the text") { window.firstScrollView != nil }
            room = try #require(window.firstScrollView).lowestOffset
        }
        try await withPanel(command, at: size, height: 700 + room - 60) { store, window in
            try await waitForClientCondition(label: "more text") { (window.firstScrollView?.lowestOffset ?? 0) > 50 }
            let scroll = try #require(window.firstScrollView)
            #expect(store.approvalCard?.isRead == false)
            while store.approvalCard?.isRead == false, scroll.contentOffset.y < scroll.lowestOffset {
                scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentOffset.y + 2), animated: false)
                try await Task.sleep(for: .milliseconds(40))
            }
            try #require(store.approvalCard?.isRead == true)
            try await Task.sleep(for: .milliseconds(300))
            let hidden = Int(max(0, scroll.lowestOffset - scroll.contentOffset.y))
            let end = Int(scroll.convert(scroll.bounds, to: window).maxY)
            let atFirst = try RenderedPixels(window).ink(inRows: end - 22 ..< end - 2)
            scroll.setContentOffset(CGPoint(x: 0, y: scroll.lowestOffset), animated: false)
            try await Task.sleep(for: .milliseconds(300))
            let atTheEnd = try RenderedPixels(window).ink(inRows: end - 22 - hidden ..< end - 2 - hidden)

            #expect(atTheEnd > 0 && Double(atFirst) > 0.95 * Double(atTheEnd), "\(atFirst) of \(atTheEnd), \(hidden)")
        }
    }

    @Test("Each part of the longest line shows at the largest text [control:approval-long-line]", arguments: [
        "a", "界", "make "
    ])
    func eachPartOfTheLongestLineShows(part: String) async throws {
        let text = String(String(repeating: part, count: ShownText.mostInOneLine).prefix(ShownText.mostInOneLine))
        let command = try ApprovalSubject.agentCommand(AgentCommand(folder: "/Users/sam", command: text))
        try await withPanel(command, at: .accessibility5, height: 874) { _, window in
            try await waitForClientCondition(label: "the text") {
                (window.firstScrollView?.lowestOffset ?? 0) > 4000
            }
            let scroll = try #require(window.firstScrollView)
            let area = scroll.convert(scroll.bounds, to: window)
            let end = scroll.lowestOffset
            #expect(part != "界" || scroll.contentSize.height * window.traitCollection.displayScale > 16384)
            for offset in stride(from: 0, to: end + 300, by: 300) {
                scroll.setContentOffset(CGPoint(x: 0, y: min(offset, end)), animated: false)
                try await Task.sleep(for: .milliseconds(100))
                let picture = try RenderedPixels(window)
                for top in stride(from: Int(area.minY), to: Int(area.maxY) - 160, by: 130) {
                    let isDrawn = (top ..< top + 130).contains { !picture.drawnColumns(atHeight: $0, by: 200).isEmpty }
                    #expect(isDrawn, "\(part) at \(offset) of \(end), row \(top)")
                }
            }
        }
    }

    private func withPanel(
        _ subject: ApprovalSubject,
        at size: DynamicTypeSize,
        height: CGFloat,
        body: @MainActor (WorkspaceStore, UIWindow) async throws -> Void
    ) async throws {
        let store = ApprovalFixture.makeConnectedStore()
        let request = try ApprovalRequest.sample(subject: subject)
        store.applyApprovalControl(.approvalRequest(request))
        store.openApproval(request.id)
        store.approvals.problem = nil
        store.approvals.canApprove = true
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: height)) { window in
            window.rootViewController = UIHostingController(
                rootView: ReadPanel(store: store, height: height).environment(\.dynamicTypeSize, size)
            )
            window.makeKeyAndVisible()
            try await body(store, window)
        }
    }
}

enum ReadSubject: CaseIterable {
    case test
    case command
    case stepByName
    case stepByAI

    var subject: ApprovalSubject {
        get throws {
            switch self {
            case .test: .test
            case .command: try .agentCommand(AgentCommand(folder: "/Users/sam/garden", command: "swift test"))
            case .stepByName, .stepByAI:
                try .askStep(AskStep(
                    app: "Film Studio", target: .sample("Next Page"), action: .press, isFoundByAI: self == .stepByAI
                ))
            }
        }
    }
}

private struct ReadPanel: View {
    let store: WorkspaceStore
    let height: CGFloat

    var body: some View {
        if let card = store.approvalCard {
            ApprovalPanelView(store: store, card: card, height: height, bottomInset: 34, trailingInset: 0)
        }
    }
}
