import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct ApprovalStripView: View {
    let store: WorkspaceStore
    let card: ApprovalCard
    var closesPage = false
    var sideInset: CGFloat = 12

    @Environment(\.hasRoomForApprovalSeam) private var hasRoom
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let shortResultTime = Duration.seconds(6)
    private static let answerHeight: CGFloat = 44
    static let maxInlineTitleLength = 90
    static let maxInlineMessageLength = 180

    static func showsFullTextInline(_ prompt: MacPromptApproval) -> Bool {
        prompt.title.count <= maxInlineTitleLength
            && prompt.message.count <= maxInlineMessageLength
            && !prompt.title.contains("\n")
            && !prompt.message.contains("\n")
    }

    private var inlineMacPrompt: MacPromptApproval? {
        guard card.isAsking,
              !dynamicTypeSize.isAccessibilitySize,
              case let .macPrompt(prompt) = card.request.subject,
              Self.showsFullTextInline(prompt)
        else {
            return nil
        }
        return prompt
    }

    var body: some View {
        Group {
            if let prompt = inlineMacPrompt {
                inlineMacPromptCard(prompt)
            } else {
                standardStrip
            }
        }
        .frame(maxWidth: 560)
        .glassEffect(
            .regular.tint(palette.barButton.color),
            in: .rect(cornerRadius: KitMetrics.cardRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: KitMetrics.cardRadius, style: .continuous)
                .strokeBorder(palette.divider.color, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            if !dynamicTypeSize.isAccessibilitySize, hasRoom {
                ApprovalSeam(card: card, finish: store.approvals.finish).id(card.id)
            }
        }
        .contentShape(.rect)
        .onTapGesture {}
        .padding(.horizontal, sideInset)
        .padding(.vertical, 6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("approval.strip")
        .onAppear { store.approvalStripAppeared() }
        .onChange(of: card.id) { store.approvalStripAppeared() }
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

    private var standardStrip: some View {
        let result = card.result(on: store.approvals.macName)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            HStack(spacing: 12) {
                KitGlyphTile(
                    systemImage: (result?.glyph ?? .approval).systemImage,
                    tint: (result?.glyph ?? .approval).tint,
                    size: 30
                )
                lines(result)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            button
        }
        .font(.footnote)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
    }

    private func inlineMacPromptCard(_ prompt: MacPromptApproval) -> some View {
        let buttonLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                KitGlyphTile(systemImage: prompt.prompt.systemImage, tint: .blue, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: prompt.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Text(verbatim: store.approvals.macName)
                        Text(verbatim: "·")
                            .accessibilityHidden(true)
                        ApprovalTimeText(endsAt: card.endsAt)
                    }
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary.color)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                KitTap {
                    store.openApproval(card.id, closingPages: closesPage)
                } label: {
                    Text("Details")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.textAction.color)
                        .padding(.horizontal, 8)
                        .frame(minWidth: 44, minHeight: Self.answerHeight)
                        .contentShape(.rect)
                }
                .accessibilityIdentifier("approval.review")
            }

            if !prompt.message.isEmpty {
                Text(verbatim: prompt.message)
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let problem = store.approvals.problem {
                Text(problem)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.textCaution.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            buttonLayout {
                inlineDenyButton(label: prompt.denyLabel)
                inlineAllowControl(label: prompt.allowLabel)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func inlineDenyButton(label: String) -> some View {
        let isBusy = card.phase == .checkingPerson
        return KitTap {
            Task { await store.denyInline(card.id) }
        } label: {
            Text(verbatim: label)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.textPrimary.color)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: Self.answerHeight)
                .padding(.horizontal, 10)
                .background(.quaternary, in: .capsule)
                .contentShape(.capsule)
        }
        .disabled(isBusy)
        .accessibilityIdentifier("approval.inlineDeny")
    }

    @ViewBuilder
    private func inlineAllowControl(label: String) -> some View {
        let biometry = store.faceIDLockController.lockPresentation
        if card.phase == .checkingPerson {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                Text(biometry.verifyingButtonTitle)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: Self.answerHeight)
            .padding(.horizontal, 10)
            .background(KitButtonFill.consent.color(pressed: true), in: .capsule)
        } else if case .refused = store.biometricDecisionForMacAction {
            inlineRefusedControl(biometry: biometry)
        } else {
            inlineApproveButton(label: label, biometry: biometry)
        }
    }

    @ViewBuilder
    private func inlineRefusedControl(biometry: BiometryPresentation) -> some View {
        if store.biometricReconfirmState.isWaitingForMac {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Confirm on Mac")
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(palette.textSecondary.color)
            .frame(maxWidth: .infinity, minHeight: Self.answerHeight)
            .padding(.horizontal, 10)
            .background(.quaternary, in: .capsule)
        } else if store.canOfferBiometricReconfirm {
            KitTap {
                Task { _ = await store.requestBiometricReconfirm() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: biometry.systemImage)
                        .font(.caption.weight(.semibold))
                    Text("Confirm on Mac")
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: Self.answerHeight)
                .padding(.horizontal, 10)
                .background(KitButtonFill.action.color(), in: .capsule)
                .contentShape(.capsule)
            }
            .accessibilityIdentifier("approval.inlineConfirmOnMac")
        } else {
            KitTap {
                store.openApproval(card.id, closingPages: closesPage)
            } label: {
                Text("Review")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.textAction.color)
                    .frame(maxWidth: .infinity, minHeight: Self.answerHeight)
                    .padding(.horizontal, 10)
                    .background(.quaternary, in: .capsule)
                    .contentShape(.capsule)
            }
        }
    }

    private func inlineApproveButton(label: String, biometry: BiometryPresentation) -> some View {
        let needsCheck = store.needsBiometricCheckForMacAction
        let isDisabled = store.macUnlockState.isInProgress
            || store.passwordFillState.isInProgress
            || store.isCheckingWindowButton
        return KitTap {
            store.approveInline(card.id)
        } label: {
            HStack(spacing: 5) {
                if needsCheck {
                    Image(systemName: biometry.systemImage)
                        .font(.caption.weight(.semibold))
                }
                Text(verbatim: label)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: Self.answerHeight)
            .padding(.horizontal, 10)
            .background(KitButtonFill.consent.color(), in: .capsule)
            .contentShape(.capsule)
        }
        .disabled(isDisabled)
        .accessibilityIdentifier("approval.inlineAllow")
    }

    private func lines(_ result: ApprovalResult?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if let result {
                Text(result.title).fontWeight(.semibold)
                Text(result.sentence).foregroundStyle(palette.textSecondary.color)
            } else if card.isAsking {
                Text("\(store.approvals.macName) asks").fontWeight(.semibold)
                HStack(spacing: 8) {
                    Text(card.request.subject.kind)
                    ApprovalTimeText(endsAt: card.endsAt)
                }
                .foregroundStyle(palette.textSecondary.color)
            } else {
                Text(card.progressText(on: store.approvals.macName)).fontWeight(.semibold)
            }
        }
        .foregroundStyle(palette.textPrimary.color)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var button: some View {
        if card.phase.isOver {
            stripButton("Close") { store.finishApproval(card.id) }
        } else if card.isAsking {
            stripButton("Review") { store.openApproval(card.id, closingPages: closesPage) }
                .accessibilityHint(
                    closesPage
                        ? Text("Closes this page and opens the request. It sends no answer.")
                        : Text("Opens the request. It sends no answer.")
                )
                .accessibilityIdentifier("approval.review")
        }
    }

    private func stripButton(_ title: LocalizedStringResource, action: @escaping () -> Void) -> some View {
        KitTap(action: action) {
            Text(title)
                .fontWeight(.semibold)
                .foregroundStyle(palette.textAction.color)
                .padding(.horizontal, 10)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
    }
}

extension ApprovalCard {
    var isAsking: Bool {
        phase == .asking || phase == .checkingPerson
    }
}
