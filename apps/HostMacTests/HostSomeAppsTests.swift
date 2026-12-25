import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import SwiftUI
import Testing
@testable import VetroHost

@Suite("Accessibility for Only Some Apps", .timeLimit(.minutes(1)))
@MainActor
struct HostSomeAppsTests {
    private static let editor = "com.example.editor"
    private static let browser = "com.example.browser"

    @Test("A front app that Vetro cannot control gives one reason and stops no key [control:access-front-app-reason]")
    func frontAppGivesOneReason() async throws {
        let mac = try await SomeAppsMac.start(front: Self.editor, chosenApps: [Self.editor])
        defer { Task { await mac.harness.stop() } }
        try await mac.flush()
        #expect(mac.sentBlocks.isEmpty)
        #expect(mac.controller.accessibilityPermission == .someApps)

        mac.observer.activate(bundleID: Self.browser)
        try await waitUntilMain { mac.controller.surfaceState.lastSentInputBlock == .accessibilityMissing }
        try await mac.press()
        try await mac.press()
        #expect(mac.sentBlocks == [.accessibilityMissing])
        #expect(mac.harness.injector.count() == 2)
        #expect(!mac.controller.isForcedViewOnly)

        mac.observer.activate(bundleID: Self.editor)
        try await waitUntilMain { mac.controller.surfaceState.lastSentInputBlock == nil }
        try await mac.flush()
        #expect(mac.sentBlocks == [.accessibilityMissing, nil])
    }

    @Test(
        "A new choice ends the reason at the next press, and a pointer move asks nothing [control:access-next-press]",
        arguments: [
            InputEvent.dictatedText("a"),
            .device(.pencil(.down([
                PencilSample(point: TouchPoint(x: 0.5, y: 0.5), pressure: 0.5, altitudeAngle: 1, azimuthAngle: 0)
            ])))
        ]
    )
    func newChoiceEndsTheReason(press: InputEvent) async throws {
        let mac = try await SomeAppsMac.start(front: Self.browser, chosenApps: [Self.editor])
        defer { Task { await mac.harness.stop() } }
        try await waitUntilMain { mac.controller.surfaceState.lastSentInputBlock == .accessibilityMissing }
        let questions = mac.checker.askedTargets.count

        for step in 1 ... 40 {
            try await mac.send(.pointerMove(normalizedX: Float(step) / 50, normalizedY: 0.5))
        }
        try await mac.flush()
        #expect(mac.checker.askedTargets.count == questions)

        mac.checker.setChosenApps([Self.editor, Self.browser])
        try await mac.send(press)
        try await mac.flush()
        #expect(mac.sentBlocks == [.accessibilityMissing, nil])
    }

    enum Change: CaseIterable {
        case beforeTheQuestion
        case beforeTheKeys
        case never
    }

    @Test(
        "An unlock types only with control of all apps, and else it names the permission [control:access-unlock]",
        arguments: Change.allCases
    )
    func unlockNeedsAllApps(change: Change) async throws {
        let secret = "All-Apps-Secret!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: secret
        )
        defer { Task { await harness.stop() } }
        _ = try await harness.awaitLockState()
        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()
        let id = UUID()

