import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct JobPanelView: View {
    let store: WorkspaceStore
    let board: JobBoard
    let dialog: JobDialog
    let coversPicture: Bool
    let bottomInset: CGFloat
    let trailingInset: CGFloat

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AccessibilityFocusState private var isTitleFocused: Bool

    private static let mostPinnedButtons = 3

    private var isWaiting: Bool {
        board.waitingFor == dialog.id
    }

    private var pinsButtons: Bool {
        guard !dynamicTypeSize.isAccessibilitySize else {
            return false
        }
        if case let .buttons(buttons) = dialog.choices {
            return buttons.count <= Self.mostPinnedButtons
        }
        return true
    }

    private var line: String? {
        if let problem = store.jobs.confirmation.problem { return String(localized: problem) }
        return store.jobs.hasChanged
            ? String(localized: "The question changed. Read it again.")
            : board.result?.line(nextStep: store.nextStep(for:))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    question
                    if !pinsButtons {
                        answers
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, KitMetrics.rowInset)
                .padding(.bottom, KitMetrics.panelEnd)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
            .softLowerEdge(emptyEnd: KitMetrics.panelEnd)
            if pinsButtons {
                answers
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.top, 6)
                    .padding(.bottom, max(bottomInset, 12))
            }
        }
        .approvalsAtTheEdge(.bottom, of: coversPicture ? store : nil, inset: bottomInset)
        .frame(maxWidth: KitMetrics.sheetWidth, maxHeight: .infinity)
        .padding(.trailing, trailingInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas.color)
        .contentShape(.rect)
        .onAppear { store.jobPanelAppeared() }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { store.leaveJobQuestion() }
        .accessibilityIdentifier("job.panel")
        .task(id: dialog) {
            try? await Task.sleep(for: ClientApprovals.settlingTime)
            isTitleFocused = !Task.isCancelled
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            KitGlyphTile(systemImage: board.glyph.systemImage, tint: board.glyph.tint, size: 30)
            Text(board.headline)
                .font(.headline)
                .foregroundStyle(palette.textPrimary.color)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            KitBarButton(kind: .close) { store.leaveJobQuestion() }
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
    }

    @ViewBuilder private var question: some View {
        if !dialog.title.isEmpty {
            Text(verbatim: dialog.title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(palette.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isTitleFocused)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !dialog.message.isEmpty {
            Text(verbatim: dialog.message)
                .foregroundStyle(palette.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        if case let .openOnly(reason) = dialog.choices {
            Text(reason.line)
                .foregroundStyle(palette.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(
                store.jobs.confirmation.isOn && store.biometricDecisionForMacAction != .proceedWithoutPrompt
                    ? "Confirm your choice with Face ID or Touch ID."
                    : "These are the buttons of the window on \(store.jobs.macName). A tap presses one button."
            )
            .font(.footnote)
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
        }
        if let line {
            Text(verbatim: line)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("job.line")
        }
        if store.jobs.confirmation.problem != nil || store.biometricReconfirmState.isWaitingForMac {
            ConfirmOnMacView(store: store) { store.jobs.confirmation.problem = nil }
        }
    }

    @ViewBuilder private var answers: some View {
        if store.isCheckingWindowButton {
            ProgressView { Text(store.faceIDLockController.lockPresentation.verifyingButtonTitle) }
                .frame(maxWidth: .infinity, minHeight: 104)
        } else if isWaiting {
            HStack(spacing: 12) {
                ProgressView()
                Text(board.isLate ? "No reply from the Mac yet. Look at the Mac." : "Sending your answer.")
                    .foregroundStyle(palette.textPrimary.color)
            }
            .frame(maxWidth: .infinity, minHeight: 104)
            .accessibilityElement(children: .combine)
        } else {
            switch dialog.choices {
            case let .buttons(buttons):
                KitCard {
                    ForEach(buttons.indices, id: \.self) { index in
                        KitActionRow(verbatimTitle: buttons[index].title) {
                            answer(.press(button: UInt8(index)))
                        }
                        .disabled(!buttons[index].isEnabled)
                        .accessibilityIdentifier("job.button.\(index)")
                    }
                }
            case .openOnly:
                KitPrimaryButton(title: "Open on the Mac") { answer(.open) }
                    .accessibilityIdentifier("job.open")
            }
        }
    }

    private func answer(_ action: JobAction) {
        Task { await store.answerJob(action, to: dialog.id) }
    }
}
