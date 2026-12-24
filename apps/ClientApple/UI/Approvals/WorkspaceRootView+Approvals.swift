import CoreProtocol
import SwiftUI

extension WorkspaceRootView {
    var isStripOnTheWorkspace: Bool {
        !isAnyModalPresented || showingFileImporter || store.isSleepConfirmationPresented
    }

    func approvalPlacement(
        for layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot
    ) -> ApprovalPlacement? {
        guard store.isApprovalPanelOpen else {
            return nil
        }
        return FoldGeometryAdapter.approvalPlacement(
            for: layout,
            snapshot: snapshot,
            isLargeText: dynamicTypeSize.isAccessibilitySize
        )
    }

    @ViewBuilder
    func approvalPanel(in places: SessionPlaces) -> some View {
        if let panel = places.panel, let card = store.approvalCard {
            ApprovalPanelView(
                store: store,
                card: card,
                height: panel.panel.height,
                bottomInset: places.snapshot.safeArea.bottom,
                trailingInset: places.snapshot.safeArea.trailing
            )
            .clipped()
            .placed(.answerPanel, in: places)
            .transition(.opacity)
            .onAppear { isToolFanOpen = false }
        }
    }
}

extension View {
    func tellingApprovals(of store: WorkspaceStore) -> some View {
        modifier(ApprovalNews(store: store))
    }
}

private struct ApprovalNews: ViewModifier {
    let store: WorkspaceStore

    private var spokenArrival: LocalizedStringResource {
        store.approvalCard == nil
            ? "A Mac waits for your answer. Unlock Vetro to see it."
            : "\(store.approvals.macName) asks for an answer."
    }

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.warning, trigger: store.approvals.arrivals)
            .sensoryFeedback(trigger: store.approvalCard?.phase) { _, phase in
                phase == .ended(.done) ? .success : nil
            }
            .onChange(of: store.approvals.arrivals) {
                AccessibilityNotification.Announcement(String(localized: spokenArrival)).post()
            }
            .onChange(of: store.approvals.isAlmostOver) { _, isAlmostOver in
                if isAlmostOver, store.approvalCard?.isAsking == true {
                    AccessibilityNotification.Announcement(String(localized: "10 seconds left to answer.")).post()
                }
            }
            .kitAnnouncing(store.approvalCard?.result(on: store.approvals.macName)?.title)
            .onChange(of: store.isSceneActive) { _, isActive in
                if isActive {
                    store.readApprovalBiometrics()
                }
            }
    }
}
