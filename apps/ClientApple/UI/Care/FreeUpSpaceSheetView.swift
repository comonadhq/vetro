import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct FreeUpSpaceSheetView: View {
    let store: WorkspaceStore
    let hostName: String
    let onOpenMacUpdate: () -> Void
    let onDismiss: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var question: CleanupQuestion?
    @State private var asksWhy = 0
    @AccessibilityFocusState private var isReasonFocused: Bool

    private var model: CleanupModel {
        store.cleanup.model
    }

    private var openGroup: CleanupGroupKind? {
        store.cleanup.openGroup
    }

    var body: some View {
        KitSheet(
            title: openGroup.map(CleanupCopy.name) ?? "Free Up Space",
            verbatimSubtitle: hostName,
            onBack: openGroup == nil ? nil : { store.openCleanupGroup(nil) },
            onClose: onDismiss
        ) {
            if !store.isCleanupKnownToMac {
                oldMacPage
            } else if let openGroup {
                KitScrollPage {
                    CleanupGroupPage(kind: openGroup, model: model) { index in
                        if let index {
                            store.toggleCleanupItem(index, in: openGroup)
                        } else {
                            store.toggleCleanupGroup(openGroup)
                        }
                    }
                }
            } else {
                ScrollViewReader { reader in
                    page.task(id: asksWhy) {
                        guard asksWhy > 0 else {
                            return
                        }
                        withAnimation { reader.scrollTo(CleanupGroupSections.notScannedID, anchor: .center) }
                        try? await Task.sleep(for: .milliseconds(700))
                        isReasonFocused = !Task.isCancelled
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: model.chosen)
        .sensoryFeedback(.success, trigger: model.isComplete) { _, isComplete in isComplete }
        .onChange(of: model.phase) { _, phase in
            switch phase {
            case .tooOld, .failed, .cleaning:
                question = nil
                store.openCleanupGroup(nil)
            case .idle, .scanning, .ready, .finished:
                break
            }
            announce(phase)
        }
    }

    @ViewBuilder
    private var page: some View {
        if dynamicTypeSize.isAccessibilitySize {
            KitScrollPage {
                headline
                movedLine
                mainButton
                sections
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                lowerBar { progressCard }
            }
        } else if verticalSizeClass == .compact {
            HStack(alignment: .top, spacing: 0) {
                KitScrollPage {
                    headline
                    progressCard
                    movedLine
                    mainButton
                }
                KitScrollPage { sections }
            }
        } else {
            KitScrollPage {
                headline
                sections
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                lowerBar {
                    progressCard
                    movedLine
                    mainButton
                }
            }
        }
    }

    private func lowerBar(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 12, content: content)
            .frame(maxWidth: KitMetrics.sheetWidth)
            .padding(.horizontal, KitMetrics.rowInset)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background { KitBottomEdge() }
    }

    private var headline: some View {
        VStack(spacing: 4) {
            CleanupHeadline(model: model)
            if model.canChoose, !model.kindsWithNoAccess.isEmpty {
                KitTap { asksWhy += 1 } label: {
                    Text("Some files were not checked. See why")
                        .font(.subheadline)
                        .foregroundStyle(palette.textAction.color)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityIdentifier("cleanup.notScanned")
            }
        }
    }

    @ViewBuilder
    private var sections: some View {
        if case let .finished(result) = model.phase {
            CleanupResultSections(result: result) { store.openCleanupGroup($0) }
        } else if !model.isCleaning {
            CleanupGroupSections(
                model: model,
                toggle: store.toggleCleanupGroup,
                open: { store.openCleanupGroup($0) },
                isReasonFocused: $isReasonFocused
            )
            .disabled(store.cleanup.confirmed != nil)
        }
        if model.offersNewScan {
            KitCard {
                KitActionRow(title: "Scan Again", action: scan)
                    .accessibilityIdentifier("cleanup.scanAgain")
            }
        }
    }

    @ViewBuilder
    private var progressCard: some View {
        if let share = model.workShare {
            KitCard {
                HStack(spacing: 14) {
                    ProgressView(value: share)
                        .accessibilityLabel(model.isCleaning ? Text("Free Up Space") : Text("Scanning…"))
                    Button {
                        Task { await store.stopCleanup() }
                    } label: {
                        Text("Stop")
                            .foregroundStyle(palette.textAction.color)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(store.cleanup.isStopping)
                    .opacity(store.cleanup.isStopping ? 0.45 : 1)
                    .accessibilityIdentifier("cleanup.stop")
                }
                .padding(.horizontal, KitMetrics.rowInset)
                .padding(.vertical, 4)
            }
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var movedLine: some View {
        if model.canChoose, model.movedSize.bytes > 0 {
            Text(CleanupCopy.movedLine(model))
                .font(.subheadline)
                .foregroundStyle(palette.textPrimary.color)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder
    private var mainButton: some View {
        switch model.phase {
        case .scanning, .ready:
            if model.hasItems || model.phase == .scanning {
                KitPrimaryButton(title: model.hasUsualGroups ? CleanupCopy.mainButton(model) : "Free Up Space") {
                    question = CleanupQuestion(model)
                }
                .disabled(!model.hasUsualGroups || !model.hasChoice || store.cleanup.confirmed != nil)
                .accessibilityIdentifier("cleanup.main")
                .confirmationDialog(
                    question.map { Text($0.title(macName: hostName)) } ?? Text(verbatim: ""),
                    isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
                    titleVisibility: .visible,
                    presenting: question
                ) { question in
                    Button(role: question.deletes ? .destructive : nil) {
                        Task { await store.cleanUp(question.selection) }
                    } label: {
                        question.deletes
                            ? Text("Delete")
                            : Text("Move \(CleanupCopy.bytes(question.moved.bytes)) to Trash")
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { question in
                    Text(verbatim: question.message)
                }
            }
        case .tooOld, .failed(.locked), .failed(.macLocked):
            KitPrimaryButton(title: "Scan Again", action: scan)
        case .failed:
            KitPrimaryButton(title: "Try Again", action: scan)
        case .idle, .cleaning, .finished:
            EmptyView()
        }
    }

    private var oldMacPage: some View {
        KitScrollPage {
            KitSection {
                OlderMacRow()
            }
            if store.supportsHostRemoteUpdate {
                KitPrimaryButton(title: "Check for Updates", action: onOpenMacUpdate)
            }
        }
    }

    private func scan() {
        Task { await store.scanForCleanup() }
    }

    private func announce(_ phase: CleanupModel.Phase) {
        if let text = CleanupSpeech.announcement(for: phase, model: model) {
            AccessibilityNotification.Announcement(text).post()
        }
    }
}

struct OlderMacRow: View {
    var body: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "arrow.down.circle", tint: .blue),
            title: "Update Vetro on this Mac",
            subtitle: "The version on the Mac is too old for this."
        )
    }
}

struct CleanupHeadline: View {
    let model: CleanupModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        VStack(alignment: isLarge ? .leading : .center, spacing: 4) {
            Text(CleanupSpeech.caption(for: model))
                .font(.subheadline)
                .foregroundStyle(palette.textSecondary.color)
            value
            if model.isCleaning {
                (model.presentKind.map { Text(CleanupCopy.name(of: $0)) } ?? Text(verbatim: " "))
                    .font(.headline)
                    .foregroundStyle(palette.textSecondary.color)
                    .contentTransition(.opacity)
                    .kitAnimation(.settle, value: model.presentKind)
            }
            ForEach(CleanupSpeech.notes(for: model), id: \.self) { note in
                Text(verbatim: note)
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
            }
        }
        .multilineTextAlignment(isLarge ? .leading : .center)
        .padding(.horizontal, KitMetrics.rowInset)
        .frame(maxWidth: .infinity, alignment: isLarge ? .leading : .center)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(model.isCleaning ? [.isHeader, .updatesFrequently] : .isHeader)
        .accessibilityIdentifier("cleanup.headline")
    }

    @ViewBuilder
    private var value: some View {
        if let text = CleanupSpeech.value(for: model) {
            HStack(spacing: 10) {
                if model.isComplete || model.foundNothing {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(KitTint.green.color)
                        .accessibilityHidden(true)
                }
                Text(verbatim: text)
                    .foregroundStyle(palette.textPrimary.color)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(KitMotion.quick.animation(reduceMotion: reduceMotion), value: text)
            }
            .kitType(.moment)
        } else if model.phase == .scanning {
            Text(verbatim: "00.0 GB")
                .kitType(.moment)
                .redacted(reason: .placeholder)
                .accessibilityHidden(true)
        }
    }
}
