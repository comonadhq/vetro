import CoreProtocol
import SwiftUI

extension WorkspaceRootView {
    var isStripOnTheWorkspace: Bool {
        !isAnyModalPresented || showingFileImporter || store.isSleepConfirmationPresented
    }

    func touchRests(after frames: WorkspaceMeasuredFrames) -> some View {
        ZStack {
            TouchRestView(shown: frames.statusBannerFrame.isEmpty ? nil : frames.statusBannerFrame)
            TouchRestView(shown: store.isAnswerPanelOpen && !frames.panelFrame.isEmpty ? frames.panelFrame : nil)
        }
    }

    func approvalPlacement(
        for layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot
    ) -> ApprovalPlacement? {
        guard store.isAnswerPanelOpen else {
            return nil
        }
        return FoldGeometryAdapter.approvalPlacement(
            for: layout,
            snapshot: snapshot,
            isLargeText: dynamicTypeSize.isAccessibilitySize,
            needsKeyboard: store.isAskPanelOpen && store.ask.textTarget != nil
        )
    }

    @ViewBuilder
    func approvalPanel(in places: SessionPlaces) -> some View {
        if let panel = places.panel {
            Group {
                if store.isApprovalPanelOpen, let card = store.approvalCard {
                    ApprovalPanelView(
                        store: store,
                        card: card,
                        height: panel.panel.height,
                        bottomInset: places.snapshot.safeArea.bottom,
                        trailingInset: places.snapshot.safeArea.trailing
                    )
                } else if store.isAskPanelOpen, let ask = store.visibleAsk {
                    AskPanelView(
                        store: store,
                        ask: ask,
                        coversPicture: panel.coversPicture,
                        bottomInset: places.snapshot.safeArea.bottom,
                        trailingInset: places.snapshot.safeArea.trailing
                    )
                } else if let board = store.jobBoard, let dialog = board.dialog {
                    JobPanelView(
                        store: store,
                        board: board,
                        dialog: dialog,
                        coversPicture: panel.coversPicture,
                        bottomInset: places.snapshot.safeArea.bottom,
                        trailingInset: places.snapshot.safeArea.trailing
                    )
                }
            }
            .clipped()
            .background(measureRegionFrame { WorkspaceMeasuredFrames(panelFrame: $0) })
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

private extension JobSignal {
    var feedback: SensoryFeedback {
        switch self {
        case .question, .problem: .warning
        case .finished: .success
        case .closed: .impact
        }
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
            .sensoryFeedback(trigger: store.jobs.board.alerts) { earlier, now in
                now > earlier ? store.jobs.board.signal?.feedback : nil
            }
            .onChange(of: store.jobs.board.alerts) {
                if let board = store.jobNews {
                    let words = [String(localized: board.headline), board.detail(on: store.jobs.macName)]
                    AccessibilityNotification.Announcement(words.joined(separator: ". ")).post()
                }
            }
            .onChange(of: store.isSceneActive) { _, isActive in
                if isActive {
                    store.readApprovalBiometrics()
                }
            }
    }
}
