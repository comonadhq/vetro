import CoreProtocol
import SwiftUI
import UIKit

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

    nonisolated static func vetroDisplayText(isPad: Bool) -> LocalizedStringResource {
        isPad
            ? "Gives the Mac a display in the shape of this iPad."
            : "Gives the Mac a display in the shape of this iPhone."
    }

    nonisolated static func virtualDisplayUnavailableHint(canMutate: Bool) -> LocalizedStringResource? {
        WorkspaceAccessibilityCopy.remoteInputHint(isInputEnabled: canMutate)
    }

    private var virtualDisplaySection: some View {
        KitSection(footer: vetroDisplayFooter) {
            KitRow(
                glyph: KitRowGlyph(systemImage: "rectangle.inset.filled.and.person.filled", tint: .teal),
                title: "Vetro Display",
                subtitle: Self.vetroDisplayText(isPad: UIDevice.current.userInterfaceIdiom == .pad)
            ) {
                Toggle("Vetro Display", isOn: vetroDisplayBinding)
                    .labelsHidden()
                    .disabled(!store.canMutateVirtualDisplay || isRequestPending)
                    .accessibilityHint(
                        Self.virtualDisplayUnavailableHint(canMutate: store.canMutateVirtualDisplay)
                            .map { Text($0) } ?? Text(verbatim: "")
                    )
                    .accessibilityIdentifier("windows.vetroDisplay")
            }
            if offersTextSizes {
                MacTextSizePicker(selection: store.deviceDisplay.choice.textSize) { size in
                    Task { await store.chooseMacTextSize(size) }
                }
                .disabled(!store.canMutateVirtualDisplay || isRequestPending)
            }
        }
    }

    private var offersTextSizes: Bool {
        store.isVirtualDisplayActive && store.deviceDisplay.fit?.offersTextSizes != false
    }

    private var vetroDisplayFooter: LocalizedStringResource? {
        guard store.canMutateVirtualDisplay else {
            return "View-Only mode disables Vetro Display changes. Monitor and window viewing remain available."
        }
        return offersTextSizes
            ? "Large shows bigger Mac text. More Space shows more of the Mac."
            : nil
    }

    private var displaysSection: some View {
        KitSection(header: "Displays") {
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
    }

    private var focusWindowSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                KitSectionHeader(title: "Focus Window")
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
        }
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
