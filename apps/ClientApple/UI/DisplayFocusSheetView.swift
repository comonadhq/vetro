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
            }
        })
        .task {
            if store.displayFocusState.availableWindows.isEmpty {
                await store.refreshWindowCatalog()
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
        }
    }

    private var displaysSection: some View {
        KitSection(header: VetroFunction.displays.title, footer: VetroFunction.displays.sentence) {
            if displays.isEmpty {
                KitRow(title: "No active displays reported by Host.")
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

    @ViewBuilder private var windowRows: some View {
        if store.displayFocusState.isLoadingWindows {
            KitRow(title: "Loading Mac windows...") {
                ProgressView()
            }
        } else if store.displayFocusState.availableWindows.isEmpty {
            KitRow(title: "No capturable windows listed.")
        } else {
            ForEach(store.displayFocusState.availableWindows, id: \.identity.windowID) { window in
                KitRow(
                    glyph: KitRowGlyph(systemImage: "macwindow", tint: .indigo),
                    verbatimTitle: window.title.isEmpty ? window.applicationName : window.title,
                    verbatimSubtitle: window.applicationName,
                    action: { Task { await store.focusWindow(window.identity) } },
                    trailing: {
                        if store.focusedWindowInfo?.identity == window.identity {
                            selectedCheck
                        }
                    }
                )
                .lineLimit(1)
                .disabled(isRequestPending)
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
