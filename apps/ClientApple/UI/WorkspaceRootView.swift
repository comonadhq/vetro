import CoreProtocol
import SwiftUI

struct WorkspaceRootView: View {
    let store: WorkspaceStore
    @State private var showingPairingSheet = false
    @State private var showingInputCheck = false

    private let zoomStops: [CGFloat] = [1.0, 1.5, 2.0, 3.0]

    var body: some View {
        Group {
            if case let .connected(hostName, displays, hostInputEnabled) = store.connectionState {
                connectedWorkspace(hostName: hostName, displays: displays, hostInputEnabled: hostInputEnabled)
            } else {
                lobbyView
            }
        }
        .sheet(isPresented: $showingPairingSheet) {
            PairingSheetView(store: store)
        }
        .sheet(isPresented: $showingInputCheck) {
            InputCheckSheetView(store: store)
        }
        .onChange(of: showingPairingSheet || showingInputCheck) { _, modalPresented in
            Task {
                await store.setModalPresented(modalPresented)
            }
        }
        .task {
            await store.startDiscoveryAndLoad()
        }
    }

    private var lobbyView: some View {
        NavigationStack {
            List {
                if let errorMessage = store.lastErrorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Section("Paired Macs") {
                    if store.pairedHosts.isEmpty {
                        ContentUnavailableView(
                            "No Paired Macs",
                            systemImage: "desktopcomputer",
                            description: Text("Pair a Mac on your local network using QR code or manual details.")
                        )
                    } else {
                        ForEach(store.pairedHosts) { host in
                            Button {
                                Task { try? await store.connect(to: host) }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(host.hostName)
                                            .font(.headline)
                                        Text(host.endpoints.first ?? "Local Network")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Remove", role: .destructive) {
                                    Task { await store.removeHost(host) }
                                }
                            }
                        }
                    }
                }

                if !store.discoveredHosts.isEmpty {
                    Section("Discovered on LAN") {
                        ForEach(store.discoveredHosts, id: \.self) { host in
                            HStack {
                                Label(host.serviceName, systemImage: "bonjour")
                                Spacer()
                                Text("Port \(host.port)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    LabeledContent("Mode", value: ClientRuntimeInfo.statusSummary)
                        .font(.caption)
                }
            }
            .navigationTitle("Vetro")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingInputCheck = true
                    } label: {
                        Image(systemName: "keyboard")
                    }
                    .accessibilityLabel("Input Check")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingPairingSheet = true
                    } label: {
                        Label("Pair Mac", systemImage: "qrcode.viewfinder")
                    }
                }
            }
        }
    }

    private func connectedWorkspace(
        hostName: String,
        displays: [DisplayDescriptor],
        hostInputEnabled: Bool
    ) -> some View {
        VStack(spacing: 8) {
            workspaceUtilityStrip(hostName: hostName, displays: displays, hostInputEnabled: hostInputEnabled)
            VideoDisplaySurfaceView(renderer: store.videoRenderer, cursorState: store.cursorState)
                .overlay {
                    IndirectPointerCaptureView(store: store)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            Group {
                if store.inputMode == .trackpad {
                    TrackpadSurfaceView(store: store)
                } else {
                    MacKeyboardView(store: store)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(.systemBackground))
        .background(
            PhysicalKeyboardCaptureView(
                store: store,
                shouldCaptureFocus: store.isSceneActive && !showingPairingSheet && !showingInputCheck
            )
            .frame(width: 0, height: 0)
        )
    }

    private func workspaceUtilityStrip(
        hostName: String,
        displays: [DisplayDescriptor],
        hostInputEnabled: Bool
    ) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(hostName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if !hostInputEnabled {
                    Text("View-Only")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            if displays.count > 1 {
                Menu {
                    ForEach(displays, id: \.id) { display in
                        Button(display.name) {
                            Task { await store.selectDisplay(display.id) }
                        }
                    }
                } label: {
                    Image(systemName: "display.2")
                }
            }
            Button(zoomLabel) {
                cycleZoom()
            }
            .font(.caption.monospacedDigit().weight(.semibold))
            .buttonStyle(.bordered)
            Button {
                store.inputMode = store.inputMode == .trackpad ? .macKeyboard : .trackpad
            } label: {
                Image(systemName: store.inputMode == .trackpad ? "keyboard" : "hand.tap")
            }
            .buttonStyle(.bordered)
            Button {
                showingInputCheck = true
            } label: {
                Image(systemName: "checkmark.shield")
            }
            .buttonStyle(.bordered)
            Button("Done", role: .destructive) {
                Task { await store.disconnect(reason: "user disconnected") }
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
        }
    }

    private var zoomLabel: String {
        let scale = store.cursorState.zoomScale
        if scale == floor(scale) {
            return "\(Int(scale))x"
        }
        return String(format: "%.1fx", scale)
    }

    private func cycleZoom() {
        let current = store.cursorState.zoomScale
        let nextIndex = zoomStops.firstIndex { abs($0 - current) < 0.05 }.map { ($0 + 1) % zoomStops.count } ?? 0
        store.setZoomScale(zoomStops[nextIndex])
    }
}
