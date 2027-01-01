import AccessibilityReader
import CapturePipeline
import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("The Mac leaves a password field with no key and no click", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostLeaveFieldTests {
    @Test("The next app comes to the front one time, and the field closes [control:host-leave-field]")
    func nextAppComesOneTime() async throws {
        let mac = try await FieldMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.closesTheField = true

        try await mac.leave(7)
        #expect(try await mac.nextBlock() == nil)
        #expect(try await mac.nextEnd() == .init(number: 7, result: .left))
        #expect(mac.broughtToFront == [2])
        #expect(mac.harness.injector.count() == 0)
    }

    @Test("A field that stays open gives this answer after one try [control:host-leave-still-open]")
    func fieldThatStaysOpenSaysSo() async throws {
        let mac = try await FieldMac.start()
        defer { Task { await mac.harness.stop() } }

        try await mac.leave(1)
        #expect(try await mac.nextEnd() == .init(number: 1, result: .stillOpen))
        #expect(mac.broughtToFront == [2])

        mac.apps = [FieldMac.notes]
        try await mac.leave(2)
        #expect(try await mac.nextEnd() == .init(number: 2, result: .stillOpen))
        #expect(mac.broughtToFront == [2])
        #expect(mac.harness.injector.count() == 0)
    }

    @Test("With the picture of one window, the display comes back and takes keys [control:host-leave-window]")
    func displayComesBackForAnotherApp() async throws {
        let mac = try await FieldMac.start(showingWindowOf: FieldMac.browser)
        defer { Task { await mac.harness.stop() } }
        let controller = mac.harness.controller
        let before = try #require(controller.activeSurfaceOutcome)
        mac.closesTheField = true

        try await mac.leave(1)
        #expect(try await mac.nextEnd() == .init(number: 1, result: .left))
        try await waitUntilMain { controller.activeSurfaceOutcome != before }
        let after = try #require(controller.activeSurfaceOutcome)
        guard case .display = after.surface else {
            Issue.record("The phone got no display")
            return
        }
        #expect(after.surfaceRevision > before.surfaceRevision && after.requestID == nil)
        let key = InputEvent.key(scancode: 13, isDown: true, modifiers: [])
        let input = try SurfaceInput(surfaceRevision: after.surfaceRevision, event: key).encode()
        try await mac.harness.client.sendFrame(WireFrame(channel: .input, payload: input))
        try await waitUntilMain { mac.harness.injector.count() == 1 }
    }

    @Test("The picture of a window stays when its own app comes to the front [control:host-leave-own-window]")
    func ownWindowStays() async throws {
        let mac = try await FieldMac.start(showingWindowOf: FieldMac.notes)
        defer { Task { await mac.harness.stop() } }
        let before = try #require(mac.harness.controller.activeSurfaceOutcome)
        mac.closesTheField = true

        try await mac.leave(1)
        #expect(try await mac.nextEnd() == .init(number: 1, result: .left))
        try await waitUntilMain { mac.harness.auditLog.readEntries().count == 1 }
        #expect(mac.harness.controller.activeSurfaceOutcome == before)
    }

    @Test(
        "A Mac in another state brings no app to the front [control:host-leave-refused]",
        arguments: NoLeave.allCases
    )
    func otherStateBringsNoApp(state: NoLeave) async throws {
        let mac = try await FieldMac.start()
        defer { Task { await mac.harness.stop() } }
        await state.start(on: mac.harness)

        try await mac.leave(3)
        #expect(try await mac.nextEnd() == .init(number: 3, result: .notAllowedNow))
        #expect(mac.broughtToFront.isEmpty)
        #expect(mac.harness.auditLog.readEntries().isEmpty)
    }

    @Test("A second request in the same moment brings no second app [control:host-leave-one-at-a-time]")
    func secondRequestWaitsForNothing() async throws {
        let mac = try await FieldMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.harness.controller.fieldLeave.timeToClose = .seconds(30)

        try await mac.leave(4)
        try await mac.leave(5)
        #expect(try await mac.nextEnd() == .init(number: 5, result: .notAllowedNow))
        mac.harness.powerPort.setSecureEventInputEnabled(false)
        #expect(try await mac.nextEnd() == .init(number: 4, result: .left))
        #expect(mac.broughtToFront == [2])
    }

    @Test("While the phone reads nothing, only the newest answer waits [control:host-leave-one-waits]")
    func onlyTheNewestAnswerWaits() async throws {
        let mac = try await FieldMac.start()
        defer { Task { await mac.harness.stop() } }
        let controller = mac.harness.controller
        let sessionID = try #require(controller.activeSessionID)
        let host = try #require(controller.sessionArbiter)
        mac.harness.powerPort.setSecureEventInputEnabled(false)
        #expect(try await mac.nextBlock() == nil)

        try await withFullConnection(of: mac.harness) { isFull in
            for number in 1 ... 5 as ClosedRange<UInt32> {
                controller.handleLeaveFieldMessage(.leave(number: number), sessionID: sessionID, on: host)
                try await waitUntilMain { !controller.fieldLeave.isRunning }
                #expect(await isFull())
            }
        }
        #expect(try await mac.nextEnd() == .init(number: 1, result: .notAllowedNow))
        #expect(try await mac.nextEnd() == .init(number: 5, result: .notAllowedNow))
    }

    @Test("Each try has one line in the log, with its result and no app [control:host-leave-log]")
    func eachTryHasOneLine() async throws {
        let mac = try await FieldMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.leave(1)
        _ = try await mac.nextEnd()
        mac.closesTheField = true
        try await mac.leave(2)
        _ = try await mac.nextEnd()

        try await waitUntilMain { mac.harness.auditLog.readEntries().count == 2 }
        let entries = mac.harness.auditLog.readEntries()
        #expect(entries.map(\.result) == ["still_open", "left"])
        for entry in entries {
            #expect(entry.action == "leave_field")
            #expect(entry.deviceName == "Owner iPhone")
            #expect(entry.paths.isEmpty && entry.denials.isEmpty)
        }
        let log = String(describing: entries)
        #expect(!log.contains("Safari") && !log.contains("Notes"))
    }
}

enum NoLeave: CaseIterable {
    case noField
    case locked
    case prompt
    case viewOnly
    case sharingStopped
    case accessibilityLost

    @MainActor
    func start(on harness: BiometricUnlockTestHarness) async {
        switch self {
        case .noField: harness.powerPort.setSecureEventInputEnabled(false)
        case .locked: harness.powerPort.setScreenLocked(true)
        case .prompt: harness.controller.macPromptFinder = PasswordPrompt()
        case .viewOnly: await harness.controller.setViewOnly(true)
        case .sharingStopped: harness.controller.surfaceState.isCaptureSuppressedByUserStop = true
        case .accessibilityLost: harness.accessibilityChecker.setTrusted(false)
        }
    }
}

private struct PasswordPrompt: MacPromptFinding {
    func openPrompt() -> OpenMacPrompt? {
        OpenMacPrompt(prompt: .password, window: 1)
    }
}

private struct FieldEnd: Equatable {
    let number: UInt32
    let result: LeaveFieldResult
}

@MainActor
private final class FieldMac {
    static let browser = SwitchableApp(processID: 1, bundleID: "com.apple.Safari", hasWindow: true)
    static let notes = SwitchableApp(processID: 2, bundleID: "com.apple.Notes", hasWindow: true)

    let harness: BiometricUnlockTestHarness
    private let observer: FakeFrontmostAppObserver
    var apps = [browser, notes]
    var closesTheField = false
    private(set) var broughtToFront: [Int32] = []

    private init(harness: BiometricUnlockTestHarness, observer: FakeFrontmostAppObserver) {
        self.harness = harness
        self.observer = observer
    }

    static func start(showingWindowOf app: SwitchableApp? = nil) async throws -> FieldMac {
        let observer = FakeFrontmostAppObserver()
        observer.frontmostProcessID = browser.processID
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            windows: app.map { try [window(of: $0)] } ?? [],
            sendHello: false,
            productivityServices: HostProductivityServices(frontmostAppObserver: observer),
            waits: .short
        )
        let legacyHello = HelloPayload(
            deviceName: "Owner iPhone",
            supportsHEVC: true,
            features: .v1Baseline.subtracting(.passwordTextFocus)
        )
        try await harness.send(.hello(legacyHello))
        _ = try await harness.awaitNextSurfaceOutcome()
        let mac = FieldMac(harness: harness, observer: observer)
        if app != nil {
            try await mac.showTheWindow()
        }
        harness.controller.fieldLeave = HostFieldLeave(
            appSwitch: AppSwitch(openApps: { mac.apps }, bringToFront: { mac.takeToFront($0) }),
            timeToClose: .milliseconds(50)
        )
        harness.powerPort.setSecureEventInputEnabled(true)
        #expect(try await mac.nextBlock() == .passwordField)
        return mac
    }

    private static func window(of app: SwitchableApp) throws -> AdvertisedWindowEntry {
        try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: WindowIdentity(windowID: 7, ownerPID: app.processID, catalogRevision: 1),
                title: "Window",
                applicationName: "App",
                bundleID: app.bundleID,
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(x: 0, y: 0, width: 640, height: 400),
            scaleFactor: 2
        )
    }

    private func showTheWindow() async throws {
        try await harness.send(.listWindows(requestID: UUID()))
        let window = try #require(await harness.awaitMessage { message -> [WindowDescriptor]? in
            if case let .windowList(_, _, windows) = message { windows } else { nil }
        }.first)
        _ = try await harness.requestSurface { .focusWindow(requestID: $0, identity: window.identity) }
    }

    func leave(_ number: UInt32) async throws {
        try await harness.send(.leaveField(.leave(number: number)))
    }

    func nextEnd() async throws -> FieldEnd {
        try await harness.awaitMessage { message in
            if case let .leaveField(.ended(number, result)) = message {
                FieldEnd(number: number, result: result)
            } else {
                nil
            }
        }
    }

    func nextBlock() async throws -> InputBlockReason? {
        try await harness.awaitMessage { message -> InputBlockReason?? in
            if case let .inputBlock(reason) = message { .some(reason) } else { nil }
        }
    }

    private func takeToFront(_ processID: Int32) {
        broughtToFront.append(processID)
        observer.frontmostProcessID = processID
        if closesTheField {
            harness.powerPort.setSecureEventInputEnabled(false)
        }
    }
}
