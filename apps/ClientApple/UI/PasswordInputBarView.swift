import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

enum PasswordInputBarPlace {
    static let height: CGFloat = 48
    static let expandedHeight: CGFloat = 92
    static let target: CGFloat = 44
    static let minFieldWidth: CGFloat = 160
    static let minFieldHeight: CGFloat = 36
    static let gap: CGFloat = 8
    static let edge: CGFloat = 12
    static let widest: CGFloat = 520

    static func dockHeight(isExpanded: Bool) -> CGFloat {
        isExpanded ? expandedHeight : height
    }

    static func frame(
        in layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot,
        isExpanded: Bool = false
    ) -> CGRect {
        let barHeight = dockHeight(isExpanded: isExpanded)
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
                y: max(snapshot.safeArea.top + edge, bottom - gap - barHeight),
                width: width,
                height: barHeight
            )
        }
        let container = snapshot.containerSize
        let width = min(widest, max(minFieldWidth + 100, container.width - 2 * edge))
        let bottom = container.height - snapshot.safeArea.bottom - gap
        return CGRect(
            x: (container.width - width) / 2,
            y: max(snapshot.safeArea.top + edge, bottom - barHeight),
            width: width,
            height: barHeight
        )
    }
}

extension WorkspaceStore {
    var showsPasswordBarQuickRow: Bool {
        canOfferMacPasswordButtonInBar
            || (textFocus?.isPassword != true && screenState.isManualPasswordInputOpen)
            || screenState.macPrompt?.supportsBiometricPasswordFill == true
    }
}

struct PasswordInputBarView: View {
    let store: WorkspaceStore

    @State private var showsSentCue = false
    @State private var sentCueTask: Task<Void, Never>?

    private var showsKindControls: Bool {
        store.textFocus?.isPassword != true && store.screenState.isManualPasswordInputOpen
    }

    private var isExpanded: Bool {
        store.showsPasswordBarQuickRow
    }

