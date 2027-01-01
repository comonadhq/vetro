#if DEBUG
    import CoreProtocol
    import SwiftUI

    enum FitFixture: View {
        case offer
        case working
        case fitted

        var body: some View {
            MadeOnce { FitFixtureScreen(fixture: self) }
        }
    }

    private struct FitFixtureScreen: View {
        private static let own = display(1, width: 2560, height: 1440)
        private static let fitted = display(77, width: 514, height: 960)

        @State private var store: WorkspaceStore

        init(fixture: FitFixture) {
            _store = State(initialValue: Self.makeStore(for: fixture))
        }

        var body: some View {
            WorkspaceRootView(store: store)
                .environment(\.noticeTimes, NoticeTimes(short: .seconds(600), long: .seconds(600)))
        }

        private static func makeStore(for fixture: FitFixture) -> WorkspaceStore {
            let store = WorkspaceStore(
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                networkPathMonitor: nil
            )
            let display = fixture == .fitted ? fitted : own
            store.connectionState = .connected(
                hostName: "Studio Mac",
                displays: fixture == .fitted ? [own, fitted] : [own],
                hostInputEnabled: true
            )
            store.activeDisplayID = display.id
            store.activeTransportRoute = .localNetwork(host: "192.168.1.24", port: 47800)
            store.sessionStateMachine = (try? FixtureSession.agreed()) ?? store.sessionStateMachine
            store.screenState.isLeftHanded = ProcessInfo.processInfo.arguments.contains("--vetro-ui-test-left-handed")
            store.touchAndToolbar.hasEndedPractice = true
            store.productivity.fitOffer = FitOfferMemory(isOn: true)
            store.applyScreenSetup(ScreenSetup(
                model: .pointer,
                view: fixture == .offer ? .split : .full,
                isKeyboardShown: fixture == .offer
            ))
            FixturePicture.present(
                on: store.videoRenderer,
                size: CGSize(width: Int(display.width) * 2, height: Int(display.height) * 2)
            )
            show(fixture, in: store)
            return store
        }

        private static func display(_ id: UInt32, width: UInt16, height: UInt16) -> DisplayDescriptor {
            DisplayDescriptor(id: id, name: "Display \(id)", width: width, height: height, scaleFactor: 2)
        }

        private static func show(_ fixture: FitFixture, in store: WorkspaceStore) {
            let plan = FitPlan(start: .person)
            switch fixture {
            case .offer:
                break
            case .working:
                store.deviceDisplay.fitting = .makingDisplay(plan, window: WindowKey(windowID: 11, ownerPID: 400))
            case .fitted:
                store.deviceDisplay.fitting = .fitted(plan)
                store.deviceDisplay.vetroDisplayID = fitted.id
                store.deviceDisplay.choice.isOn = true
            }
        }
    }
#endif
