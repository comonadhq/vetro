import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
@testable import VetroHost

enum RemoteAccessFixture: View {
    case signedIn
    case signedOut
    case expiring

    private static let nowUnixSeconds: Int64 = 1_796_558_400

    var body: some View {
        RemoteAccessScreen(fixture: self)
    }

    var windowHeight: CGFloat {
        switch self {
        case .signedIn: 1090
        case .signedOut: 560
        case .expiring: 1160
        }
    }

    @MainActor
    func makeHost() throws -> HostSessionController {
        let settings = try HostTailnetSettings(
            defaults: #require(UserDefaults(suiteName: "vetro-screen-\(UUID().uuidString)"))
        )
        switch self {
        case .signedIn:
            return try makeSignedInHost(settings: settings, keyExpiry: nil)
        case .expiring:
            let expiry = Date(timeIntervalSince1970: TimeInterval(Self.nowUnixSeconds + 3 * 86400))
            return try makeSignedInHost(settings: settings, keyExpiry: expiry)
        case .signedOut:
            let driver = HostFakeTailnetDriver(status: .success(signedOutTailnetStatus))
            let host = makeRemoteSetupHost(hostTailnet: makeFakeHostTailnet(driver: driver), tailnetSettings: settings)
            host.remoteSetup.nodeState = .signedOut(.notSignedIn)
            host.pairedPeers = [makePairedPeer(name: "iPhone 17 Pro", tailnetNodeID: nil)]
            return host
        }
    }

    @MainActor
    private func makeSignedInHost(settings: HostTailnetSettings, keyExpiry: Date?) throws -> HostSessionController {
        let node = try makeTailnetSelf(nodeName: "studio-mac-vetro", keyExpiry: keyExpiry)
        let phone = try TailnetStableNodeID(validating: "nPhone1CNTRL")
        let tablet = try TailnetStableNodeID(validating: "nTablet1CNTRL")
        let status = makeRunningTailnetStatus(
            selfNode: node,
            peers: [
                pairedPeerStatus(phone, dnsName: "iphone-17-pro-vetro.tail1a2b3.ts.net.", address: "203.0.113.5:41641"),
                pairedPeerStatus(tablet, dnsName: "ipad-air-vetro.tail1a2b3.ts.net.", address: nil)
            ]
        )
        let now = Self.nowUnixSeconds
        let host = makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: HostFakeTailnetDriver(status: .success(status))),
            tailnetSettings: settings,
            clock: { now }
        )
        host.isHosting = true
        host.remoteSetup.nodeState = .running(node)
        host.remoteSetup.status = status
        host.pairedPeers = [
            makePairedPeer(name: "iPhone 17 Pro", tailnetNodeID: phone),
            makePairedPeer(name: "iPad Air", tailnetNodeID: tablet)
        ]
        return host
    }

    private func pairedPeerStatus(
        _ nodeID: TailnetStableNodeID,
        dnsName: String,
        address: String?
    ) -> TailnetPeerStatus {
        TailnetPeerStatus(
            stableNodeID: nodeID,
            hostName: dnsName,
            dnsName: dnsName,
            pathInput: TailnetPeerPathInput(
                isOnline: true,
                currentAddress: address,
                peerRelayAddress: nil,
                isActive: false
            ),
            lastPing: nil
        )
    }
}

private struct RemoteAccessScreen: View {
    let fixture: RemoteAccessFixture
    @State private var host: Result<HostSessionController, any Error>
    @State private var lifecycleStore = HostAppBootstrap.makeInitialLifecycleStore()

    init(fixture: RemoteAccessFixture) {
        self.fixture = fixture
        let host = Result { try fixture.makeHost() }
        if case let .failure(error) = host {
            Issue.record(error, Comment(rawValue: "the \(fixture) Remote Access fixture failed"))
        }
        _host = State(initialValue: host)
    }

    var body: some View {
        switch host {
        case let .success(controller):
            HostSettingsView(
                controller: controller,
                lifecycleStore: lifecycleStore,
                selection: .constant(.remoteAccess)
            )
            .frame(width: 880, height: fixture.windowHeight)
        case let .failure(error):
            Text(verbatim: "The \(fixture) fixture failed: \(error)")
        }
    }
}
