import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Messages in This Mac", .serialized, .timeLimit(.minutes(1)))
struct MacPanelMessageTests {
    @Test(
        "This Mac grows by the height of a message, up to the height of the screen [control:mac-panel-message-room]",
        arguments: [true, false]
    )
    func pageGrowsWithAMessage(hasRoom: Bool) async throws {
        let measured = MeasuredPage()
        let screen = CGSize(width: 440, height: 956)
        try await withThisMac(at: .xSmall, on: screen, measured: measured) { store, page in
            let scroll = try #require(page.firstScrollView)
            try await waitForClientCondition(label: "the page fits") { scroll.hiddenHeight <= 1 }
            let (bar, height) = (scroll.adjustedContentInset.bottom, scroll.bounds.height)
            let bottom = try #require(page.window).safeAreaInsets.bottom
            if !hasRoom {
                measured.screenHeight = height - bottom + 30
            }

            try store.applyApprovalControl(.approvalRequest(.sample()))
            try await waitForClientCondition(label: "the message") { scroll.adjustedContentInset.bottom > bar + 40 }
            let full = height + scroll.adjustedContentInset.bottom - bar
            let limit = measured.screenHeight - 10 + bottom
            try #require((full <= limit) == hasRoom, "The message needs \(full) points with \(limit) available")
            try await waitForClientCondition(timeout: .seconds(5), label: "the page grows") {
                hasRoom ? abs(scroll.bounds.height - full) <= 1 : scroll.bounds.height <= limit + 1
            }
            #expect((scroll.hiddenHeight <= 1) == hasRoom, "\(scroll.hiddenHeight) of \(full)")
            #expect(scroll.bounds.height >= height - 1, "\(scroll.bounds.height) after \(height)")

            let id = try #require(store.approvalCard?.id)
            store.applyApprovalControl(.approvalEnded(id: id, .withdrawn))
            store.closeApproval(id)
            try await waitForClientCondition(label: "the old height") { abs(scroll.bounds.height - height) <= 1 }
        }
    }

    @Test("A message in This Mac has the side edges of the cards [control:mac-panel-message-edges]")
    func messageHasTheEdgesOfTheCards() async throws {
        try await withThisMac(at: .large) { store, page in
            let scroll = try #require(page.firstScrollView)
            let bar = scroll.adjustedContentInset.bottom
            try store.applyApprovalControl(.approvalRequest(.sample()))
            try await waitForClientCondition(label: "the message") { scroll.adjustedContentInset.bottom > bar + 40 }
            try await Task.sleep(for: .milliseconds(600))

            let picture = try RenderedPixels(page)
            let area = scroll.convert(scroll.bounds, to: page)
            let end = area.maxY - scroll.adjustedContentInset.bottom
            let message = try picture.edges(atHeight: Int(end + (scroll.adjustedContentInset.bottom - bar) / 2))
            let card = try picture.edges(atHeight: Int(area.minY + scroll.adjustedContentInset.top + 120))

            #expect(abs(message.lowerBound - card.lowerBound) <= 2, "\(message) and \(card)")
            #expect(abs(message.upperBound - card.upperBound) <= 2, "\(message) and \(card)")
        }
    }

    @Test("This Mac fades the page above its bar only while more follows [control:mac-panel-soft-edge]")
    func pageFadesWhileMoreFollows() async throws {
        try await withThisMac(at: .xxxLarge) { _, page in
            let scroll = try #require(page.firstScrollView)
            try await waitForClientCondition(label: "more below") { scroll.hiddenHeight > 60 }
            let end = Int(scroll.convert(scroll.bounds, to: page).maxY - scroll.adjustedContentInset.bottom)
            var ink: [Int] = []
            for hidden in [2, 0] {
                scroll.contentOffset.y = scroll.lowestOffset - CGFloat(hidden)
                try await Task.sleep(for: .milliseconds(300))
                try ink.append(RenderedPixels(page).ink(inRows: end - 24 ..< end - 7))
            }

            #expect(ink[0] > 0 && Double(ink[1]) > 1.3 * Double(ink[0]), "\(ink)")
        }
    }

    @Test("No letter shows between a message and the bar of This Mac [control:mac-panel-message-gap]")
    func noLetterShowsBelowAMessage() async throws {
        try await withThisMac(at: .accessibility5) { store, page in
            let scroll = try #require(page.firstScrollView)
            let bar = scroll.adjustedContentInset.bottom
            try store.applyApprovalControl(.approvalRequest(.sample()))
            try await waitForClientCondition(label: "the message") { scroll.adjustedContentInset.bottom > bar + 40 }
            try await Task.sleep(for: .milliseconds(600))
            let end = Int(scroll.convert(scroll.bounds, to: page).maxY - bar)
            for step in 0 ..< 8 {
                scroll.contentOffset.y = -scroll.adjustedContentInset.top + CGFloat(step * 12)
                try await Task.sleep(for: .milliseconds(100))
                let row = try RenderedPixels(page).drawnColumns(atHeight: end - 2, by: 200)
                #expect(row.isEmpty, "\(step) \(row.count)")
            }
        }
    }

