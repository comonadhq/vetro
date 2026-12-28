import SwiftUI

private let palette = KitPalette.standard

struct PrivacyLockLayer: View {
    let store: WorkspaceStore
    @Environment(\.vetroOptics) private var optics
    @State private var displayedLock: UInt64?
    @State private var unfolding = false

    static func opens(_ lock: FaceIDLockController, displayedLock: UInt64?, optics: VetroOpticalPolicy) -> Bool {
        displayedLock == lock.lockGeneration && lock.isLockEnabled && !lock.shouldBlockVideoFrames
            && lock.lastAuthOutcome == .authenticated && lock.sceneState == .active && optics.motion == .full
    }

    var body: some View {
        let lock = store.faceIDLockController
        let locked = lock.shouldBlockVideoFrames
        let generation = locked ? lock.lockGeneration : nil
        let canOpen = Self.opens(lock, displayedLock: displayedLock, optics: optics)
        ZStack {
            if locked || canOpen {
                PrivacyLockOverlayView(store: store, opening: !locked && unfolding)
                    .id(lock.lockGeneration)
                    .transition(.identity)
                    .transaction { if locked { $0.disablesAnimations = true } }
            }
        }
        .onChange(of: generation, initial: true) {
            guard canOpen else {
                unfolding = false
                displayedLock = generation
                return
            }
            let current = lock.lockGeneration
            withAnimation(.easeInOut(duration: 0.3), completionCriteria: .removed) {
                unfolding = true
            } completion: {
                guard !lock.shouldBlockVideoFrames, lock.lockGeneration == current else { return }
                displayedLock = nil
                unfolding = false
            }
        }
    }
}

struct PrivacyLockOverlayView: View {
    let store: WorkspaceStore
    var opening = false
    @State private var isUnlocking = false

    private var presentation: BiometryPresentation {
        store.faceIDLockController.lockPresentation
    }

    var body: some View {
        ZStack {
            palette.canvas.color
                .ignoresSafeArea()

            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 14) {
                        PrivacyMark(
                            opening: opening,
                            active: store.faceIDLockController.sceneState == .active
                                && store.faceIDLockController.isLocked && !store.faceIDLockController.isAuthenticating
                        )

                        Group {
                            Text("Vetro Locked")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(palette.textPrimary.color)

                            statusMessageText
                                .font(.subheadline)
                                .foregroundStyle(palette.textSecondary.color)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)

                            if store.approvals.inbox.isWaitingForAnswer {
                                Text("A Mac waits for your answer. Unlock Vetro to see it.")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.textPrimary.color)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 28)
                            }

                            if store.faceIDLockController.isLockEnabled {
                                Button {
                                    triggerUnlock()
                                } label: {
                                    Label(
                                        isUnlocking ? presentation.verifyingButtonTitle : presentation
                                            .unlockButtonTitle,
                                        systemImage: presentation.systemImage
                                    )
                                    .font(.body.weight(.semibold))
                                    .frame(minWidth: 220, minHeight: 30)
                                }
                                .buttonStyle(.glassProminent)
                                .tint(KitTint.blue.color)
                                .controlSize(.large)
                                .disabled(isUnlocking)
                                .padding(.top, 14)
                            }
                        }
                        .opacity(opening ? 0 : 1)
                        .disabled(opening)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .accessibilityHidden(opening)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("workspace.privacyLockOverlay")
    }

    private var statusMessageText: Text {
        switch store.faceIDLockController.lastAuthOutcome {
        case .cancelled:
            Text(presentation.cancelledMessage)
        case let .unavailable(reason), let .failed(reason):
            Text(verbatim: reason)
        case .authenticated, .none:
            Text("Desktop preview is hidden while locked.")
        }
    }

    private func triggerUnlock() {
        guard !isUnlocking else {
            return
        }
        isUnlocking = true
        Task {
            defer { isUnlocking = false }
            _ = await store.unlockWithFaceID()
        }
    }
}

private struct PrivacyMark: View {
    let opening: Bool
    let active: Bool
    @Environment(\.vetroOptics) private var optics
    @State private var tilt = 0.0
    private let side: CGFloat = 66

    var body: some View {
        let open: CGFloat = opening ? 1 : 0
        let reflects = active && optics.reflectsTilt && !opening
        let shift = reflects ? tilt : 0
        ZStack {
            if optics.glass {
                PrivacyDots().frame(width: 196, height: 88)
            }
            VetroMark(open: open)
                .frame(width: side, height: side)
                .overlay {
                    if optics.glass { reflection(open: open, tilt: shift) }
                }
        }
        .frame(height: 88)
        .background {
            if reflects {
                PrivacyTilt { sample in
                    tilt += (sample - tilt) * 0.28
                }
            }
        }
        .onChange(of: reflects) { if !reflects { tilt = 0 } }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func reflection(open: CGFloat, tilt: CGFloat) -> some View {
        let distance = VetroMarkShape.refraction(at: side)
        return PrivacyDots()
            .frame(width: 196, height: 88)
            .offset(x: distance * (1 + tilt * 0.65))
            .frame(width: side, height: side)
            .environment(\.colorScheme, .dark)
            .overlay {
                Rectangle().fill(
                    LinearGradient(
                        colors: [.white.opacity(0.036), .white.opacity(0.36), .white.opacity(0.036)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: side * 2, height: 12)
                .rotationEffect(.degrees(-25.9))
                .offset(y: 22 * tilt)
            }
            .clipShape(VetroMarkShape(pane: .lid, open: open))
    }
}

private struct PrivacyTilt: UIViewRepresentable {
    let update: @MainActor (Double) -> Void

    func makeCoordinator() -> TiltReader { TiltReader(.reflection) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        context.coordinator.start(in: view, onChange: update)
        return view
    }

    func updateUIView(_: UIView, context _: Context) {}

    static func dismantleUIView(_: UIView, coordinator: TiltReader) { coordinator.stop() }
}

private struct PrivacyDots: View {
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            for row in -4 ... 4 {
                for column in -10 ... 10 {
                    let x = CGFloat(column) * 9
                    let y = CGFloat(row) * 9
                    let strength = max(0, 1 - hypot(x / 98, y / 44))
                    let dot = CGRect(x: center.x + x - 1, y: center.y + y - 1, width: 2, height: 2)
                    context.fill(Path(ellipseIn: dot), with: .color(.primary.opacity(strength * 0.22)))
                }
            }
        }
    }
}
