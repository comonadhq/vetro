import CoreProtocol
import SwiftUI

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
        NavigationStack {
            List {
                if let notice = store.displayFocusState.surfaceNoticeBanner {
                    Section {
                        HStack {
                            Text(notice)
                                .font(.footnote)
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("Dismiss") {
                                store.dismissSurfaceNotice()
                            }
                            .font(.caption)
                        }
                    }
                }

                virtualDisplaySection
                displaysSection
                focusWindowSection
            }
            .navigationTitle("Display & Focus")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                if store.displayFocusState.availableWindows.isEmpty {
                    await store.refreshWindowCatalog()
                }
            }
        }
    }

    private var virtualDisplaySection: some View {
        Section {
            Toggle("Vetro Display", isOn: virtualDisplayToggleBinding)
                .disabled(!store.canMutateVirtualDisplay || store.displayFocusState.pendingRequestID != nil)
                .accessibilityIdentifier("displayFocus.vetroDisplayToggle")

            if store.isVirtualDisplayActive {
                Picker("Aspect", selection: activeAspectBinding) {
                    Text("Viewport").tag(DisplayAspect.viewport)
                    Text("16:10 Retina").tag(DisplayAspect.retina16by10)
                }
                .pickerStyle(.segmented)
                .disabled(!store.canMutateVirtualDisplay || store.displayFocusState.pendingRequestID != nil)
                .accessibilityIdentifier("displayFocus.aspectPicker")
            }
        } header: {
            Text("Vetro Display")
        } footer: {
            if !store.canMutateVirtualDisplay {
                Text("View-Only mode disables Vetro Display changes. Monitor and window viewing remain available.")
            } else {
                Text("Creates a private Retina display on your Mac matched to this screen or 16:10 Retina.")
            }
        }
    }

    private var displaysSection: some View {
        Section("Displays") {
            if displays.isEmpty {
                Text("No active displays reported by Host.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(displays, id: \.id) { display in
                    Button {
                        Task { await store.selectDisplay(display.id) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(display.name)
                                    .foregroundStyle(.primary)
                                Text("\(display.width)x\(display.height) @\(display.scaleFactor)x")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if store.activeDisplayID == display.id, store.focusedWindowInfo == nil {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    .disabled(store.displayFocusState.pendingRequestID != nil)
                }
            }
        }
    }

    private var focusWindowSection: some View {
        Section {
            if let focused = store.focusedWindowInfo {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Focused: \(focused.applicationName)")
                            .font(.subheadline.weight(.semibold))
                        if !focused.title.isEmpty {
                            Text(focused.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Exit Focus") {
                        Task { await store.exitFocusWindow() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if store.displayFocusState.isLoadingWindows {
                HStack {
                    ProgressView()
                    Text("Loading Mac windows...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else if store.displayFocusState.availableWindows.isEmpty {
                Text("No capturable windows listed.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(store.displayFocusState.availableWindows, id: \.identity.windowID) { window in
                    Button {
                        Task { await store.focusWindow(window.identity) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(window.title.isEmpty ? window.applicationName : window.title)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(window.applicationName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if store.focusedWindowInfo?.identity == window.identity {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    .disabled(store.displayFocusState.pendingRequestID != nil)
                }
            }
        } header: {
            HStack {
                Text("Focus Window")
                Spacer()
                Button("Refresh") {
                    Task { await store.refreshWindowCatalog() }
                }
                .font(.caption)
                .disabled(store.displayFocusState.isLoadingWindows)
            }
        }
    }
}
