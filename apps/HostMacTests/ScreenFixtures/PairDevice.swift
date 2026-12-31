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
    case guideQRCode
    case guideManualDetails
    case approval
    case missingPermission
    case paired
    case busy
    case signInApproval

    private static let macName = "studio-mac-vetro.tail1a2b3.ts.net"
    private static let nodeID = "nStudio1CNTRL"
    private static let loginName = "owner@example.com"
    private static let hidden = "Hidden in this guide"

    var body: some View {
        switch self {
        case .qrCode, .manualDetails, .guideQRCode, .guideManualDetails, .approval, .missingPermission, .paired,
             .busy:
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
        host.sharing.setup.isOpen = false
        host.sharing.devices = .loaded(count: 1)
        host.accessibilityPermission = .allowed
        host.sharing.screen = self == .missingPermission ? .switchOff(.notAsked) : .works(.sample)
        host.listeningPort = 47800
        host.tailscaleRoute = try .tailnet(TailnetRoute(magicDNSName: Self.macName))
        host.tailscaleStableNodeID = try TailnetStableNodeID(validating: Self.nodeID)
        host.tailscaleSignerLoginName = Self.loginName
        host.remoteSetup.nodeState = .running(node)
        host.hasPairedNewDevice = self == .paired
        host.activeSessionID = isInSession ? UUID() : nil
        host.activePeerName = isInSession ? "iPhone 18 Pro" : nil
        host.activePairingOffer = isInSession ? nil : try makeOffer(mode: mode, tailnetAdvert: host.tailnetAdvert)
        return host
    }

    private var mode: PairingChannelMode {
        switch self {
        case .manualDetails, .guideManualDetails, .approval: .manualDetails
        case .qrCode, .guideQRCode, .missingPermission, .paired, .busy, .signInApproval: .qrCode
        }
    }

    private var isInSession: Bool {
        self == .paired || self == .busy
    }

    private var isInGuide: Bool {
        self == .guideQRCode || self == .guideManualDetails
    }

    func makeOffer(
        mode: PairingChannelMode,
        tailnetAdvert: TailnetAdvert? = nil,
        reachesAway: Bool = true
    ) throws -> ActivePairingOffer {
        let publicKey = NoisePrivateKey().publicKey
        let preSharedKey = try NoisePreSharedKey(rawBytes: Data(repeating: 0x5C, count: NoisePreSharedKey.byteCount))
        let expiresAt = Int64(Date().timeIntervalSince1970) + 54
        let tailnet = try TailnetRoute(magicDNSName: Self.macName)
        let home = TransportRoute.localNetwork(host: "192.168.1.42", port: 47800)
        let routes = reachesAway ? [home, .tailnet(tailnet)] : [home]
        let payload = try PairingPayload(
            hostPublicKey: publicKey,
            preSharedKey: preSharedKey,
            expiresAtUnixSeconds: expiresAt,
            endpoints: routes.map(\.canonicalString),
            hostName: "Studio Mac",
            stableNodeID: Self.nodeID,
            signerLoginName: Self.loginName
        )
        return ActivePairingOffer(
            ticket: PairingTicket(preSharedKey: preSharedKey, expiresAtUnixSeconds: expiresAt, mode: mode),
            mode: mode,
            qrURI: isInGuide ? "https://vetro.comonad.co.uk/guides/pair-iphone-and-mac" : payload.encodeURI(),
            advertisedRoutes: routes,
            tailnetAdvert: tailnetAdvert,
            manualHostAddress: isInGuide ? "Opens the pairing guide" : tailnet.magicDNSName,
            manualPort: 47800,
            manualPublicKey: isInGuide ? Self.hidden : publicKey.base64URLString,
            manualPreSharedKey: isInGuide ? Self.hidden : preSharedKey.base64URLString,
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
