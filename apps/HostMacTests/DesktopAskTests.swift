import AskEngine
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Ask directly on the Mac", .serialized, .timeLimit(.minutes(1)))
struct DesktopAskTests {
    private let windows = FakeJobWindows([.window("Letter", [
        .button("Preview").placed(x: 100, y: 100),
        .button("Send").placed(x: 100, y: 180),
        FakePart(role: "AXTextField", title: "Search", frame: CGRect(x: 100, y: 240, width: 90, height: 20))
    ])])
    private let power = UnlockTestPowerPort(initialLocked: false)
    private let front = FakeFrontmostAppObserver()

    private func makeMac(model: (any AskModel)? = nil) throws -> HostSessionController {
        front.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.letter"), name: "Letter"),
            opensWebPages: false
        )
        return HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            tailnetSettings: .inMemory(),
            productivityServices: HostProductivityServices(frontmostAppObserver: front, accessibilityPort: windows),
            powerServices: HostPowerServices(powerControlPort: power),
            askServices: HostAskServices(settings: HostAskSettings(), model: model)
        )
    }

    @Test("A Mac with no sharing or pairing asks for each step once [control:desktop-ask-local]")
    func local() async throws {
        let mac = try makeMac()
        let desktop = mac.ask.services.desktop
        #expect(!mac.isHosting && mac.activeSessionID == nil && mac.pairedPeers.isEmpty)
        desktop.words = "Preview"
        await desktop.find(on: mac)
        #expect(desktop.phase == .ended(.turnedOff))
        mac.turnAsk(true)
        desktop.words = "Preview then Search"
        await desktop.find(on: mac)
        guard case .review(_, .press, .exactName) = desktop.phase else {
            Issue.record("No preview step, found \(desktop.phase)")
            return
        }
        #expect(windows.pressed.isEmpty)
        await desktop.approve(on: mac)
        await desktop.approve(on: mac)
        #expect(windows.pressed == ["Preview"])
        #expect(desktop.remaining.first?.value == "Search")
        await desktop.next(on: mac)
        desktop.typed = "a phrase"
        desktop.reviewText(on: mac)
        #expect(windows.state.withLock { $0.typed }.isEmpty)
        await desktop.approve(on: mac)
        #expect(windows.state.withLock { $0.typed } == ["Search: a phrase"])
        #expect(desktop.words.isEmpty && desktop.typed.isEmpty && desktop.remaining.isEmpty)
    }

    @Test("An AI suggestion needs selection and approval [control:desktop-ask-ai]")
    func suggestions() async throws {
        let mac = try makeMac(model: FixedAnswer("Preview (button)"))
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = "see the draft"
        await desktop.find(on: mac)
        guard case let .choose(choices, .model) = desktop.phase else {
            Issue.record("No model choice, found \(desktop.phase)")
            return
        }
        let target = try #require(choices.first)
        await desktop.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        desktop.choose(target, on: mac)
        #expect(desktop.phase == .review(target, .press, .model))
        await desktop.approve(on: mac)
        #expect(windows.pressed == ["Preview"])
    }

    enum Change: CaseIterable { case lock, password, switchApp, disabled, cancelled, connect, cover, viewOnly }

    @Test("A stale local approval does nothing [control:desktop-ask-stop]", arguments: Change.allCases)
    func stale(_ change: Change) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        desktop.words = "Preview then Search"
        await desktop.find(on: mac)
        guard case .review = desktop.phase else {
            Issue.record("No approval to interrupt")
            return
        }
        switch change {
        case .lock: power.setScreenLocked(true)
        case .password: power.setSecureEventInputEnabled(true)
        case .switchApp: front.front = nil
        case .disabled: mac.turnAsk(false)
        case .cancelled: desktop.cancel()
        case .connect: mac.activeSessionID = UUID()
        case .cover: windows.cover { $0.title == "Send" }
        case .viewOnly: mac.isViewOnly = true
        }
        await desktop.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        #expect(!desktop.isBusy && desktop.words.isEmpty && desktop.remaining.isEmpty)
    }

    @Test("Show Only and guarded buttons never press [control:desktop-ask-show]")
    func guarded() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        for name in ["Send", "Preview"] {
            mac.showAskTargetsOnly(name == "Preview")
            desktop.words = name
            await desktop.find(on: mac)
            guard case .show = desktop.phase else {
                Issue.record("Missing manual step")
                return
            }
            await desktop.approve(on: mac)
            desktop.reset()
        }
        #expect(windows.pressed.isEmpty)
    }
}
