import AccessibilityReader
import CoreProtocol
import Foundation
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

        mac.apps = [FieldMac.browser]
        try await mac.leave(2)
        #expect(try await mac.nextEnd() == .init(number: 2, result: .stillOpen))
        #expect(mac.broughtToFront == [2])
        #expect(mac.harness.injector.count() == 0)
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

    @MainActor
    func start(on harness: BiometricUnlockTestHarness) async {
        switch self {
        case .noField: harness.powerPort.setSecureEventInputEnabled(false)
        case .locked: harness.powerPort.setScreenLocked(true)
        case .prompt: harness.controller.macPromptFinder = PasswordPrompt()
        case .viewOnly: await harness.controller.setViewOnly(true)
        case .sharingStopped: harness.controller.surfaceState.isCaptureSuppressedByUserStop = true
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
    private static let notes = SwitchableApp(processID: 2, bundleID: "com.apple.Notes", hasWindow: true)

    let harness: BiometricUnlockTestHarness
    var apps = [browser, notes]
    var closesTheField = false
    private(set) var broughtToFront: [Int32] = []

    private init(harness: BiometricUnlockTestHarness) {
        self.harness = harness
    }

    static func start() async throws -> FieldMac {
        let observer = FakeFrontmostAppObserver()
        observer.frontmostProcessID = browser.processID
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            productivityServices: HostProductivityServices(frontmostAppObserver: observer)
        )
        _ = try await harness.awaitNextSurfaceOutcome()
        let mac = FieldMac(harness: harness)
        harness.controller.fieldLeave = HostFieldLeave(
            appSwitch: AppSwitch(openApps: { mac.apps }, bringToFront: { mac.takeToFront($0) }),
            timeToClose: .milliseconds(200)
        )
        harness.powerPort.setSecureEventInputEnabled(true)
        #expect(try await mac.nextBlock() == .passwordField)
        return mac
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
        if closesTheField {
            harness.powerPort.setSecureEventInputEnabled(false)
        }
    }
}
