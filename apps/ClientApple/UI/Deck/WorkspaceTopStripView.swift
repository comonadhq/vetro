import SwiftUI
import TransportCore

private let palette = KitPalette.standard

enum WorkspaceTopStripActions {
    @MainActor
    static func disconnectImmediately(store: WorkspaceStore) async {
        await store.disconnect(reason: "user disconnected")
    }
}

struct WorkspaceTopStripView: View {
    let store: WorkspaceStore
    let hostName: String
    let route: TransportRoute?
    let badge: WorkspaceAccessBadge?
    let height: CGFloat
    let onOpenConnectionCheck: (() -> Void)?
    let onReadOnlyTap: () -> Void

    private var controlSize: CGFloat {
        min(36, height)
    }

    var body: some View {
        HStack(spacing: 6) {
            WorkspaceDisconnectButton(size: controlSize) {
                Task { await WorkspaceTopStripActions.disconnectImmediately(store: store) }
            }
            Spacer(minLength: 0)
            WorkspaceStatusPill(
                hostName: hostName,
                route: route,
                badge: badge,
                height: controlSize,
                onTap: onOpenConnectionCheck,
                onReadOnlyTap: onReadOnlyTap
            )
            .layoutPriority(-1)
            Spacer(minLength: 0)
            WorkspaceMacMenuButton(store: store, buttonSize: controlSize)
        }
        .frame(height: height)
    }
}

struct WorkspaceDisconnectButton: View {
    let size: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(palette.textBarGlyph.color)
                .frame(width: size, height: size)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .circle)
        .accessibilityLabel("Disconnect")
        .accessibilityHint("Ends the active Session")
        .accessibilityIdentifier("workspace.disconnectButton")
    }
}

struct WorkspaceFullScreenTrackpadButton: View {
    let store: WorkspaceStore
    let size: CGFloat

    var body: some View {
        let isOn = store.isFullScreenTrackpadMode
        Button {
            store.toggleFullScreenTrackpadMode()
        } label: {
            Image(systemName: isOn ? "rectangle.and.hand.point.up.left.fill" : "rectangle.and.hand.point.up.left")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(isOn ? Color.white : palette.textBarGlyph.color)
                .frame(width: size, height: size)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(
            .regular.tint(isOn ? KitTint.blue.color : palette.barButton.color).interactive(),
            in: .circle
        )
        .accessibilityLabel("Trackpad Mode")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityHint(
            Text(WorkspaceAccessibilityCopy.fullScreenTrackpadHint(isInputEnabled: store.isEffectiveInputEnabled))
        )
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityIdentifier("workspace.fullScreenTrackpadButton")
    }
}

struct WorkspaceMacMenuButton: View {
    let store: WorkspaceStore
    let buttonSize: CGFloat

    var body: some View {
        Menu {
            WorkspaceMacMenuContent(store: store)
        } label: {
            Image(systemName: "desktopcomputer")
                .font(.system(size: buttonSize * 0.4, weight: .semibold))
                .foregroundStyle(palette.textBarGlyph.color)
                .frame(width: buttonSize, height: buttonSize)
                .contentShape(.circle)
        }
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .circle)
        .accessibilityLabel("Mac")
        .accessibilityHint("Opens Mac resources, power, and care controls")
        .accessibilityIdentifier("workspace.macMenuButton")
    }
}

struct WorkspaceMacMenuContent: View {
    let store: WorkspaceStore

    var body: some View {
        let items = WorkspaceMacMenuItem.items(
            canControlHostPower: store.canControlHostPower,
            canControlHostCare: store.canControlHostCare,
            supportsHostRemoteUpdate: store.supportsHostRemoteUpdate
        )
        ForEach(items, id: \.self) { item in
            menuRow(item)
        }
    }

    @ViewBuilder
    private func menuRow(_ item: WorkspaceMacMenuItem) -> some View {
        switch item {
        case .macResources:
            Button {
                Task { await store.openResourceSheet() }
            } label: {
                Label("Mac Resources", systemImage: "gauge.with.dots.needle.33percent")
            }
        case .macUpdate:
            Button {
                Task { await store.openHostUpdateSheet() }
            } label: {
                Label("Mac App Update…", systemImage: "arrow.down.circle")
            }
        case .lockMac:
            Button {
                Task { await store.requestLockMac() }
            } label: {
                Label("Lock Mac", systemImage: "lock")
            }
        case .sleepMac:
            Button(role: .destructive) {
                store.presentSleepConfirmation()
            } label: {
                Label("Sleep Mac…", systemImage: "moon.zzz")
            }
        case .clearCaches:
            Button {
                Task { await store.openCleanupSheet() }
            } label: {
                Label("Clear Caches…", systemImage: "trash")
            }
        case .removeApp:
            Button {
                Task { await store.openRemoveAppSheet() }
            } label: {
                Label("Remove App…", systemImage: "app.badge.checkmark")
            }
        }
    }
}
