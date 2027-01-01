#if DEBUG
    import AVFoundation
    import SwiftUI
    import UIKit

    enum PrivacyCoverFixture: View {
        case relaxed
        case zoomed
        case strong
        case plain
        case locked
        case noMatch
        case notAllowed

        var body: some View {
            MadeOnce { PrivacyCoverFixtureScreen(fixture: self) }
        }

        fileprivate var cells: Int? {
            switch self {
            case .relaxed: frostCells(.soft, zoom: 1)
            case .zoomed: frostCells(.soft, zoom: 4)
            case .strong, .locked, .noMatch, .notAllowed: frostCells(.strong, zoom: 1)
            case .plain: frostCells(.plain, zoom: 1)
            }
        }

        fileprivate var outcome: BiometricAuthOutcome? {
            switch self {
            case .relaxed, .zoomed, .strong, .plain: nil
            case .locked: .cancelled
            case .noMatch: .failed(String(localized: biometryPresentation(.faceID).failedMessage))
            case .notAllowed: .unavailable(String(localized: biometryPresentation(.faceID).unavailableMessage))
            }
        }
    }

    private struct PrivacyCoverFixtureScreen: View {
        let fixture: PrivacyCoverFixture
        @State private var store: WorkspaceStore
        @State private var frost: PrivacyFrost?
        @State private var isSampled = false

        init(fixture: PrivacyCoverFixture) {
            self.fixture = fixture
            let preferences = InMemoryClientPreferenceBackend()
            preferences.set(fixture.outcome != nil, forKey: FaceIDLockController.preferenceKey)
            let lock = FaceIDLockController(
                authPort: FixedBiometryFixturePort(biometry: .faceID, outcome: fixture.outcome ?? .authenticated),
                preferences: preferences
            )
            let backend = InMemoryClientKeychainBackend()
            _store = State(initialValue: WorkspaceStore(
                hostStore: PairedHostStore(backend: backend),
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: lock,
                enableBonjour: false,
                networkPathMonitor: nil
            ))
        }

        var body: some View {
            ZStack {
                WorkspaceFixture.split
                if isSampled {
                    PrivacyFrostView(frost: frost)
                    if fixture.outcome != nil {
                        PrivacyLockOverlayView(store: store)
                    }
                }
            }
            .background { WindowReader { sample($0) } }
        }

        private func sample(_ window: UIWindow) {
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                frost = fixture.cells.flatMap {
                    PrivacyFrostSampler.frost(of: window, cells: $0, picture: Self.picture(in: window.layer))
                }
                store.privacyCoverCoordinator.show(frost)
                if fixture.outcome != nil {
                    _ = await store.unlockWithFaceID(byItself: true)
                }
                isSampled = true
            }
        }

        private static func picture(in layer: CALayer) -> AVSampleBufferDisplayLayer? {
            layer as? AVSampleBufferDisplayLayer ?? layer.sublayers?.lazy.compactMap { picture(in: $0) }.first
        }
    }

    private struct WindowReader: UIViewRepresentable {
        let found: (UIWindow) -> Void

        final class Probe: UIView {
            var found: ((UIWindow) -> Void)?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                if let window, let found {
                    self.found = nil
                    found(window)
                }
            }
        }

        func makeUIView(context _: Context) -> Probe {
            let probe = Probe()
            probe.found = found
            return probe
        }

        func updateUIView(_: Probe, context _: Context) {}
    }
#endif
