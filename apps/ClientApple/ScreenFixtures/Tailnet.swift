#if DEBUG
    import CryptoNoise
    import Foundation
    import NetworkAdapters
    import SwiftUI
    import TransportCore

    enum TailnetFixture: View {
        case page
        case joinCard
        case upgrade
        case connectionCheck

        var body: some View {
            TailnetFixtureScreen(fixture: self)
        }
    }

    private struct TailnetFixtureScreen: View {
        private static let fixtureNow: Int64 = 1_796_620_000
        private static let studioKey = NoisePrivateKey().publicKey.hexString
        private static let bookKey = NoisePrivateKey().publicKey.hexString

        let fixture: TailnetFixture
        private let hostStore: PairedHostStore
        private let primaryHost: PairedHostRecord
        private let secondaryHost: PairedHostRecord
        @State private var store: WorkspaceStore

        init(fixture: TailnetFixture) {
            self.fixture = fixture
            let backend = InMemoryClientKeychainBackend()
            hostStore = PairedHostStore(backend: backend)
            primaryHost = PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: Self.studioKey,
                endpoints: [
                    "lan://192.168.1.24:47800",
                    "ts://studio-vetro.tail1a2b3.ts.net",
                    "cf://studio.example.com"
                ],
                pairedAtUnixSeconds: Self.fixtureNow - 86400,
                lastConnectedAtUnixSeconds: Self.fixtureNow - 1200,
                stableNodeID: "nStudio1CNTRL"
            )
            secondaryHost = PairedHostRecord(
                hostName: "MacBook Pro",
                publicKeyHex: Self.bookKey,
                endpoints: [
                    "lan://192.168.1.31:47800",
                    "ts://macbook-vetro.tail1a2b3.ts.net"
                ],
                pairedAtUnixSeconds: Self.fixtureNow - 43200,
                lastConnectedAtUnixSeconds: Self.fixtureNow - 3600,
                stableNodeID: "nBook2CNTRL"
            )
            _store = State(initialValue: Self.makeStore(for: fixture, backend: backend, hostStore: hostStore))
        }

        var body: some View {
            Group {
                switch fixture {
                case .page:
                    SettingsSheetView(store: store, initialDestination: .tailscale)
                case .joinCard:
                    joinCardSheet
                case .upgrade:
                    PersonalUpgradeSheetView(
                        store: store,
                        reason: .additionalHost(includedHostName: "Studio Mac")
                    )
                case .connectionCheck:
                    ConnectionCheckSheetView(
                        store: store,
                        host: primaryHost,
                        onUpgrade: { _ in }
                    )
                }
            }
            .task {
                await seedHosts()
            }
        }

        private var joinCardSheet: some View {
            let mismatch = TailnetAccountMismatch(
                nodeLoginName: "alex@work.example",
                nodeTailnet: "work.ts.net",
                hostSignerLoginName: "alex@example.com",
                hostTailnet: "tail1a2b3.ts.net"
            )
            return KitSheet(title: "Join Tailscale", onClose: {}, content: {
                KitScrollPage {
                    VStack(alignment: .leading, spacing: 8) {
                        KitSectionHeader(title: "Sign In")
                        TailnetJoinCardView(
                            store: store,
                            reach: .signIn,
                            hostName: "Studio Mac",
                            retryHost: primaryHost,
                            onUpgrade: { _ in }
                        )
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        KitSectionHeader(title: "Account Mismatch")
                        TailnetJoinCardView(
                            store: store,
                            reach: .wrongAccount(mismatch),
                            hostName: "Studio Mac",
                            retryHost: primaryHost,
                            onUpgrade: { _ in }
                        )
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        KitSectionHeader(title: "Ready")
                        TailnetJoinCardView(
                            store: store,
                            reach: .ready,
                            hostName: "Studio Mac",
                            retryHost: primaryHost,
                            onUpgrade: { _ in }
                        )
                    }
                }
            })
        }

        private func seedHosts() async {
            _ = try? await hostStore.saveHost(primaryHost)
            if fixture == .page {
                _ = try? await hostStore.saveHost(secondaryHost)
            }
            await store.loadPairedHosts()
        }

        private static func makeStore(
            for fixture: TailnetFixture,
            backend: InMemoryClientKeychainBackend,
            hostStore: PairedHostStore
        ) -> WorkspaceStore {
            let suiteName = "uk.co.comonad.vetro.fixture.tailnet.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName) ?? .standard
            defaults.removePersistentDomain(forName: suiteName)
            let settings = ClientTailnetSettings(defaults: defaults)
            settings.setRemoteAccessOn(true)
            settings.setHasStoredSignIn(true)
            settings.setDeviceName("iPhone 17 Pro")
            if let nodeName = try? TailnetNodeName(validating: "iphone-17-pro-vetro") {
                settings.setNodeName(nodeName)
            }

            let shouldFailUpgrade = ProcessInfo.processInfo.arguments.contains("--vetro-ui-test-upgrade-offline")
            let adapter = switch fixture {
            case .upgrade, .connectionCheck:
                StoreKitEntitlementAdapter(
                    entitlementMode: .storeKitManaged,
                    billingClient: FixtureStoreKitBillingClient(shouldFail: shouldFailUpgrade)
                )
            case .page, .joinCard:
                StoreKitEntitlementAdapter(entitlementMode: .selfBuilt)
            }

            let now = fixtureNow
            let store = WorkspaceStore(
                hostStore: hostStore,
                identityStore: ClientIdentityStore(backend: backend),
                groupStore: DeviceGroupStore(backend: backend),
                entitlementAdapter: adapter,
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                clock: { now },
                connectionCheckProber: { host, _, _, _ in
                    host == "192.168.1.24" ? 8 : 24
                },
                tailnetDialEndpoint: { _ in
                    QuicDialEndpoint(host: "127.0.0.1", port: 47800)
                },
                tailnetSettings: settings,
                networkPathMonitor: nil
            )

            if fixture == .page || fixture == .connectionCheck {
                seedRunningTailnet(in: store)
            }
            return store
        }

        private static func seedRunningTailnet(in store: WorkspaceStore) {
            guard let selfID = try? TailnetStableNodeID(validating: "nClient1CNTRL"),
                  let nodeName = try? TailnetNodeName(validating: "iphone-17-pro-vetro"),
                  let studioID = try? TailnetStableNodeID(validating: "nStudio1CNTRL"),
                  let bookID = try? TailnetStableNodeID(validating: "nBook2CNTRL")
            else {
                return
            }
            let expiryDate = Date(timeIntervalSince1970: TimeInterval(fixtureNow + 120 * 86400))
            let selfNode = TailnetSelf(
                stableNodeID: selfID,
                nodeName: nodeName,
                account: TailnetAccount(
                    loginName: "alex@example.com",
                    tailnetName: "alex@example.com",
                    magicDNSSuffix: "tail1a2b3.ts.net"
                ),
                addresses: ["100.84.12.19"],
                keyExpiry: expiryDate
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
                    ),
                    TailnetPeerSnapshot(
                        stableNodeID: bookID,
                        dnsName: "macbook-vetro.tail1a2b3.ts.net.",
                        path: .relay
                    )
                ],
                readAt: Date()
            )
        }
    }

    private struct FixtureStoreKitBillingClient: StoreKitBillingClient {
        let shouldFail: Bool

        func loadProducts(ids _: [String]) async throws -> [StoreKitProductInfo] {
            if shouldFail {
                throw URLError(.notConnectedToInternet)
            }
            return [
                StoreKitProductInfo(
                    id: StoreKitProductID.personalYearly.rawValue,
                    displayName: "Vetro Personal Yearly",
                    displayPrice: "$15.99"
                ),
                StoreKitProductInfo(
                    id: StoreKitProductID.personalLifetime.rawValue,
                    displayName: "Vetro Personal Lifetime",
                    displayPrice: "$39.99"
                )
            ]
        }

        func storefrontCountryCode() async -> String? {
            "USA"
        }

        func currentVerifiedEntitlements() async -> [VerifiedEntitlement] {
            []
        }

        func purchase(productID _: String) async throws -> StoreKitPurchaseResult {
            .userCancelled
        }

        func syncAppStore() async throws {}

        func observeTransactionUpdates(
            onReady: @escaping @Sendable () -> Void,
            onVerifiedChange _: @escaping @Sendable () async -> Void
        ) -> Task<Void, Never> {
            onReady()
            return Task {}
        }
    }
#endif
