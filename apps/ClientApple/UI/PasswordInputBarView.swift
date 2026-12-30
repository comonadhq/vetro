import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

enum PasswordInputBarPlace {
    static let height: CGFloat = 48
    static let minFieldWidth: CGFloat = 160
    static let minFieldHeight: CGFloat = 36
    static let gap: CGFloat = 8
    static let edge: CGFloat = 12
    static let widest: CGFloat = 520

    static func frame(in layout: WorkspaceLayoutRects, snapshot: FoldGeometrySnapshot) -> CGRect {
        let area: CGRect
        if let keyboard = layout.keyboard, [.row, .sides].contains(keyboard.arrangement) {
            let isBesideKeys = keyboard.arrangement == .sides
            let row = keyboard.free(in: keyboard.frame)
            area = isBesideKeys ? (layout.trackpadFrame ?? row) : layout.trackpadFrame.map { trackpad in
                let (left, right) = (max(row.minX, trackpad.minX), min(row.maxX, trackpad.maxX))
                return CGRect(x: left, y: row.minY, width: right - left, height: row.height)
            } ?? row
            let bottom = isBesideKeys ? area.maxY : area.minY
            let width = min(widest, max(minFieldWidth + 100, area.width - 2 * edge))
            return CGRect(
                x: area.minX + max(edge, (area.width - width) / 2),
                y: max(snapshot.safeArea.top + edge, bottom - gap - height),
                width: width,
                height: height
            )
        }
        let container = snapshot.containerSize
        let width = min(widest, max(minFieldWidth + 100, container.width - 2 * edge))
        let bottom = container.height - snapshot.safeArea.bottom - gap
        return CGRect(
            x: (container.width - width) / 2,
            y: max(snapshot.safeArea.top + edge, bottom - height),
            width: width,
            height: height
        )
    }
}

struct PasswordInputBarView: View {
    let store: WorkspaceStore

    @State private var showsSentCue = false
    @State private var sentCueTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "key.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.textBarGlyph.color)
                .accessibilityHidden(true)

            PhonePasswordFieldRepresentable(store: store, kind: store.activePasswordInputKind)
                .frame(minWidth: PasswordInputBarPlace.minFieldWidth, maxWidth: .infinity)
                .frame(height: PasswordInputBarPlace.minFieldHeight)

            if showsSentCue {
                Text("Sent")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.textSecondary.color)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }

            if store.textFocus?.isPassword != true, store.screenState.isManualPasswordInputOpen {
                kindPicker
            }

            if store.canOfferMacPasswordButtonInBar {
                macPasswordButton
            }

            if store.screenState.isManualPasswordInputOpen {
                Button {
                    store.closeManualPasswordInput()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.textSecondary.color)
                        .frame(width: 30, height: 30)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Password Input")
                .accessibilityIdentifier("workspace.passwordBarClose")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: PasswordInputBarPlace.height)
        .glassEffect(.regular.tint(palette.barButton.color), in: .capsule)
        .pillHighlight()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace.passwordInputBar")
        .onChange(of: store.screenState.passwordSentCount) { _, _ in
            flashSentCue()
        }
        .onDisappear {
            sentCueTask?.cancel()
        }
    }

    private var kindPicker: some View {
        Menu {
            ForEach(PasswordInputContentKind.allCases, id: \.self) { kind in
                Button {
                    store.setManualPasswordInputKind(kind)
                } label: {
                    if store.activePasswordInputKind == kind {
                        Label { Text(kind.title) } icon: { Image(systemName: "checkmark") }
                    } else {
                        Text(kind.title)
                    }
                }
            }
        } label: {
            Text(store.activePasswordInputKind.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.textBarGlyph.color)
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(.quaternary, in: .capsule)
        }
        .accessibilityLabel("AutoFill Type")
        .accessibilityIdentifier("workspace.passwordBarKind")
    }

    @ViewBuilder
    private var macPasswordButton: some View {
        if store.passwordFillState.isInProgress {
            ProgressView()
                .controlSize(.small)
                .frame(width: 32, height: 32)
        } else {
            Button {
                let target = store.preferredPasswordFillTarget
                Task { _ = await store.requestBiometricPasswordFill(target: target) }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: store.faceIDLockController.lockPresentation.systemImage)
                        .font(.caption.weight(.semibold))
                    Text("Mac Password")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Color.accentColor, in: .capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(store.faceIDLockController.lockPresentation.fillPasswordButtonTitle))
            .accessibilityIdentifier("workspace.passwordBarMacPassword")
        }
    }

    private func flashSentCue() {
        sentCueTask?.cancel()
        withAnimation(.easeInOut(duration: 0.15)) {
            showsSentCue = true
        }
        sentCueTask = Task {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                showsSentCue = false
            }
        }
    }
}
