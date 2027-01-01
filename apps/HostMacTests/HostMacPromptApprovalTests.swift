import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host Mac Prompt Push Notifications and Remote Allow/Disallow")
@MainActor
struct HostMacPromptApprovalTests {
    @Test("SystemMacPromptInspector resolves buttons independently, handles default negative, rejects ambiguity")
    func inspectorBuildsApprovalAndRejectsAmbiguousButtons() throws {
        let open = OpenMacPrompt(
            prompt: .permission,
            window: 42,
            ownerPID: 99,
            frame: CGRect(x: 100, y: 100, width: 320, height: 180)
        )
        let inspected = try #require(SystemMacPromptInspector.buildApproval(
            open: open,
            texts: [
                "“Terminal” would like to access files in your Desktop folder.",
                "Allow access so Terminal can read your Desktop.",
                "“Terminal” would like to access files in your Desktop folder."
            ],
            buttons: [
                PromptButtonCandidate(
                    title: "Don’t Allow",
                    frame: CGRect(x: 120, y: 220, width: 100, height: 30),
                    isDefault: true,
                    isCancel: false
                ),
                PromptButtonCandidate(
                    title: "Allow",
                    frame: CGRect(x: 240, y: 220, width: 100, height: 30),
                    isDefault: false,
                    isCancel: false
                )
            ]
        ))
        #expect(inspected.approval.prompt == .permission)
        #expect(inspected.approval.title == "“Terminal” would like to access files in your Desktop folder.")
        #expect(inspected.approval.message == "Allow access so Terminal can read your Desktop.")
        #expect(inspected.approval.allowLabel == "Allow")
        #expect(inspected.approval.denyLabel == "Don’t Allow")
        #expect(inspected.allowButtonTitle == "Allow")
        #expect(inspected.denyButtonTitle == "Don’t Allow")

        #expect(SystemMacPromptInspector.buildApproval(open: open, texts: [], buttons: []) == nil)
        for texts in [[], [" ", ""]] {
            #expect(SystemMacPromptInspector.buildApproval(open: open, texts: texts, buttons: [
                PromptButtonCandidate(title: "Allow", frame: nil, isDefault: true, isCancel: false),
                PromptButtonCandidate(title: "Don’t Allow", frame: nil, isDefault: false, isCancel: true)
            ]) == nil)
        }
        #expect(SystemMacPromptInspector.buildApproval(
            open: open,
            texts: ["Ambiguous"],
            buttons: [
                PromptButtonCandidate(title: "Allow", frame: nil, isDefault: true, isCancel: false),
                PromptButtonCandidate(title: "Always Allow", frame: nil, isDefault: false, isCancel: false),
                PromptButtonCandidate(title: "Don’t Allow", frame: nil, isDefault: false, isCancel: true)
            ]
        ) == nil)
        #expect(SystemMacPromptInspector.buildApproval(
            open: OpenMacPrompt(prompt: .password, window: 7, ownerPID: 12), texts: [], buttons: []
        ) == nil)
    }

    @Test("Inspector re-reads moved dialog frame and rejects untruncated text changes past byte 240")
    func inspectorRereadsMovedFrameAndRejectsChangedText() async throws {
        let longPrefix = String(repeating: "a", count: MacPromptApproval.maxTitleBytes)
        let initialOpen = OpenMacPrompt(
            prompt: .permission, window: 71, ownerPID: 50, frame: CGRect(x: 100, y: 100, width: 300, height: 180)
        )
        let movedOpen = OpenMacPrompt(
            prompt: .permission, window: 71, ownerPID: 50, frame: CGRect(x: 400, y: 300, width: 300, height: 180)
        )
        let snapshotBox = Mutex<[Int: MacPromptWindowSnapshot]>([
            71: Self.makeWindowSnapshot(
                texts: [longPrefix + "-original"],
                denyFrame: CGRect(x: 110, y: 200, width: 90, height: 30),
                allowFrame: CGRect(x: 220, y: 200, width: 90, height: 30),
                onPress: { false }
            )
        ])
        let liveOpenBox = Mutex<MacPromptLiveState>(.open(movedOpen))
        let clickedPoints = Mutex<[CGPoint]>([])
        let inspector = SystemMacPromptInspector(
            virtualMouse: nil,
            windowReader: { open in snapshotBox.withLock { $0[open.window] } },
            coordinateClickGuard: { _, _ in true },
            cgClick: { point in
                clickedPoints.withLock { $0.append(point) }
                liveOpenBox.withLock { $0 = .closed }
                return true
            },
            settleDuration: .zero
        )
        let inspected = try #require(inspector.inspect(initialOpen))

        snapshotBox.withLock {
            $0[71] = Self.makeWindowSnapshot(
                texts: [longPrefix + "-original"],
                denyFrame: CGRect(x: 410, y: 400, width: 90, height: 30),
                allowFrame: CGRect(x: 520, y: 400, width: 90, height: 30),
                onPress: { false }
            )
        }
        let movedResult = await inspector.perform(.approved, on: inspected) { liveOpenBox.withLock { $0 } }
        #expect(movedResult == .done)
        #expect(clickedPoints.withLock { $0 } == [CGPoint(x: 565, y: 415)])

        clickedPoints.withLock { $0.removeAll() }
        liveOpenBox.withLock { $0 = .open(movedOpen) }
        snapshotBox.withLock {
            $0[71] = Self.makeWindowSnapshot(
                texts: [longPrefix + "-tampered"],
                denyFrame: CGRect(x: 410, y: 400, width: 90, height: 30),
                allowFrame: CGRect(x: 520, y: 400, width: 90, height: 30),
                onPress: { false }
            )
        }
        let changedResult = await inspector.perform(.approved, on: inspected) { liveOpenBox.withLock { $0 } }
        #expect(changedResult == .changed)
        #expect(clickedPoints.withLock { $0 }.isEmpty)
    }

    @Test("Inspector rejects raw text changes even when deduplicated text sets match")
    func inspectorRejectsRawRepeatedTextChange() async throws {
        let open = OpenMacPrompt(
            prompt: .permission, window: 74, ownerPID: 50, frame: CGRect(x: 100, y: 100, width: 300, height: 180)
        )
        let presses = Mutex(0)
        let snapshotBox = Mutex(Self.makeWindowSnapshot(
            texts: ["Personal", "Work", "Personal"],
            denyFrame: CGRect(x: 110, y: 200, width: 90, height: 30),
            allowFrame: CGRect(x: 220, y: 200, width: 90, height: 30),
            onPress: {
                presses.withLock { $0 += 1 }
                return true
            }
        ))
        let inspector = SystemMacPromptInspector(
            virtualMouse: nil,
            windowReader: { $0.window == 74 ? snapshotBox.withLock { $0 } : nil },
            settleDuration: .zero
        )
        let inspected = try #require(inspector.inspect(open))
        snapshotBox.withLock {
            $0 = Self.makeWindowSnapshot(
                texts: ["Personal", "Work", "Work"],
                denyFrame: CGRect(x: 110, y: 200, width: 90, height: 30),
                allowFrame: CGRect(x: 220, y: 200, width: 90, height: 30),
                onPress: {
                    presses.withLock { $0 += 1 }
                    return true
                }
            )
        }
        let result = await inspector.perform(.approved, on: inspected) { .open(open) }
        #expect(result == .changed)
        #expect(presses.withLock { $0 } == 0)
    }

    @Test("Inspector rechecks authorization after AX read before activating button")
    func inspectorRechecksAfterAXReadBeforeActivation() async throws {
        let open = OpenMacPrompt(
            prompt: .permission, window: 72, ownerPID: 50, frame: CGRect(x: 400, y: 300, width: 300, height: 180)
        )
        let presses = Mutex(0)
        let liveStateBox = Mutex<MacPromptLiveState>(.open(open))
        let snapshot = Self.makeWindowSnapshot(
            texts: ["Allow Terminal?"],
            denyFrame: CGRect(x: 410, y: 400, width: 90, height: 30),
            allowFrame: CGRect(x: 520, y: 400, width: 90, height: 30),
            onPress: {
                presses.withLock { $0 += 1 }
                return true
            }
        )
        let withdrawOnRead = Mutex(false)
        let inspector = SystemMacPromptInspector(
            virtualMouse: nil,
            windowReader: { target in
                guard target.window == 72 else { return nil }
                if withdrawOnRead.withLock({ $0 }) {
                    liveStateBox.withLock { $0 = .stopped(.withdrawn) }
                }
                return snapshot
            },
            settleDuration: .zero
        )
        let inspected = try #require(inspector.inspect(open))
        withdrawOnRead.withLock { $0 = true }
        let withdrawnResult = await inspector.perform(.approved, on: inspected) { liveStateBox.withLock { $0 } }
        #expect(withdrawnResult == .withdrawn)
        #expect(presses.withLock { $0 } == 0)
    }

    @Test("Inspector never treats dialog closure after a failed AXPress as done")
    func inspectorRequiresSuccessfulActivationBeforeDone() async throws {
        let open = OpenMacPrompt(
            prompt: .permission, window: 73, ownerPID: 50, frame: CGRect(x: 400, y: 300, width: 300, height: 180)
        )
        let liveStateBox = Mutex<MacPromptLiveState>(.open(open))
        let snapshot = Self.makeWindowSnapshot(
            texts: ["Allow Terminal?"],
            denyFrame: CGRect(x: 410, y: 400, width: 90, height: 30),
            allowFrame: CGRect(x: 520, y: 400, width: 90, height: 30),
            onPress: {
                liveStateBox.withLock { $0 = .closed }
                return false
            }
        )
        let inspector = SystemMacPromptInspector(
            virtualMouse: nil,
            windowReader: { $0.window == 73 ? snapshot : nil },
            settleDuration: .zero
        )
        let inspected = try #require(inspector.inspect(open))
        let result = await inspector.perform(.denied, on: inspected) { liveStateBox.withLock { $0 } }
        #expect(result == .changed)
    }

    @Test("Disconnected permission prompt correlates alert ID and runs Allow or Deny on connect")
    func disconnectedPermissionPromptPushesConnectsAndActs() async throws {
        for decision in [ApprovalDecision.approved, .denied] {
            let promptFinder = LivePromptFinder()
            let inspector = FakePromptInspector { _ in
                promptFinder.set(nil)
                return .done
            }
            let sender = AlertRecorder()
            let harness = try await BiometricUnlockTestHarness.start(
                initialScreenLocked: false,
                expectedPasswordToUnlock: nil,
                sendHello: false,
                waits: HostWaits().with { $0.phoneLook = .milliseconds(5) }
            )
            defer { Task { await harness.stop() } }
            harness.useAlerts(sender)
            harness.controller.turnAlerts(true)
            harness.controller.macPromptFinder = promptFinder
            harness.controller.macPromptInspector = inspector

            promptFinder.set(OpenMacPrompt(prompt: .permission, window: 501, ownerPID: 77))
            harness.controller.pollMacPromptForNotifications()

            try await waitUntilMain { sender.sent.count == 1 }
            let hostKey = try #require(harness.controller.hostPublicKey)
            let seal = try ApprovalAlertSeal(client: harness.clientKey, host: hostKey)
            let alert = try #require(seal.open(sender.sent[0].sealed))

            try await harness.sendHello()
            let request = try await harness.nextApprovalRequest()
            #expect(request.id == alert.id)
            guard case let .macPrompt(approval) = request.subject else {
                Issue.record("Expected macPrompt approval, got \(request.subject)")
                return
            }
            #expect(approval.prompt == .permission)

            try await harness.answer(request, decision)
            let ended = try await harness.nextApprovalEnd()
            #expect(ended == ApprovalEnding(id: request.id, end: decision == .approved ? .done : .denied))
            #expect(inspector.decisions == [decision])
            try await waitUntilMain { sender.removed == sender.sent.map(\.recordID) }
            #expect(harness.auditLog.readEntries().map(\.action).contains("approval_mac_permission_prompt"))
        }
    }
}