        let status: UnlockActionStatus
        if change == .beforeTheQuestion {
            harness.accessibilityChecker.setChosenApps([Self.editor])
            status = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: id)).status
        } else {
            let challenge = try await harness.requestChallenge(requestID: id)
            if change == .beforeTheKeys {
                harness.accessibilityChecker.setChosenApps([Self.editor])
            }
            status = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(UnlockApprovalPayload(
                requestID: id,
                challengeID: challenge.challengeID,
                nonce: challenge.nonce,
                biometricOutcome: .authenticated
            ))).status
        }

        #expect(status == (change == .never ? .unlocked : .refusedAccessibilityDenied))
        #expect((harness.injector.count() == 0) == (change != .never))
        #expect(!harness.controller.isForcedViewOnly)
    }

    @Test("Unlock With iPhone says that it needs control of all apps [control:access-unlock-page]")
    func unlockPageNamesTheStep() throws {
        let store = InMemoryHostUnlockPasswordStore()
        try store.savePassword("secret")
        let settings = HostRemoteUnlockSettings.inMemory()
        settings.setOptedIn(true)
        let coordinator = HostBiometricUnlockCoordinator(
            services: HostUnlockServices(passwordStore: store, settings: settings),
            enableBonjour: false,
            clock: { 1_800_000_000 }
        )
        let state = HostBiometricUnlockState(coordinator: coordinator, isScreenLocked: false)

        let withSomeApps = RemoteUnlockSection.statusPresentation(for: state, permission: .someApps)
        let withAllApps = RemoteUnlockSection.statusPresentation(for: state, permission: .allowed)

        #expect(withSomeApps.isWarning)
        #expect(withSomeApps.subtitle.contains("allow control of all apps"))
        #expect(!withAllApps.isWarning)
        #expect(withAllApps.subtitle == "On. A paired iPhone unlocks this Mac after Face ID or Touch ID.")
    }

    @Test("Access to all apps asks about no app, sends nothing and prompts nobody [control:access-all-apps-unchanged]")
    func fullAccessStaysAsBefore() async throws {
        let mac = try await SomeAppsMac.start(front: Self.editor, chosenApps: nil)
        defer { Task { await mac.harness.stop() } }

        for app in [Self.browser, Self.editor, Self.browser] {
            mac.observer.activate(bundleID: app)
            try await waitUntilMain { mac.controller.productivity.lastSentFrontmostBundleID?.value == app }
        }
        await mac.controller.recheckPermissions()
        try await mac.press()

        #expect(mac.sentBlocks.isEmpty)
        #expect(mac.checker.askedTargets.allSatisfy { $0 == .everyApp })
        #expect(mac.checker.requestCount == 0)
        #expect(mac.controller.missingPermission == nil)
        #expect(mac.controller.permissionStateWord(.accessibility) == "Allowed")
    }

    @Test("When the last app loses its permission, the Session is view-only as before [control:access-some-to-none]")
    func noAppLeftMeansViewOnly() async throws {
        let mac = try await SomeAppsMac.start(front: Self.browser, chosenApps: [Self.editor])
        defer { Task { await mac.harness.stop() } }
        try await waitUntilMain { mac.controller.surfaceState.lastSentInputBlock == .accessibilityMissing }

        mac.checker.setTrusted(false)
        await mac.controller.handleAccessibilityPermissionChanged()
        try await mac.flush()

        #expect(mac.controller.isForcedViewOnly)
        #expect(mac.sentBlocks == [.accessibilityMissing])
        #expect(try mac.harness.capturedWirePayloads().contains(ControlMessage.setInputEnabled(false).encode()))
    }

    @Test("A permission for one app after none counts at the next app change [control:access-none-to-some]")
    func firstAppCountsAtTheNextChange() async throws {
        let mac = try await SomeAppsMac.start(front: Self.browser, chosenApps: [Self.editor])
        defer { Task { await mac.harness.stop() } }
        mac.checker.setTrusted(false)
        await mac.controller.handleAccessibilityPermissionChanged()
        #expect(mac.controller.isForcedViewOnly)

        mac.checker.setTrusted(true)
        mac.observer.activate(bundleID: Self.editor)
        try await waitUntilMain { !mac.controller.isForcedViewOnly }

        #expect(mac.controller.accessibilityPermission == .someApps)
    }

    @Test("The Permissions pane names the step for only some apps [control:access-some-apps-words]")
    func paneNamesTheStep() async throws {
        let checker = MutableAccessibilityChecker(trusted: true, chosenApps: [Self.editor])
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            accessibilityChecker: checker,
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        await controller.recheckPermissions()

        let words = ["Some Apps", "Open System Settings", "Override System Protections"]
        let text = try visibleText(
            of: PermissionsPane(controller: controller).frame(width: 760, height: 620),
            size: CGSize(width: 760, height: 620),
            expecting: words
        )
        for word in words {
            #expect(text.localizedCaseInsensitiveContains(word))
        }
        #expect(controller.missingPermission?.step == .openAccessibility)
        #expect(checker.requestCount == 0)
        controller.requestPermission(for: .openAccessibility)
        #expect(checker.requestCount == 1)
    }
}

@MainActor
private struct SomeAppsMac {
    let harness: BiometricUnlockTestHarness
    let observer: FakeFrontmostAppObserver
    let revision: UInt64

    var controller: HostSessionController {
        harness.controller
    }

    var checker: MutableAccessibilityChecker {
        harness.accessibilityChecker
    }

    var sentBlocks: [InputBlockReason?] {
        harness.capturedWirePayloads().compactMap { payload in
            guard case let .inputBlock(reason) = try? ControlMessage.decode(payload) else {
                return nil
            }
            return .some(reason)
        }
    }

    static func start(front: String, chosenApps: Set<String>?) async throws -> Self {
        let observer = FakeFrontmostAppObserver(initialBundleID: front)
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            productivityServices: HostProductivityServices(frontmostAppObserver: observer),
            chosenApps: chosenApps
        )
        let revision = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        try await harness.send(.clientActivity(.foreground))
        try await waitUntilMain { harness.controller.productivity.hasSentFrontmostApp }
        return Self(harness: harness, observer: observer, revision: revision)
    }

    func send(_ event: InputEvent) async throws {
        let input = try SurfaceInput(surfaceRevision: revision, event: event).encode()
        try await harness.client.sendFrame(WireFrame(channel: .input, payload: input))
    }

    func press() async throws {
        try await send(.dictatedText("a"))
        try await flush()
    }

    func flush() async throws {
        let timestampMs = UInt64.random(in: 1 ... 1_000_000)
        try await harness.client.sendFrame(
            WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: timestampMs).encode())
        )
        try await harness.awaitPong(timestampMs: timestampMs)
    }
}
