#if DEBUG
    import CoreProtocol
    import SwiftUI

    struct SampleFixture: View {
        enum Step {
            case open
            case notice
            case ownMac
            case ended
        }

        @State private var store: WorkspaceStore

        init(step: Step) {
            let backend = InMemoryClientKeychainBackend()
            let store = WorkspaceStore(
                hostStore: PairedHostStore(backend: backend),
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                networkPathMonitor: nil
            )
            store.openSample(renderer: FixturePicture.sampleRenderer)
            switch step {
            case .open: break
            case .notice:
                store.shownStore.displayFocusState.surfaceNoticeBanner = "This works with your own Mac."
            case .ownMac: store.shownStore.openPage = .ownMac
            case .ended: store.endSample()
            }
            _store = State(initialValue: store)
        }

        var body: some View {
            WorkspaceRootView(store: store)
        }
    }
#endif
