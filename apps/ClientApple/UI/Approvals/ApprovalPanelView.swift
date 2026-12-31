import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct ApprovalPanelView: View {
    let store: WorkspaceStore
    let card: ApprovalCard
    let height: CGFloat
    let bottomInset: CGFloat
    let trailingInset: CGFloat

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AccessibilityFocusState private var isTitleFocused: Bool

    private static let shortResultTime = Duration.seconds(2)
    private static let timeForTheTitle = Duration.seconds(1)

    private var macName: String {
        store.approvals.macName
    }

    private var note: LocalizedStringResource {
        if case .test = card.request.subject, store.alerts.isOn {
            return "Use the same Apple Account on both devices. Alerts hide the Mac name and request. Answer in Vetro."
        }
        return card.request.subject.note
    }

    private var isLargeText: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    private var isAskStep: Bool {
        card.request.subject.isAskStep
    }

    private var isMacPrompt: Bool {
        card.request.subject.isMacPrompt
    }

    private var denyButtonTitle: LocalizedStringResource {
        if isAskStep {
            return "Not This"
        }
        return isMacPrompt ? "Don’t Allow" : "Deny"
    }

    private var pinsAnswers: Bool {
        dynamicTypeSize <= .large || height >= ApprovalSeam.minimumHeight
    }

    private var showsReasonWithAnswers: Bool {
        pinsAnswers && store.approvals.problem != nil
    }

    var body: some View {
        let result = card.result(on: macName)
        VStack(spacing: 0) {
            header
            if let result {
                resultPage(result)
            } else {
                question
            }
        }
        .frame(maxWidth: KitMetrics.sheetWidth, maxHeight: .infinity)
        .padding(.trailing, trailingInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas.color)
        .contentShape(.rect)
        .onAppear { store.approvalPanelAppeared() }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { store.leaveApproval(card.id) }
        .accessibilityIdentifier("approval.panel")
        .task {
            try? await Task.sleep(for: ClientApprovals.settlingTime)
            isTitleFocused = !Task.isCancelled
        }
        .task(id: store.approvals.problem) {
            guard let problem = store.approvals.problem,
                  await (try? Task.sleep(for: Self.timeForTheTitle)) != nil
            else {
                return
            }
            AccessibilityNotification.Announcement(String(localized: problem)).post()
        }
        .task(id: card.phase) {
            guard card.closesByItself else {
                return
            }
            try? await Task.sleep(for: Self.shortResultTime)
            if !Task.isCancelled {
                store.closeApproval(card.id)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            KitGlyphTile(systemImage: KitRowGlyph.approval.systemImage, tint: KitRowGlyph.approval.tint, size: 30)
            Text("\(macName) asks")
                .font(.headline)
                .foregroundStyle(palette.textPrimary.color)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            KitBarButton(kind: .close) { store.leaveApproval(card.id) }
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
    }

    private var question: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(card.request.subject.title)
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($isTitleFocused)
                    if isLargeText, !pinsAnswers, store.approvals.problem != nil {
                        line
                    }
                    Text(card.request.subject.effect(on: macName))
                    if isAskStep, isLargeText {
                        Text("Close this page to see the frame in the picture. Review opens the step again.")
                    }
                    if let exact = card.request.subject.exactText {
                        ApprovalExactText(folder: exact.folder, text: exact.text)
                    }
                    if isLargeText, store.approvals.problem == nil {
                        line
                    }
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(palette.textSecondary.color)
                        .overlay(alignment: .bottom) { endOfText }
                    if !pinsAnswers {
                        answers
                    }
                }
                .foregroundStyle(palette.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, KitMetrics.rowInset)
                .padding(.bottom, KitMetrics.panelEnd)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
            if pinsAnswers {
                VStack(spacing: 10) {
                    seam
                    answers
                }
                .padding(.horizontal, KitMetrics.rowInset)
                .padding(.top, 6)
                .padding(.bottom, max(bottomInset, 12))
            }
        }
    }

    @ViewBuilder private var seam: some View {
        if !isLargeText, height >= ApprovalSeam.minimumHeight {
            ApprovalSeam(card: card, finish: store.approvals.finish).id(card.id)
        }
    }

    private var endOfText: some View {
        Color.clear
            .frame(height: 1)
            .onGeometryChange(for: Bool.self) { proxy in
                guard let scroll = proxy.bounds(of: .scrollView) else {
                    return false
                }
                return proxy.frame(in: .scrollView).maxY <= scroll.height + 0.5
            } action: { isReached in
                if isReached {
                    store.approvalEndWasSeen(card.id)
                }
            }
    }

    private var line: some View {
        let problem = store.approvals.problem
        let hint: LocalizedStringResource = card.isRead
            ? "No answer in time means no." : "Scroll to the end of the text to approve it."
        return Text(problem ?? hint)
            .font(problem == nil ? .footnote : .subheadline.weight(.medium))
            .foregroundStyle(problem == nil ? palette.textSecondary.color : palette.textPrimary.color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("approval.line")
    }

    @ViewBuilder private var answers: some View {
        if card.isAsking {
            HStack {
                Text("Time left")
                    .foregroundStyle(palette.textSecondary.color)
                    .accessibilityHidden(true)
                Spacer(minLength: 8)
                ApprovalTimeText(endsAt: card.endsAt)
                    .foregroundStyle(palette.textPrimary.color)
            }
            .font(.subheadline)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("approval.time")
            if !isLargeText || showsReasonWithAnswers {
                line.dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
            if store.approvals.canApprove {
                approveButton
            } else if store.biometricReconfirmState.isWaitingForMac {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Confirm on your Mac to re-enable Face ID or Touch ID.")
                        .font(.subheadline)
                        .foregroundStyle(palette.textPrimary.color)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
                .accessibilityIdentifier("approval.waitingReconfirm")
            } else if store.canOfferBiometricReconfirm {
                KitPrimaryButton(
                    title: "Confirm on Mac",
                    systemImage: store.faceIDLockController.lockPresentation.systemImage,
                    role: .consent
                ) {
                    Task { _ = await store.requestBiometricReconfirm() }
                }
                .accessibilityIdentifier("approval.confirmOnMac")
            }
            KitCard {
                KitActionRow(title: denyButtonTitle) {
                    Task { await store.deny(card.id) }
                }
                .accessibilityInputLabels([Text(denyButtonTitle)])
                .accessibilityIdentifier("approval.deny")
            }
        } else {
            HStack(spacing: 12) {
                ProgressView()
                Text(card.progressText(on: macName))
                    .foregroundStyle(palette.textPrimary.color)
            }
            .frame(maxWidth: .infinity, minHeight: 116)
            .accessibilityElement(children: .combine)
        }
    }

    private var approveButton: some View {
        let biometry = store.faceIDLockController.lockPresentation
        let isChecking = card.phase == .checkingPerson
        let needsCheck = store.needsBiometricCheckForMacAction && !store.isAskCheckFresh(for: card.request)
        let readyTitle: LocalizedStringResource = if isAskStep {
            "Do It"
        } else if isMacPrompt {
            "Allow"
        } else {
            "Approve"
        }
        let title: LocalizedStringResource = needsCheck
            ? isLargeText ? "Approve" : biometry.approveButtonTitle
            : readyTitle
        return KitPrimaryButton(
            title: isChecking ? biometry.verifyingButtonTitle : title,
            systemImage: needsCheck ? biometry.systemImage : nil,
            role: .consent
        ) {
            store.approve(card.id)
        }
        .disabled(isChecking || !card.isRead || store.macUnlockState.isInProgress)
        .accessibilityLabel(Text(
            isChecking ? biometry.verifyingButtonTitle
                : needsCheck ? biometry.approveButtonTitle : readyTitle
        ))
        .accessibilityInputLabels([needsCheck ? Text("Approve") : Text(readyTitle)])
        .accessibilityIdentifier("approval.approve")
    }

    private func resultPage(_ result: ApprovalResult) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 10) {
                    Image(systemName: result.glyph.systemImage)
                        .font(.system(size: 44))
                        .foregroundStyle(result.glyph.tint.color)
                        .accessibilityHidden(true)
                    Text(result.title)
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($isTitleFocused)
                    Text(result.sentence)
                    seam
                    if card.phase.isOver, !card.closesByItself, store.approvals.inbox.hasNext {
                        Text("Another request waits.")
                            .font(.footnote)
                            .foregroundStyle(palette.textSecondary.color)
                    }
                }
                .foregroundStyle(palette.textPrimary.color)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, KitMetrics.rowInset)
                .padding(.vertical, KitMetrics.panelEnd)
            }
            .scrollBounceBehavior(.basedOnSize)
            .softLowerEdge(emptyEnd: KitMetrics.panelEnd)
            if card.phase.isOver, !card.closesByItself {
                KitPrimaryButton(title: "Done") { store.finishApproval(card.id) }
                    .accessibilityIdentifier("approval.done")
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.bottom, max(bottomInset, 12) + 62)
            }
        }
    }
}
