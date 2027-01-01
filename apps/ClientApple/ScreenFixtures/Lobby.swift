#if DEBUG
    import CoreProtocol
    import CryptoNoise
    import Foundation
    import NetworkAdapters
    import SwiftUI
    import TransportCore

    enum LobbyFixture: View {
        case populated
        case empty
        case found
        case sent
        case networkOff
        case sameWiFi
        case away
        case back
        case awayPage
        case awayPageHere
        case signedIn
        case search
        case searchEmpty
        case asleep
        case asleepNoWake
        case trying
        case pairAgain
        case tailscaleOff
        case noNetwork
        case waiting
        case reconnecting
        case home
        case checking

        fileprivate var query: String {
            switch self {
            case .populated, .empty, .found, .sent, .networkOff, .asleep, .asleepNoWake, .trying, .pairAgain,
                 .tailscaleOff, .noNetwork, .waiting, .reconnecting, .home, .checking, .sameWiFi, .away, .back,
                 .awayPage, .awayPageHere, .signedIn:
                ""
            case .search: "mac"
            case .searchEmpty: "zzz"
            }
        }

        fileprivate var isOnlyLocal: Bool {
            [.home, .sameWiFi, .away, .back, .awayPage, .awayPageHere].contains(self)
        }

        fileprivate var hasAnswer: Bool {
            ![.away, .awayPage, .noNetwork, .checking, .tailscaleOff].contains(self)
        }

        fileprivate var hasMacs: Bool {
            ![.empty, .found, .sent, .networkOff].contains(self)
        }

        var body: some View {
            MadeOnce { LobbyFixtureScreen(fixture: self) }
        }
    }

    struct NarrowLobbyFixture: View {
        var body: some View {
            LobbyFixture.populated
                .environment(\.horizontalSizeClass, .compact)
                .frame(width: 402)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
        }
    }

    private struct LobbyFixtureScreen: View {
        private static let fixtureNow: Int64 = 1_796_620_000
        private static let studioKey = NoisePrivateKey().publicKey.hexString
        private static let bookKey = NoisePrivateKey().publicKey.hexString

        let fixture: LobbyFixture
        private let hostStore: PairedHostStore
        private let studioHost: PairedHostRecord
        private let laptopHost: PairedHostRecord
        @State private var store: WorkspaceStore

        init(fixture: LobbyFixture) {
            self.fixture = fixture
            let backend = InMemoryClientKeychainBackend()
            hostStore = PairedHostStore(backend: backend)
            studioHost = PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: Self.studioKey,
                endpoints: ["lan://192.168.1.24:47800"]
                    + (fixture.isOnlyLocal ? [] : ["ts://studio-vetro.tail1a2b3.ts.net"]),
                pairedAtUnixSeconds: Self.fixtureNow - 86400,
                lastConnectedAtUnixSeconds: Self.fixtureNow - 1200,
                stableNodeID: "nStudio1CNTRL",
                wakeMACAddresses: fixture.hasMacs ? ["02:11:22:33:44:55"] : []
            )
            laptopHost = PairedHostRecord(
                hostName: "MacBook Pro",
                publicKeyHex: Self.bookKey,
                endpoints: ["lan://192.0.2.31:47800"]
                    + (fixture == .checking ? ["ts://book-vetro.tail1a2b3.ts.net"] : []),
                pairedAtUnixSeconds: Self.fixtureNow - 43200,
                lastConnectedAtUnixSeconds: Self.fixtureNow - 3600
            )
            let store = Self.makeStore(backend: backend, hostStore: hostStore, hasAnswer: fixture.hasAnswer)
            switch fixture {
            case .populated, .search, .searchEmpty, .asleep, .asleepNoWake, .trying, .pairAgain, .noNetwork, .waiting,
                 .reconnecting, .signedIn:
                Self.seedRunningTailnet(in: store)
            case .tailscaleOff:
                store.isRemoteAccessOn = false
            case .found:
                store.setDiscoveredHostsForTesting([Self.foundMac])
            case .checking:
                store.tailnetNodeState = .starting
            case .sent:
                store.noteAddressSent(true)
                store.nearby.beat = .seconds(3600)
                store.nearby.events = { AsyncStream { _ in } }
                store.askForLocalNetwork()
            case .networkOff:
                store.nearby.beat = .milliseconds(10)
                store.nearby.events = { AsyncStream { $0.yield(.access(isAllowed: false)) } }
                store.askForLocalNetwork()
            case .empty:
                store.nearby.beat = .seconds(3600)
                store.nearby.events = { AsyncStream { _ in } }
            case .home, .sameWiFi, .away, .back, .awayPage, .awayPageHere:
                break
            }
            if fixture == .asleep {
                store.wakeEntitlementStatusProvider = { .granted }
                store.wakeHasLocalNetworkOverride = { true }
            }
            if fixture == .asleepNoWake {
                store.wakeEntitlementStatusProvider = { .missing }
            }
            _store = State(initialValue: store)
        }

        var body: some View {
            screen.task {
                guard fixture.hasMacs else {
                    return
                }
                _ = try? await hostStore.saveHost(studioHost)
                _ = try? await hostStore.saveHost(laptopHost)
                await store.loadPairedHosts()
                guard fixture != .checking else { return }
                store.firstScreen.facts = [
                    Self.studioKey: MacFact(condition: .awake, atUnixSeconds: Self.fixtureNow),
                    Self.bookKey: MacFact(
                        condition: .asleep,
                        atUnixSeconds: Self.fixtureNow,
                        sample: BatterySample(
                            battery: MacBattery(percent: 82, isCharging: true),
                            atUnixSeconds: Self.fixtureNow
                        )
                    )
                ]
                store.firstScreen.windows[Self.studioKey] = Self.recentWindows
                if let route = studioHost.parsedRoutes.last {
                    store.firstScreen.routes[Self.studioKey] = ConfirmedRoute(
                        route: route, at: Self.fixtureNow, host: studioHost
                    )
                }
                store.firstScreen.sessionEnds[Self.studioKey] = Self.fixtureNow
                switch fixture {
                case .asleep, .asleepNoWake: store.showSessionEnd(.macSlept, of: studioHost)
                case .trying:
                    store.firstScreen.facts[Self.studioKey] = MacFact(
                        condition: .asleep, atUnixSeconds: Self.fixtureNow
                    )
                    store.pendingConnectAttempt = PendingConnectAttempt(
                        token: UUID(),
                        hostPublicKeyHex: Self.studioKey,
                        hostName: studioHost.hostName,
                        macSeenAtUnixSeconds: nil,
                        way: .wifi,
                        hasPlan: true,
                        staysInList: true
                    )
                case .pairAgain: store.showSessionEnd(.accessRemoved, of: studioHost)
                case .tailscaleOff:
                    store.firstScreen.facts[Self.studioKey] = nil
                    store.firstScreen.missedChecks[Self.studioKey] = .next(
                        after: nil, reason: .noAnswer, at: Self.fixtureNow
                    )
                    store.showSessionEnd(.networkFailed, of: studioHost)
                case .noNetwork:
                    store.firstScreen.facts[Self.studioKey] = nil
                    store.failoverTargetHost = studioHost
                    store.failoverStatus = .exhausted
                    store.showSessionEnd(.networkFailed, of: studioHost)
                case .waiting:
                    store.failoverTargetHost = studioHost
                    store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied)
                    store.failoverStatus = .waitingForNetwork(hostName: studioHost.hostName)
                case .reconnecting:
                    store.failoverTargetHost = studioHost
                    store.firstScreen.facts[Self.studioKey] = nil
                    store.connectionState = .reconnecting(hostName: studioHost.hostName)
                    store.failoverStatus = .reconnecting(
                        hostName: studioHost.hostName,
                        activeRoute: .localNetwork(host: "192.168.1.24", port: 47800),
                        cycle: 2,
                        maxCycles: 5
                    )
                case .sameWiFi, .awayPageHere:
                    store.firstScreen.localAnswers[Self.studioKey] = Self.fixtureNow
                    store.touchAndToolbar.hasEndedPractice = true
                    store.noteLocalSessionEnd()
                case .away, .awayPage:
                    for mac in [studioHost, laptopHost] {
                        store.firstScreen.facts[mac.publicKeyHex] = nil
                        store.firstScreen.missedChecks[mac.publicKeyHex] = .next(
                            after: nil, reason: .noAnswer, at: Self.fixtureNow
                        )
                    }
                    store.setAwayWish(.remind, for: laptopHost)
                    store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: true, kind: .cellular)
                case .back:
                    store.firstScreen.localAnswers[Self.studioKey] = Self.fixtureNow
                    store.setAwayWish(.remind, for: studioHost)
                case .populated, .empty, .found, .sent, .networkOff, .search, .searchEmpty, .home, .checking,
                     .signedIn:
                    break
                }
            }
        }

        @ViewBuilder private var screen: some View {
            switch fixture {
            case .awayPage, .awayPageHere:
                AwayAccessPageView(store: store, host: studioHost, signsIn: false, onSignIn: {})
            case .signedIn: TailnetSignInSheetView(store: store, mac: studioHost)
            default: WorkspaceRootView(store: store, firstScreenQuery: fixture.query)
            }
        }

        private static var recentWindows: RecentWindows {
            let windows = [("Trip Plan", "Notes"), ("Inbox", "Mail"), ("Budget", "Numbers"), ("Photos", "Photos")]
            let descriptors = windows.enumerated().compactMap { index, item in
                try? WindowDescriptor(
                    identity: WindowIdentity(windowID: UInt32(index + 1), ownerPID: 9, catalogRevision: 1),
                    title: item.0,
                    applicationName: item.1,
                    bundleID: nil,
                    availability: .visible
                )
            }
            return RecentWindows(all: descriptors.map(RecentWindow.init), frontApp: nil, atUnixSeconds: fixtureNow)
        }

        private static var foundMac: DiscoveredLocalHost {
            DiscoveredLocalHost(
                serviceName: "Studio Mac",
                domain: "local.",
                hostPublicKeyFingerprint: String(studioKey.prefix(16)),
                port: 47800,
                endpoint: .service(name: "Studio Mac", type: "_vetro._udp", domain: "local.", interface: nil)
            )
        }

        private static func makeStore(
            backend: InMemoryClientKeychainBackend,
            hostStore: PairedHostStore,
            hasAnswer: Bool
        ) -> WorkspaceStore {
            let suiteName = "uk.co.comonad.vetro.fixture.lobby.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName) ?? .standard
            defaults.removePersistentDomain(forName: suiteName)
            let settings = ClientTailnetSettings(defaults: defaults)
            settings.setRemoteAccessOn(true)
            settings.setHasStoredSignIn(true)
            settings.setDeviceName("iPhone 17 Pro")
            let now = fixtureNow
            return WorkspaceStore(
                hostStore: hostStore,
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                clock: { now },
                connectionCheckProber: { host, _, _, _ throws(NetworkAdapterError) in
                    guard hasAnswer, host == "192.168.1.24" else {
                        throw .requestTimedOut
                    }
                    return 8
                },
                tailnetSettings: settings,
                networkPathMonitor: nil
            )
        }

        private static func seedRunningTailnet(in store: WorkspaceStore) {
            guard let selfID = try? TailnetStableNodeID(validating: "nClient1CNTRL"),
                  let nodeName = try? TailnetNodeName(validating: "iphone-17-pro-vetro"),
                  let studioID = try? TailnetStableNodeID(validating: "nStudio1CNTRL")
            else {
                return
            }
            let selfNode = TailnetSelf(
                stableNodeID: selfID,
                nodeName: nodeName,
                account: TailnetAccount(
                    loginName: "alex@example.com",
                    tailnetName: "alex@example.com",
                    magicDNSSuffix: "tail1a2b3.ts.net"
                ),
                addresses: ["100.84.12.19"],
                keyExpiry: nil
            )
            store.tailnetNodeState = .running(selfNode)
            store.tailnetRouteTests[studioKey] = .passed
            store.tailnetStatus = TailnetStatusSnapshot(
                node: selfNode,
                homeRelayRegion: "Frankfurt (fra)",
                peers: [
                    TailnetPeerSnapshot(
                        stableNodeID: studioID,
                        dnsName: "studio-vetro.tail1a2b3.ts.net.",
                        path: .direct
                    )
                ],
                readAt: Date()
            )
        }
    }
#endif
