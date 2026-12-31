import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
@testable import VetroHost

enum SetupFixture: View {
    case move
    case screen
    case screenWaiting
    case screenRestart
    case screenCheck
    case screenRefused
    case control
    case controlWaiting
    case controlSomeApps
    case codeAsk
    case code
    case codeSkipped
    case codeRefused
    case tryIt
    case ways
    case waysReady

    var body: some View {
        SetupScreen(fixture: self)
    }

    @MainActor
    fileprivate func makeHost() throws -> HostSessionController {
        let node = try makeTailnetSelf(nodeName: "studio-mac-vetro")
        let host = makeRemoteSetupHost(
            hostTailnet: makeFakeHostTailnet(driver: HostFakeTailnetDriver(
                status: .success(self == .waysReady ? makeRunningTailnetStatus(selfNode: node) : signedOutTailnetStatus)
            )),
            accessibilityChecker: MutableAccessibilityChecker(
                trusted: hasControl || self == .controlSomeApps,
                chosenApps: self == .controlSomeApps ? ["com.apple.finder"] : nil
            ),
            screenRecordingChecker: StubScreenRecordingChecker(granted: hasScreen)
        )
        host.sharing.screen = screenAccess
        host.accessibilityPermission = switch self {
        case .controlSomeApps: .someApps
        default: hasControl ? .allowed : .notAllowed
        }
        host.sharing.devices = .loaded(count: 0)
        switch self {
        case .move:
            let target = URL(filePath: "/Applications/Vetro for Mac.app", directoryHint: .isDirectory)
            host.sharing.setup.services.place = .elsewhere(.copy(to: target))
        case .controlWaiting:
            host.sharing.setup.hasAskedForControl = true
        case .code, .codeSkipped, .codeRefused:
            host.sharing.wish = .on
            host.isHosting = true
            host.listeningPort = 47800
            if self == .codeSkipped { host.sharing.setup.skipped = [.screenRecording, .accessibility] }
            if self == .codeRefused { host.sharing.localNetwork = .refused }
            host.activePairingOffer = try PairDeviceFixture.qrCode.makeOffer(mode: .qrCode, reachesAway: false)
        case .tryIt, .ways, .waysReady:
            host.sharing.wish = .on
            host.isHosting = true
            host.sharing.devices = .loaded(count: 1)
            host.pairedPeers = [makePairedPeer(name: "iPhone 18 Pro", tailnetNodeID: nil)]
            host.activeSessionID = self == .tryIt ? UUID() : nil
            host.activePeerName = self == .tryIt ? "iPhone 18 Pro" : nil
            if self == .waysReady { host.remoteSetup.nodeState = .running(node) }
        case .screen, .screenWaiting, .screenRestart, .screenCheck, .screenRefused, .control, .controlSomeApps,
             .codeAsk:
            break
        }
        return host
    }

    private var screenAccess: HostScreenAccess {
        switch self {
        case .move, .screen, .codeSkipped: .switchOff(.notAsked)
        case .screenWaiting: .switchOff(.asked)
        case .screenRestart: .switchOff(.allowedAfterRestart)
        case .screenCheck: .switchOn
        case .screenRefused: .refused
        default: .works(.sample)
        }
    }

    private var hasScreen: Bool {
        ![.move, .screen, .screenWaiting, .screenRestart, .codeSkipped].contains(self)
    }

    private var hasControl: Bool {
        hasScreen && ![.screenCheck, .screenRefused, .control, .controlWaiting, .controlSomeApps].contains(self)
    }
}

private struct SetupScreen: View {
    let fixture: SetupFixture
    @State private var host: Result<HostSessionController, any Error>
    @State private var lifecycleStore = makeTestLifecycleStore()

    init(fixture: SetupFixture) {
        self.fixture = fixture
        let host = Result { try fixture.makeHost() }
        if case let .failure(error) = host {
            Issue.record(error, Comment(rawValue: "the \(fixture) setup fixture failed"))
        }
        _host = State(initialValue: host)
    }

    var body: some View {
        switch host {
        case let .success(controller):
            HostSetupView(controller: controller, lifecycleStore: lifecycleStore)
        case let .failure(error):
            Text(verbatim: "The \(fixture) fixture failed: \(error)")
        }
    }
}
