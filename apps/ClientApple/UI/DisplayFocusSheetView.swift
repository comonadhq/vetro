import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct DisplayFocusSheetView: View {
    let store: WorkspaceStore
    let displays: [DisplayDescriptor]
    @Environment(\.dismiss) private var dismiss

    private var activeAspectBinding: Binding<DisplayAspect> {
        Binding(
            get: { store.displayFocusState.activeVirtualDisplayAspect ?? .viewport },
            set: { aspect in
                Task { await store.setVirtualDisplayAspect(aspect) }
            }
        )
    }

    private var virtualDisplayToggleBinding: Binding<Bool> {
        Binding(
            get: { store.isVirtualDisplayActive },
            set: { enabled in
                Task {
                    if enabled {
                        let aspect = store.displayFocusState.activeVirtualDisplayAspect ?? .viewport
                        await store.enableVirtualDisplay(aspect: aspect)
                    } else {
                        await store.disableVirtualDisplay()
                    }
                }
            }
        )
    }

    var body: some View {
        KitSheet(title: "Display & Focus", onClose: { dismiss() }, content: {
            KitScrollPage {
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

    nonisolated static func virtualDisplayFooter(canMutate: Bool) -> LocalizedStringResource {
        canMutate
            ? "Creates a private Retina display on your Mac matched to this screen or 16:10 Retina."
            : "View-Only mode disables Vetro Display changes. Monitor and window viewing remain available."
    }

    nonisolated static func virtualDisplayUnavailableHint(canMutate: Bool) -> LocalizedStringResource? {
        WorkspaceAccessibilityCopy.remoteInputHint(isInputEnabled: canMutate)
    }

    private var virtualDisplaySection: some View {
        KitSection(
            header: "Vetro Display",
            footer: Self.virtualDisplayFooter(canMutate: store.canMutateVirtualDisplay)
        ) {
            KitRow(
                glyph: KitRowGlyph(systemImage: "rectangle.inset.filled.and.person.filled", tint: .teal),
                title: "Vetro Display"
            ) {
                Toggle("Vetro Display", isOn: virtualDisplayToggleBinding)
                    .labelsHidden()
                    .disabled(!store.canMutateVirtualDisplay || isRequestPending)
                    .accessibilityHint(
                        Self.virtualDisplayUnavailableHint(canMutate: store.canMutateVirtualDisplay)
                            .map { Text($0) } ?? Text(verbatim: "")
                    )
                    .accessibilityIdentifier("displayFocus.vetroDisplayToggle")
            }
            if store.isVirtualDisplayActive {
                Picker("Aspect", selection: activeAspectBinding) {
                    Text("Viewport").tag(DisplayAspect.viewport)
                    Text("16:10 Retina").tag(DisplayAspect.retina16by10)
                }
                .pickerStyle(.segmented)
                .disabled(!store.canMutateVirtualDisplay || isRequestPending)
                .accessibilityHint(
                    Self.virtualDisplayUnavailableHint(canMutate: store.canMutateVirtualDisplay)
                        .map { Text($0) } ?? Text(verbatim: "")
                )
                .accessibilityIdentifier("displayFocus.aspectPicker")
                .padding(.horizontal, KitMetrics.rowInset)
                .padding(.vertical, 12)
            }
        }
    }

    private var displaysSection: some View {
        KitSection(header: "Displays") {
            if displays.isEmpty {
                KitRow(title: "No active displays reported by Host.")
            } else {
                ForEach(displays, id: \.id) { display in
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "display", tint: .blue),
                        verbatimTitle: display.name,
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
                if let focused = store.focusedWindowInfo {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "macwindow", tint: .purple),
                        title: "Focused: \(focused.applicationName)",
                        verbatimSubtitle: focused.title.isEmpty ? nil : focused.title
                    ) {
                        Button("Exit Focus") {
                            Task { await store.exitFocusWindow() }
                        }
                        .buttonStyle(.plain)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(palette.textAction.color)
                    }
                }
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
