import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct DisplayFocusSheetView: View {
    let store: WorkspaceStore
    let displays: [DisplayDescriptor]
    @Environment(\.dismiss) private var dismiss

    private var vetroDisplayBinding: Binding<Bool> {
        Binding(
            get: { store.isVetroDisplayOn },
            set: { isOn in
                Task { await store.setVetroDisplay(isOn: isOn) }
            }
        )
    }

    private var onlyThisDisplayBinding: Binding<Bool> {
        Binding(
            get: { store.isOnlyThisDisplayOn },
            set: { isOn in
                Task { await store.setOnlyThisDisplay(isOn: isOn) }
            }
        )
    }

    var body: some View {
        KitSheet(title: "Windows", onClose: { dismiss() }, content: {
            KitScrollPage {
                ToolHintCard(store: store, tool: .windows)
                if let notice = store.displayFocusState.surfaceNoticeBanner {
                    KitCard {
                        KitRow(
                            glyph: KitRowGlyph(systemImage: "display.trianglebadge.exclamationmark", tint: .orange),
                            title: notice
                        ) {
                            Button("Dismiss") {
                                store.dismissSurfaceNotice()
                            }
                            .buttonStyle(.plain)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(palette.textAction.color)
                        }
                    }
                }
                virtualDisplaySection
                displaysSection
                focusWindowSection
                followSection
            }
        })
        .task {
            if store.displayFocusState.availableWindows.isEmpty {
                await store.refreshWindowCatalog()
            } else {
                await store.askForWindows()
            }
        }
    }

    private var isRequestPending: Bool {
        store.displayFocusState.pendingRequestID != nil
    }

    private var virtualDisplaySection: some View {
        let sizeBlock = store.block(of: .textSize)
        return KitCard {
            FunctionSwitch(.vetroDisplay, block: store.block(of: .vetroDisplay), isOn: vetroDisplayBinding)
                .disabled(isRequestPending)
            MacTextSizePicker(selection: store.deviceDisplay.choice.textSize, block: sizeBlock) { size in
                Task { await store.chooseMacTextSize(size) }
            }
            .disabled(sizeBlock != nil || isRequestPending)
            if store.offersOnlyThisDisplay {
                FunctionSwitch(
                    .onlyThisDisplay,
                    block: store.block(of: .onlyThisDisplay),
                    isOn: onlyThisDisplayBinding
                )
                .disabled(isRequestPending)
            }
        }
    }

    private var displaysSection: some View {
        KitSection(header: VetroFunction.displays.title, footer: VetroFunction.displays.sentence) {
            if displays.isEmpty {
                screenRecordingRow(orTitle: "The Mac has no display now.")
            } else {
                ForEach(displays, id: \.id) { display in
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "display", tint: .blue),
                        verbatimTitle: store.shownName(of: display),
                        verbatimSubtitle: "\(display.width)x\(display.height) @\(display.scaleFactor)x",
                        action: { Task { await store.selectDisplay(display.id) } },
                        trailing: {
                            if store.activeDisplayID == display.id, store.focusedWindowInfo == nil {
                                selectedCheck
                            }
                        }
                    )
                    .disabled(isRequestPending)
                }
            }
        }
        .home(.displays)
    }

    private var focusWindowSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                KitSectionHeader(title: VetroFunction.focusWindow.title)
                Button {
                    Task { await store.refreshWindowCatalog() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(palette.textAction.color)
                        .frame(width: 44, height: 32)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(store.displayFocusState.isLoadingWindows)
            }
            KitCard {
                windowRows
            }
            KitFooter(text: VetroFunction.focusWindow.sentence)
        }
        .home(.focusWindow)
    }

    @ViewBuilder
    private func screenRecordingRow(orTitle title: LocalizedStringResource) -> some View {
        if let block = store.inputBlockReason, block == .screenRecordingMissing {
            KitRow(title: block.title, subtitle: store.nextStep(for: block))
        } else {
            KitRow(title: title)
        }
    }

    private var followSection: some View {
        KitCard {
            Group {
                if let board = store.jobBoard, !board.isOver {
                    KitRow(
                        glyph: board.glyph,
                        title: board.headline,
                        verbatimSubtitle: board.detail(on: store.jobs.macName)
                    ) {
                        Button("Stop") {
                            Task { await store.stopFollowing() }
                        }
                        .buttonStyle(.plain)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(palette.textAction.color)
                        .accessibilityLabel(Text("Stop Following"))
                    }
                } else {
                    followRow
                }
            }
            .home(.followWindow)
        }
    }

    private var followRow: some View {
        let function = VetroFunction.followWindow
        let block = store.block(of: function)
        return BlockableRow(
            function: function,
            line: function.line(blockedBy: block),
            isBlocked: block != nil,
            action: {
                dismiss()
                Task { await store.followFrontWindow() }
            },
            trailing: { EmptyView() }
        )
    }

    @ViewBuilder private var windowRows: some View {
        if store.displayFocusState.isLoadingWindows {
            KitRow(title: "Loading Mac windows...") {
                ProgressView()
            }
        } else if store.displayFocusState.availableWindows.isEmpty {
            screenRecordingRow(orTitle: "The Mac showed no window. Tap Refresh.")
        } else {
            ForEach(store.displayFocusState.availableWindows, id: \.identity.key) { window in
                MacWindowRow(
                    title: RecentWindow(window).shownTitle,
                    detail: window.applicationName,
                    isSelected: store.focusedWindowInfo?.identity.key == window.identity.key
                ) {
                    Task { await store.focusWindow(window.identity) }
                }
                .disabled(isRequestPending || store.displayFocusState.pendingWindowListRequestID != nil)
            }
        }
    }

    private var selectedCheck: some View {
        Image(systemName: "checkmark")
            .font(.body.weight(.semibold))
            .foregroundStyle(palette.textAction.color)
            .accessibilityLabel("Selected")
    }
}
