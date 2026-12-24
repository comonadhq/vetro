#if DEBUG
    import CoreProtocol
    import SwiftUI
    import TransportCore

    enum ApprovalFixture: View {
        case strip
        case panel
        case panelFull
        case inSettings
        case inMacPanel
        case ended
        case pairAgain

        var body: some View {
            ApprovalFixtureScreen(fixture: self)
        }

        @MainActor
        static func makeConnectedStore(showsPictureOnly: Bool = false) -> WorkspaceStore {
            let backend = InMemoryClientKeychainBackend()
            let store = WorkspaceStore(
                hostStore: PairedHostStore(backend: backend),
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: FaceIDLockController(
                    authPort: FixedBiometryFixturePort(biometry: .faceID),
                    preferences: InMemoryClientPreferenceBackend()
                ),
                enableBonjour: false,
                networkPathMonitor: nil
            )
            let display = DisplayDescriptor(id: 1, name: "Studio Display", width: 2560, height: 1440, scaleFactor: 2)
            store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: true)
            store.activeTransportRoute = .localNetwork(host: "192.168.1.24", port: 47800)
            store.applyScreenSetup(ScreenSetup(
                model: .pointer,
                view: showsPictureOnly ? .full : .split,
                isKeyboardShown: !showsPictureOnly
            ))
            FixturePicture.present(on: store.videoRenderer, size: CGSize(width: 2560, height: 1600))
            return store
        }
    }

    private struct ApprovalFixtureScreen: View {
        let fixture: ApprovalFixture
        @State private var store: WorkspaceStore

        init(fixture: ApprovalFixture) {
            self.fixture = fixture
            _store = State(initialValue: Self.makeStore(for: fixture))
        }

        var body: some View {
            WorkspaceRootView(
                store: store,
                observesHardwareInput: false,
                isMacPanelPresented: fixture == .inMacPanel
            )
        }

        private static func makeStore(for fixture: ApprovalFixture) -> WorkspaceStore {
            let store = ApprovalFixture.makeConnectedStore(showsPictureOnly: fixture == .panelFull)
            guard let request = try? ApprovalRequest(
                id: UUID(),
                nonce: Data(count: ApprovalRequest.nonceByteCount),
                secondsLeft: 109,
                subject: .test
            ) else {
                return store
            }
            store.applyApprovalControl(.approvalRequest(request))
            switch fixture {
            case .strip, .inMacPanel:
                break
            case .inSettings:
                store.openPage = .settings
            case .panel, .panelFull:
                open(request.id, in: store)
            case .ended:
                open(request.id, in: store)
                store.applyApprovalControl(.approvalEnded(id: request.id, .expired))
            case .pairAgain:
                open(request.id, in: store)
                store.approvals.problem = PairingBiometrics.changed.approvalRefusal
                store.approvals.canApprove = false
            }
            return store
        }

        private static func open(_ id: UUID, in store: WorkspaceStore) {
            store.openApproval(id)
            store.approvals.problem = nil
            store.approvals.canApprove = true
        }
    }
#endif