extension HostMacPromptApprovalTests {
    @Test("Physical denial fails closed on audit error and propagates real changed/failed outcomes")
    func physicalDenialRequiresAuditReservationAndPropagatesOutcome() async throws {
        let promptFinder = LivePromptFinder()
        let inspector = FakePromptInspector { _ in .changed }
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false, expectedPasswordToUnlock: nil, sendHello: false
        )
        defer { Task { await harness.stop() } }
        harness.controller.macPromptFinder = promptFinder
        harness.controller.macPromptInspector = inspector
        try await harness.sendHello()
        try await waitUntilMain { harness.controller.activeSessionWelcomeSent }

        promptFinder.set(OpenMacPrompt(prompt: .permission, window: 610, ownerPID: 88))
        harness.controller.pollMacPromptForNotifications()
        let changedRequest = try await harness.nextApprovalRequest()
        try await harness.answer(changedRequest, .denied)
        #expect(try await harness.nextApprovalEnd() == ApprovalEnding(id: changedRequest.id, end: .changed))

        harness.controller.care.approvalAuditWriter = CareAuditWriter(auditLog: FailingApprovalAuditLog())
        let auditFailInspector = FakePromptInspector { _ in .done }
        harness.controller.macPromptInspector = auditFailInspector
        promptFinder.set(OpenMacPrompt(prompt: .permission, window: 611, ownerPID: 88))
        harness.controller.pollMacPromptForNotifications()
        let auditFailRequest = try await harness.nextApprovalRequest()
        try await harness.answer(auditFailRequest, .denied)
        #expect(try await harness.nextApprovalEnd() == ApprovalEnding(id: auditFailRequest.id, end: .failed))
        #expect(auditFailInspector.decisions.isEmpty)
    }

    @Test("Disconnected password prompt correlates alert ID and cleans up when closed locally")
    func disconnectedPasswordPromptPushesCorrelatesAndCleansUp() async throws {
        let promptFinder = LivePromptFinder()
        let sender = AlertRecorder()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false, expectedPasswordToUnlock: nil, sendHello: false
        )
        defer { Task { await harness.stop() } }
        harness.useAlerts(sender)
        harness.controller.turnAlerts(true)
        harness.controller.macPromptFinder = promptFinder

        promptFinder.set(OpenMacPrompt(prompt: .password, window: 808, ownerPID: 55))
        harness.controller.pollMacPromptForNotifications()
        try await waitUntilMain { sender.sent.count == 1 }
        let hostKey = try #require(harness.controller.hostPublicKey)
        let seal = try ApprovalAlertSeal(client: harness.clientKey, host: hostKey)
        let alert = try #require(seal.open(sender.sent[0].sealed))
        #expect(harness.controller.alerts.activePasswordPromptAlert?.alertID == alert.id)

        promptFinder.set(nil)
        harness.controller.pollMacPromptForNotifications()
        try await waitUntilMain { sender.removed == sender.sent.map(\.recordID) }
        #expect(harness.controller.alerts.activePasswordPromptAlert == nil)
    }

    @Test("Background watcher enforces 3-question rate limit and retries after busy refusal")
    func backgroundWatcherEnforcesQuestionLimitAndRetriesAfterBusy() async throws {
        let promptFinder = LivePromptFinder()
        let inspector = FakePromptInspector { _ in .done }
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false, expectedPasswordToUnlock: nil, sendHello: false
        )
        defer { Task { await harness.stop() } }
        harness.controller.macPromptFinder = promptFinder
        harness.controller.macPromptInspector = inspector
        try await harness.sendHello()
        try await waitUntilMain { harness.controller.activeSessionWelcomeSent }

        let busyTask = Task { await harness.controller.askPhone(.test) { _ in .done } }
        let busyRequest = try await harness.nextApprovalRequest()
        promptFinder.set(OpenMacPrompt(prompt: .permission, window: 700, ownerPID: 91))
        harness.controller.pollMacPromptForNotifications()
        #expect(harness.controller.deliveredMacPromptWindow == nil)

        try await harness.answer(busyRequest, .denied)
        _ = try await harness.nextApprovalEnd()
        _ = await busyTask.value

        harness.controller.pollMacPromptForNotifications()
        let retriedRequest = try await harness.nextApprovalRequest()
        try await harness.answer(retriedRequest, .approved)
        _ = try await harness.nextApprovalEnd()

        promptFinder.set(nil)
        harness.controller.pollMacPromptForNotifications()

        for index in 1 ... 3 {
            promptFinder.set(OpenMacPrompt(prompt: .question, window: 710 + index, ownerPID: 92))
            harness.controller.pollMacPromptForNotifications()
            let request = try await harness.nextApprovalRequest()
            try await harness.answer(request, .approved)
            _ = try await harness.nextApprovalEnd()
        }

        let inspectBeforeLimit = inspector.inspectCount
        promptFinder.set(OpenMacPrompt(prompt: .question, window: 714, ownerPID: 92))
        harness.controller.pollMacPromptForNotifications()
        promptFinder.set(OpenMacPrompt(prompt: .question, window: 715, ownerPID: 92))
        harness.controller.pollMacPromptForNotifications()
        #expect(inspector.inspectCount == inspectBeforeLimit)
        #expect(harness.controller.activeMacPromptApprovalWindow == nil)
    }

    @Test("Local dismissal of a permission dialog immediately withdraws an open phone approval")
    func localDismissalWithdrawsOpenApproval() async throws {
        let promptFinder = LivePromptFinder()
        let inspector = FakePromptInspector { _ in .done }
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false, expectedPasswordToUnlock: nil, sendHello: false
        )
        defer { Task { await harness.stop() } }
        harness.controller.macPromptFinder = promptFinder
        harness.controller.macPromptInspector = inspector
        try await harness.sendHello()
        try await waitUntilMain { harness.controller.activeSessionWelcomeSent }

        promptFinder.set(OpenMacPrompt(prompt: .permission, window: 912, ownerPID: 88))
        harness.controller.pollMacPromptForNotifications()
        let request = try await harness.nextApprovalRequest()

        promptFinder.set(nil)
        harness.controller.pollMacPromptForNotifications()
        let ended = try await harness.nextApprovalEnd()
        #expect(ended == ApprovalEnding(id: request.id, end: .withdrawn))
        #expect(inspector.decisions.isEmpty)
    }

    private static func makeWindowSnapshot(
        texts: [String],
        denyFrame: CGRect,
        allowFrame: CGRect,
        onPress: @escaping @Sendable () -> Bool
    ) -> MacPromptWindowSnapshot {
        MacPromptWindowSnapshot(
            texts: texts,
            buttons: [
                MacPromptButtonNode(
                    candidate: PromptButtonCandidate(
                        title: "Don’t Allow", frame: denyFrame, isDefault: false, isCancel: true
                    ),
                    press: onPress
                ),
                MacPromptButtonNode(
                    candidate: PromptButtonCandidate(
                        title: "Allow", frame: allowFrame, isDefault: true, isCancel: false
                    ),
                    press: onPress
                )
            ]
        )
    }
}

