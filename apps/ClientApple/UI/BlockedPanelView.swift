import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct BlockedPanelView: View {
    let store: WorkspaceStore
    let panel: BlockedPanel
    let place: BlockedPlace
    let onChooseDisplay: () -> Void
    let onEnd: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize: CGFloat = 40

    var body: some View {
        Group {
            if place.isPage {
                page
            } else {
                card
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace.blockedPanel")
    }

    private var page: some View {
        fitting {
            VStack(spacing: 10) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: panel.reason.systemImage)
                        .font(.system(size: symbolSize, weight: .regular))
                        .foregroundStyle(palette.textSecondary.color)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)
                }
                words(title: .question, sentence: .row)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, KitMetrics.rowInset)
                VStack(spacing: 0) {
                    step.frame(maxWidth: 320)
                    endRow
                }
                .padding(.top, 6)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: FoldGeometryAdapter.blockedColumn)
        }
        .frame(width: place.content.width, height: place.content.height)
        .offset(x: place.content.minX - place.frame.minX, y: place.content.minY - place.frame.minY)
        .frame(width: place.frame.width, height: place.frame.height, alignment: .topLeading)
        .background(palette.canvas.color)
        .contentShape(.rect)
        .refusingPalms(for: store)
        .background(measuredFrame)
    }

    private var card: some View {
        fitting {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Image(systemName: panel.reason.systemImage)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(palette.textSecondary.color)
                        .accessibilityHidden(true)
                    words(title: .section, sentence: .detail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, KitMetrics.rowInset)
                cardButtons.padding(.horizontal, 8)
            }
            .padding(.top, 12)
            .padding(.bottom, 8)
        }
        .frame(maxWidth: FoldGeometryAdapter.blockedCard)
        .glassEffect(
            .regular.tint(palette.barButton.color),
            in: .rect(cornerRadius: KitRadius.panel, style: .continuous)
        )
        .contentShape(.rect)
        .refusingPalms(for: store)
        .background(measuredFrame)
        .padding(.horizontal, 12)
        .frame(width: place.frame.width, height: place.frame.height, alignment: .bottom)
    }

    @ViewBuilder private var cardButtons: some View {
        if panel.step == .onTheMac {
            endRow
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    endRow.fixedSize(horizontal: true, vertical: false)
                    step.frame(maxWidth: .infinity)
                }
                VStack(spacing: 0) {
                    step
                    endRow
                }
            }
        }
    }

    private func fitting(@ViewBuilder _ content: () -> some View) -> some View {
        let content = content()
        return ViewThatFits(in: .vertical) {
            content
            ScrollView { content.frame(maxWidth: .infinity) }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicatorsFlash(onAppear: true)
        }
    }

    private func words(title: KitType, sentence: KitType) -> some View {
        VStack(alignment: place.isPage ? .center : .leading, spacing: place.isPage ? 10 : 1) {
            Text(panel.title)
                .kitType(title)
                .foregroundStyle(palette.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("workspace.blockedPanel.title")
            if let line = panel.sentence {
                Text(line)
                    .kitType(sentence)
                    .foregroundStyle(palette.textSecondary.color)
                    .accessibilityIdentifier("workspace.blockedPanel.sentence")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var step: some View {
        switch panel.step {
        case .onTheMac:
            EmptyView()
        case .unlocking:
            ProgressView()
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
        case .unlock:
            unlockButton
        case .chooseDisplay:
            KitPrimaryButton(title: "Choose a Display") { store.runUnlessPalm(onChooseDisplay) }
                .accessibilityIdentifier("workspace.blockedPanel.chooseDisplay")
        }
    }

    private var unlockButton: some View {
        let needsCheck = store.needsBiometricCheckForMacAction
        let biometry = store.faceIDLockController.lockPresentation
        return KitPrimaryButton(title: "Unlock", systemImage: needsCheck ? biometry.systemImage : nil, role: .consent) {
            store.runUnlessPalm { Task { _ = await store.requestBiometricMacUnlock() } }
        }
        .accessibilityLabel(Text(needsCheck ? biometry.unlockButtonTitle : "Unlock"))
        .accessibilityIdentifier("workspace.macUnlockButton")
        .home(.unlockMac)
    }

    private var endRow: some View {
        KitActionRow(title: "End Session", role: .refusal) { store.runUnlessPalm(onEnd) }
            .accessibilityIdentifier("workspace.blockedPanel.endSession")
    }

    private var measuredFrame: some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: WorkspaceRegionFramesKey.self,
                value: WorkspaceMeasuredFrames(
                    panelFrame: proxy.frame(in: .named(WorkspaceRootView.workspaceCoordinateSpace))
                )
            )
        }
    }
}

extension WorkspaceRootView {
    @ViewBuilder
    func blockedPanel(places: SessionPlaces) -> some View {
        if let panel = store.blockedPanel, let place = places.blockedPlace {
            BlockedPanelView(
                store: store,
                panel: panel,
                place: place,
                onChooseDisplay: { selectTool(.windows) },
                onEnd: endSession
            )
            .placed(.blockedPanel, in: places)
            .transition(.opacity)
        }
    }
}
