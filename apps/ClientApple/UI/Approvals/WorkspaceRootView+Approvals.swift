import CoreProtocol
import SwiftUI

private struct OpenPanel: Equatable {
    let content: PanelContent?
    let blocked: BlockedPanel?
    let isBelowTheBadge: Bool
}

extension WorkspaceRootView {
    var isStripOnTheWorkspace: Bool {
        !isAnyModalPresented || showingFileImporter || store.isSleepConfirmationPresented
    }

    var messagePlace: MessagePlace {
        guard isStripOnTheWorkspace else {
            return .page
        }
        let hidesPicture = store.showsAnswerPanel
            && (!store.isJobPanelOpen || store.isApprovalPanelOpen || dynamicTypeSize.isAccessibilitySize)
        return hidesPicture ? .panel : .workspace(isCovered: false, showsGuide: true)
    }

    func touchRests(after frames: WorkspaceMeasuredFrames) -> some View {
        let blocked = store.blockedPanel
        let hasPanel = (blocked != nil || store.showsAnswerPanel) && !frames.panelFrame.isEmpty
        return ZStack {
            TouchRestView(
                content: frames.statusBannerFrame.isEmpty ? [] : store.messages(in: messagePlace).map(\.id),
                frame: frames.statusBannerFrame.isEmpty ? nil : frames.statusBannerFrame
            )
            TouchRestView(
                content: OpenPanel(
                    content: store.panelContent,
                    blocked: blocked,
                    isBelowTheBadge: store.isMicrophoneRunning
                ),
                frame: hasPanel ? frames.panelFrame : nil
            )
        }
    }

    func approvalPlacement(
        for layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot
    ) -> ApprovalPlacement? {
        guard store.showsAnswerPanel else {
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
                } else if store.isJobPanelOpen, let board = store.jobBoard, let dialog = board.dialog {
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
    func tellingMessages(of store: WorkspaceStore, in place: MessagePlace) -> some View {
        modifier(MessageNews(store: store, place: place))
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

private struct MessageNews: ViewModifier {
    let store: WorkspaceStore
    let place: MessagePlace

    private struct Shown: Equatable {
        let open: [MessageID]
        let block: MessageID?
        let place: MessagePlace
    }

    private var shown: Shown {
        Shown(open: store.openMessages.map(\.id), block: store.blockedMessage?.id, place: place)
    }

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.warning, trigger: store.approvals.arrivals)
            .onChange(of: store.approvals.arrivals) {
                if store.approvalCard == nil {
                    let words = String(localized: "A Mac waits for your answer. Unlock Vetro to see it.")
                    AccessibilityNotification.Announcement(words).post()
                }
            }
            .onChange(of: shown, initial: true) {
                if let words = store.takeWords(in: place) {
                    AccessibilityNotification.Announcement(words).post()
                }
            }
            .onChange(of: store.approvals.isAlmostOver) { _, isAlmostOver in
                if isAlmostOver, store.approvalCard?.isAsking == true {
                    AccessibilityNotification.Announcement(String(localized: "10 seconds left to answer.")).post()
                }
            }
            .sensoryFeedback(trigger: store.jobs.board.alerts) { earlier, now in
                now > earlier ? store.jobs.board.signal?.feedback : nil
            }
            .onChange(of: store.isSceneActive) { _, isActive in
                if isActive {
                    store.readApprovalBiometrics()
                }
            }
    }
}