private final class LivePromptFinder: MacPromptFinding {
    private let current = Mutex<OpenMacPrompt?>(nil)

    func set(_ prompt: OpenMacPrompt?) { current.withLock { $0 = prompt } }
    func openPrompt() -> OpenMacPrompt? { current.withLock { $0 } }
}

final class FakePromptInspector: MacPromptInspecting {
    private struct State {
        var decisions: [ApprovalDecision] = []
        var inspectCount = 0
    }

    private let state = Mutex(State())
    private let onPerform: @Sendable (ApprovalDecision) -> ApprovalEnd

    init(onPerform: @escaping @Sendable (ApprovalDecision) -> ApprovalEnd) {
        self.onPerform = onPerform
    }

    var decisions: [ApprovalDecision] { state.withLock(\.decisions) }
    var inspectCount: Int { state.withLock(\.inspectCount) }

    func inspect(_ open: OpenMacPrompt) -> InspectedMacPrompt? {
        state.withLock { $0.inspectCount += 1 }
        return SystemMacPromptInspector.buildApproval(
            open: open,
            texts: ["“Terminal” would like to access files in your Desktop folder."],
            buttons: [
                PromptButtonCandidate(title: "Don’t Allow", frame: nil, isDefault: false, isCancel: true),
                PromptButtonCandidate(title: "Allow", frame: nil, isDefault: true, isCancel: false)
            ]
        )
    }

    func perform(
        _ decision: ApprovalDecision,
        on inspected: InspectedMacPrompt,
        liveState: @Sendable () async -> MacPromptLiveState
    ) async -> ApprovalEnd {
        guard case let .open(current) = await liveState(),
              current.window == inspected.open.window
        else { return .changed }
        state.withLock { $0.decisions.append(decision) }
        return onPerform(decision)
    }
}

private struct FailingApprovalAuditLog: CareAuditLogging {
    let protectedDirectoryPath = "/var/empty/vetro-failing-approval-audit"

    func reserveForConfirm(_: CareAuditAttempt) -> CareAuditReservationToken? { nil }
    func completeConfirm(_: CareAuditAttempt, reservation _: CareAuditReservationToken) -> Bool { false }
    func record(_: CareAuditAttempt) -> Bool { false }
}