    var body: some View {
        Group {
            if isExpanded {
                VStack(spacing: 0) {
                    quickActionRow
                        .frame(height: PasswordInputBarPlace.target)
                        .padding(.horizontal, 12)
                    Rectangle()
                        .fill(palette.divider.color)
                        .frame(height: 0.5)
                        .padding(.horizontal, 12)
                    inputRow(showsClose: false)
                        .frame(height: 47.5)
                        .padding(.horizontal, 12)
                }
                .frame(height: PasswordInputBarPlace.expandedHeight)
                .glassEffect(
                    .regular.tint(palette.barButton.color),
                    in: .rect(cornerRadius: 20, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(palette.divider.color, lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            } else {
                inputRow(showsClose: store.screenState.isManualPasswordInputOpen)
                    .padding(.horizontal, 12)
                    .frame(height: PasswordInputBarPlace.height)
                    .glassEffect(.regular.tint(palette.barButton.color), in: .capsule)
                    .pillHighlight()
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workspace.passwordInputBar")
        .onChange(of: store.screenState.passwordSentCount) { _, _ in
            flashSentCue()
        }
        .onDisappear {
            sentCueTask?.cancel()
        }
    }

    private var quickActionRow: some View {
        HStack(spacing: 8) {
            if showsKindControls {
                if store.canOfferMacPasswordButtonInBar {
                    kindMenu
                } else {
                    kindPills
                }
            } else if store.canOfferMacPasswordButtonInBar {
                macPasswordButton
            } else if store.screenState.macPrompt?.supportsBiometricPasswordFill == true {
                Label("Mac Password Prompt", systemImage: "lock.shield.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.textSecondary.color)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if showsKindControls, store.canOfferMacPasswordButtonInBar {
                macPasswordButton
            } else if !showsKindControls,
                      store.canOfferMacPasswordButtonInBar,
                      store.screenState.macPrompt?.supportsBiometricPasswordFill == true {
                Text("Mac Prompt")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.textSecondary.color)
                    .lineLimit(1)
            }

            if store.screenState.isManualPasswordInputOpen {
                closeButton
            }
        }
    }

    private func inputRow(showsClose: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "key.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.textBarGlyph.color)
                .accessibilityHidden(true)

            PhonePasswordFieldRepresentable(store: store, kind: store.activePasswordInputKind)
                .frame(minWidth: PasswordInputBarPlace.minFieldWidth, maxWidth: .infinity)
                .frame(height: PasswordInputBarPlace.minFieldHeight)

            if showsSentCue {
                HStack(spacing: 3) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                    Text("Sent")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(palette.textReady.color)
                .transition(.opacity)
                .accessibilityHidden(true)
            }

            returnButton

            if showsClose {
                closeButton
            }
        }
    }

    private var kindPills: some View {
        HStack(spacing: 4) {
            ForEach(PasswordInputContentKind.allCases, id: \.self) { kind in
                let isSelected = store.activePasswordInputKind == kind
                Button {
                    store.setManualPasswordInputKind(kind)
                } label: {
                    Text(kind.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isSelected ? palette.textAction.color : palette.textSecondary.color)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background(
                            isSelected ? palette.textAction.color.opacity(0.16) : Color.clear,
                            in: .capsule
                        )
                        .frame(minWidth: PasswordInputBarPlace.target, minHeight: PasswordInputBarPlace.target)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("workspace.passwordBarKind.\(kind.rawValue)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("AutoFill Type")
        .accessibilityIdentifier("workspace.passwordBarKind")
    }

    private var kindMenu: some View {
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
            HStack(spacing: 4) {
                Text(store.activePasswordInputKind.title)
                    .font(.caption.weight(.semibold))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(palette.textBarGlyph.color)
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(.quaternary, in: .capsule)
            .frame(minWidth: PasswordInputBarPlace.target, minHeight: PasswordInputBarPlace.target)
            .contentShape(.rect)
        }
        .accessibilityLabel("AutoFill Type")
        .accessibilityIdentifier("workspace.passwordBarKind")
    }

    @ViewBuilder
    private var macPasswordButton: some View {
        if store.passwordFillState.isInProgress {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Filling...")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.textSecondary.color)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(.quaternary, in: .capsule)
        } else {
            let needsCheck = store.needsBiometricCheckForMacAction
            let glyph = needsCheck ? store.faceIDLockController.lockPresentation.systemImage : "key.fill"
            let accessibilityTitle: LocalizedStringResource = needsCheck
                ? store.faceIDLockController.lockPresentation.fillPasswordButtonTitle
                : "Fill Mac Password"
            Button {
                let target = store.preferredPasswordFillTarget
                Task { _ = await store.requestBiometricPasswordFill(target: target) }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: glyph)
                        .font(.caption.weight(.semibold))
                    Text("Mac Password")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .frame(height: 32)
                .background(KitButtonFill.consent.color(), in: .capsule)
                .frame(minHeight: PasswordInputBarPlace.target)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(accessibilityTitle))
            .accessibilityIdentifier("workspace.passwordBarMacPassword")
        }
    }

    private var returnButton: some View {
        Button {
            _ = store.typePasswordOnPhone([.pressReturn])
        } label: {
            Image(systemName: "return.left")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.textBarGlyph.color)
                .frame(width: 30, height: 30)
                .background(.quaternary, in: .circle)
                .frame(width: PasswordInputBarPlace.target, height: PasswordInputBarPlace.target)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Press Return")
        .accessibilityIdentifier("workspace.passwordBarReturn")
    }

    private var closeButton: some View {
        Button {
            store.closeManualPasswordInput()
        } label: {
            Image(systemName: "xmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.textSecondary.color)
                .frame(width: PasswordInputBarPlace.target, height: PasswordInputBarPlace.target)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close Password Input")
        .accessibilityIdentifier("workspace.passwordBarClose")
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
