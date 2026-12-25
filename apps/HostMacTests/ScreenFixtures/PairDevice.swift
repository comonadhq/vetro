import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
@testable import VetroHost

enum PairDeviceFixture: View {
    case qrCode
    case manualDetails
    case approval
    case missingPermission
    case paired
    case signInApproval

    var body: some View {
        switch self {
        case .qrCode, .manualDetails, .approval, .missingPermission, .paired:
            PairDeviceScreen(fixture: self)
        case .signInApproval:
            SignInApprovalPromptView(
                prompt: SignInApprovalPrompt(
                    id: UUID(),
                    sessionID: UUID(),
                    clientName: "iPhone 17 Pro",
                    hostName: "Studio Mac",
                    urlText: "https://login.tailscale.com/a/1a2b3c4d5e"
                ),
                onOpen: {},
                onDismiss: {}
            )
        }
    }

    @MainActor
    fileprivate func makeHost() throws -> HostSessionController {
        let node = try makeTailnetSelf(nodeName: "studio-mac-vetro")
        let host = makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(
                driver: HostFakeTailnetDriver(status: .success(makeRunningTailnetStatus(selfNode: node)))
            ),
            screenRecordingChecker: StubScreenRecordingChecker(granted: self != .missingPermission)
        )
        host.isHosting = true
        host.sharing.devices = .loaded(count: 1)
        host.remoteSetup.nodeState = .running(node)
        host.hasPairedNewDevice = self == .paired
        host.activePeerName = self == .paired ? "iPhone 18 Pro" : nil
        host.activePairingOffer = self == .paired
            ? nil
            : try makeOffer(mode: self == .manualDetails || self == .approval ? .manualDetails : .qrCode)
        return host
    }

    func makeOffer(mode: PairingChannelMode) throws -> ActivePairingOffer {
        let publicKey = NoisePrivateKey().publicKey
        let preSharedKey = try NoisePreSharedKey(rawBytes: Data(repeating: 0x5C, count: NoisePreSharedKey.byteCount))
        let expiresAt = Int64(Date().timeIntervalSince1970) + 54
        let tailnet = try TailnetRoute(magicDNSName: "studio-mac-vetro.tail1a2b3.ts.net")
        let routes: [TransportRoute] = [.localNetwork(host: "192.168.1.42", port: 47800), .tailnet(tailnet)]
        let payload = try PairingPayload(
            hostPublicKey: publicKey,
            preSharedKey: preSharedKey,
            expiresAtUnixSeconds: expiresAt,
            endpoints: routes.map(\.canonicalString),
            hostName: "Studio Mac",
            stableNodeID: "nStudio1CNTRL",
            signerLoginName: "owner@example.com"
        )
        return ActivePairingOffer(
            ticket: PairingTicket(preSharedKey: preSharedKey, expiresAtUnixSeconds: expiresAt, mode: mode),
            mode: mode,
            qrURI: payload.encodeURI(),
            advertisedRoutes: routes,
            tailnetAdvert: nil,
            manualHostAddress: tailnet.magicDNSName,
            manualPort: 47800,
            manualPublicKey: publicKey.base64URLString,
            manualPreSharedKey: preSharedKey.base64URLString,
            manualCodeCheck: self == .approval
                ? .awaiting(PendingManualCodePrompt(attemptID: UUID(), code: "482913"))
                : .notAsked,
            isUsed: self == .approval
        )
    }
}

private struct PairDeviceScreen: View {
    let fixture: PairDeviceFixture
    @State private var host: Result<HostSessionController, any Error>

    init(fixture: PairDeviceFixture) {
        self.fixture = fixture
        let host = Result { try fixture.makeHost() }
        if case let .failure(error) = host {
            Issue.record(error, Comment(rawValue: "the \(fixture) Pair Device fixture failed"))
        }
        _host = State(initialValue: host)
    }

    var body: some View {
        switch host {
        case let .success(controller):
            PairDeviceSheet(controller: controller)
        case let .failure(error):
            Text(verbatim: "The \(fixture) fixture failed: \(error)")
        }
    }
}
