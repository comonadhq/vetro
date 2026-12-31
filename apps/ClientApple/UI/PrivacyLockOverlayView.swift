import SwiftUI

private let palette = KitPalette.standard

struct PrivacyLockLayer: View {
    let store: WorkspaceStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false
    @State private var isFading = false

    var body: some View {
        let lock = store.faceIDLockController
        ZStack {
            if lock.isLocked || isShown {
                PrivacyLockOverlayView(store: store, isClearing: !lock.isLocked)
                    .id(lock.lockGeneration)
                    .opacity(isFading && !lock.isLocked ? 0 : 1)
                    .allowsHitTesting(lock.isLocked || !isFading)
                    .transition(.identity)
            }
        }
        .onChange(of: lock.isLocked, initial: true) { _, isLocked in
            isFading = false
            if isLocked {
                isShown = true
            } else if isShown {
                Task { await clear() }
            }
        }
        .onChange(of: lock.canUnlockByItself, initial: true) { _, isDue in
            if isDue {
                Task { await store.unlockWithFaceID(byItself: true) }
            }
        }
    }

    private func clear() async {
        let lock = store.faceIDLockController
        let generation = lock.lockGeneration
        await store.waitForPicture()
        guard !lock.isLocked, lock.lockGeneration == generation else {
            return
        }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24), completionCriteria: .removed) {
            isFading = true
        } completion: {
            guard !lock.isLocked, lock.lockGeneration == generation else {
                return
            }
            isShown = false
            isFading = false
            store.privacyCoverCoordinator.forgetFrost()
        }
    }
}

struct PrivacyLockOverlayView: View {
    let store: WorkspaceStore
    var isClearing = false
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var isReasonFocused: Bool

    private var lock: FaceIDLockController {
        store.faceIDLockController
    }

    private var showsPlate: Bool {
        !isClearing && !lock.isAuthenticating && !lock.canUnlockByItself && lock.sceneState == .active
    }

    var body: some View {
        let frost = store.privacyCoverCoordinator.frost
        ZStack {
            PrivacyFrostView(frost: frost)
            if frost == nil, lock.lockGeneration == 0, !showsPlate {
                VetroMark()
                    .frame(width: 56, height: 56)
                    .transition(.opacity)
            }
            if showsPlate {
                GeometryReader { proxy in
                    ScrollView {
                        plate
                            .frame(maxWidth: 340)
                            .padding(24)
                            .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: showsPlate)
        .accessibilityHidden(isClearing)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isClearing ? [] : .isModal)
        .accessibilityIdentifier("workspace.privacyLockOverlay")
    }

    private var plate: some View {
        VStack(spacing: 10) {
            if store.approvals.inbox.isWaitingForAnswer {
                Text("A Mac waits for your answer. Unlock Vetro to see it.")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.textPrimary.color)
            }
            VStack(spacing: 10) {
                Text("Vetro Locked")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(palette.textPrimary.color)
                message
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($isReasonFocused)
            button
                .padding(.top, 8)
            if store.privacyChoice.takesPasscode {
                Button("Use Passcode") {
                    Task { await store.unlockWithPasscode() }
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.textAction.color)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
                .accessibilityIdentifier("workspace.usePasscode")
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .background(palette.card.color, in: .rect(cornerRadius: KitMetrics.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KitMetrics.cardRadius, style: .continuous)
                .strokeBorder(palette.divider.color)
        }
        .shadow(color: .black.opacity(0.14), radius: 24, y: 10)
        .task {
            try? await Task.sleep(for: .milliseconds(400))
            isReasonFocused = true
        }
    }

    private var message: Text {
        switch lock.lastAuthOutcome {
        case let .unavailable(reason), let .failed(reason):
            Text(verbatim: reason)
        case .lockedOut:
            Text(lock.lockPresentation.lockoutMessage)
        case .authenticated, .passcode, .cancelled, .interrupted, .none:
            Text("Unlock it to see your Macs.")
        }
    }

    @ViewBuilder
    private var button: some View {
        switch lock.lastAuthOutcome {
        case .unavailable:
            KitPrimaryButton(title: "Open Settings", systemImage: "gear") {
                if let settings = URL(string: UIApplication.openSettingsURLString) {
                    openURL(settings)
                }
            }
        case .failed, .lockedOut:
            KitPrimaryButton(title: "Try Again", systemImage: lock.lockPresentation.systemImage, action: unlock)
        case .authenticated, .passcode, .cancelled, .interrupted, .none:
            if lock.isLockEnabled {
                KitPrimaryButton(
                    title: lock.lockPresentation.unlockButtonTitle,
                    systemImage: lock.lockPresentation.systemImage,
                    action: unlock
                )
            }
        }
    }

    private func unlock() {
        Task { await store.unlockWithFaceID() }
    }
}