    @Test(
        "The lower edge of This Mac cuts a row in its middle, so it shows that more follows [control:mac-panel-cut]",
        arguments: [CGSize(width: 375, height: 667), CGSize(width: 402, height: 874), CGSize(width: 440, height: 956)],
        [DynamicTypeSize.large, .accessibility5]
    )
    func lowerEdgeCutsARow(screen: CGSize, size: DynamicTypeSize) async throws {
        let measured = MeasuredPage()
        try await withThisMac(at: size, on: screen, measured: measured) { store, page in
            let scroll = try #require(page.firstScrollView)
            @MainActor func isCutWell() -> Bool {
                let edge = scroll.bounds.height - scroll.adjustedContentInset.bottom
                return scroll.hiddenHeight <= 1 || measured.rows.contains { $0.isCutWell(at: edge) }
            }
            try await waitForClientCondition(timeout: .seconds(5), label: "a cut row") { isCutWell() }
            #expect(size == .large || scroll.hiddenHeight > 1)
            let bar = scroll.adjustedContentInset.bottom
            try store.applyApprovalControl(.approvalRequest(.sample()))
            try await waitForClientCondition(label: "the message") { scroll.adjustedContentInset.bottom > bar + 40 }
            let maxHeight = measured.screenHeight - 10 + (page.window?.safeAreaInsets.bottom ?? 0)
            try await waitForClientCondition(timeout: .seconds(5), label: "a cut row above a message") {
                isCutWell() || abs(scroll.bounds.height - maxHeight) <= 1
            }
        }
    }

    @Test("This Mac fits an iPhone of 402 x 874 points with no scroll [control:mac-panel-fits]", arguments: [1, 3])
    func pageFitsAnIPhone(macs count: Int) async throws {
        let macs = ["Studio Mac", "MacBook Pro", "Server"].prefix(count).map { name in
            PairedHostRecord(
                hostName: name,
                publicKeyHex: String(repeating: String(name.count % 10), count: 64),
                endpoints: ["lan://192.168.1.24:47800"],
                pairedAtUnixSeconds: 1000,
                lastConnectedAtUnixSeconds: nil
            )
        }
        try await withThisMac(at: .large, macs: macs) { store, page in
            #expect(store.macChoices.count == (count == 1 ? 0 : count))
            let scroll = try #require(page.firstScrollView)
            try await waitForClientCondition(timeout: .seconds(5), label: "the whole page") {
                scroll.contentSize.height > 600 && scroll.hiddenHeight <= 1
            }
        }
    }

    private func withThisMac(
        at size: DynamicTypeSize,
        on screen: CGSize = CGSize(width: 402, height: 874),
        measured: MeasuredPage = MeasuredPage(),
        macs: [PairedHostRecord] = [],
        _ body: @MainActor (WorkspaceStore, UIView) async throws -> Void
    ) async throws {
        let store = ApprovalFixture.makeConnectedStore()
        if !macs.isEmpty {
            store.sessionStateMachine = try FixtureSession.agreed()
            for mac in macs {
                try await store.hostStore.saveHost(mac)
            }
            store.activeConnectedHostPublicKeyHex = macs.first?.publicKeyHex
            await store.loadPairedHosts()
        }
        try await TestWindowLease.withWindow(frame: CGRect(origin: .zero, size: screen)) { window in
            window.overrideUserInterfaceStyle = .light
            measured.screenHeight = screen.height - window.safeAreaInsets.top - window.safeAreaInsets.bottom
            let root = UIHostingController(rootView: ThisMacPage(store: store, size: size, measured: measured))
            window.rootViewController = root
            window.makeKeyAndVisible()
            try await waitForClientCondition(label: "the page") {
                root.presentedViewController?.view.firstScrollView != nil
                    && root.presentedViewController?.isBeingPresented == false
            }
            try await body(store, #require(root.presentedViewController?.view))
        }
    }
}

@MainActor
@Observable
private final class MeasuredPage {
    var rows: Set<PageRow> = []
    var screenHeight = CGFloat.infinity
}

private struct ThisMacPage: View {
    let store: WorkspaceStore
    let size: DynamicTypeSize
    let measured: MeasuredPage

    var body: some View {
        Color.clear.sheet(isPresented: .constant(true)) {
            MacPanelView(
                store: store,
                hostName: "Studio Mac",
                actions: MacPanelActions(openFileImporter: {}, openMacDetails: {}, openSettings: {}),
                screenHeight: measured.screenHeight,
                closeThen: { _ in }
            )
            .onPageRowsChange { measured.rows = $0 }
            .environment(store)
            .environment(\.dynamicTypeSize, size)
        }
    }
}
