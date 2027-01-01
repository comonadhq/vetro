import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("The owner sends a test request from the Mac to the phone", .timeLimit(.minutes(1)))
@MainActor
struct HostApprovalTests {
    @Test("A test request reaches the phone, and the Mac shows the answer [control:host-approval-test]")
    func requestOfTheOwnerReachesThePhone() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }

        let test = Task { await harness.controller.sendTestApproval() }
        let request = try await harness.nextApprovalRequest()
        #expect(harness.controller.history.entries.first?.event == .requested)
        #expect(harness.controller.history.entries.first?.peer == harness.clientKey.publicKey.hexString)
        #expect(request.subject == .test)
        #expect(request.secondsLeft == 120)
        #expect(harness.controller.approvalTest == .waiting(deviceName: "Owner iPhone"))
        try await harness.answer(request, .approved)

        #expect(try await harness.nextApprovalEnd() == .init(id: request.id, end: .done))
        await test.value
        #expect(harness.controller.approvalTest == .finished(.ended(.done)))
        #expect(harness.controller.history.entries.prefix(2).map(\.event) == [.approved, .requested])
        #expect(harness.auditLog.readEntries().map(\.result) == ["started", "done"])
    }

    @Test("A locked Mac still accepts an answer that needs no screen [control:host-approval-locked]")
    func lockedMacAcceptsAnAnswer() async throws {
        let harness = try await startMac(isLocked: true)
        defer { Task { await harness.stop() } }

        let test = Task { await harness.controller.sendTestApproval() }
        try await harness.answer(harness.nextApprovalRequest(), .approved)
        await test.value

        #expect(harness.controller.approvalTest == .finished(.ended(.done)))
        #expect(harness.injector.count() == 0)
    }

    @Test("View-Only that starts ends the open request, and the phone learns it [control:host-approval-view-only]")
    func viewOnlyEndsTheOpenRequest() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }

        let test = Task { await harness.controller.sendTestApproval() }
        let request = try await harness.nextApprovalRequest()
        await harness.controller.setViewOnly(true)

        #expect(try await harness.nextApprovalEnd() == .init(id: request.id, end: .withdrawn))
        await test.value
        await harness.controller.sendTestApproval()
        #expect(harness.controller.approvalTest == .finished(.notAsked(.viewOnly)))
    }

    @Test("With no phone, or with an older one, the Mac asks nobody [control:host-approval-not-asked]")
    func macWithNoPhoneAsksNobody() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        await controller.sendTestApproval()
        #expect(controller.approvalTest == .finished(.notAsked(.noDevice)))

        let harness = try await startMac(features: .v1Baseline.subtracting(.approvals))
        defer { Task { await harness.stop() } }
        await harness.controller.sendTestApproval()
        #expect(harness.controller.approvalTest == .finished(.notAsked(.olderDevice)))
    }

    @Test("Removing the phone ends its request in its first step [control:host-approval-removed]")
    func removingThePhoneEndsItsRequest() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }
        let test = Task { await harness.controller.sendTestApproval() }
        _ = try await harness.nextApprovalRequest()
        let peer = try #require(harness.controller.pairedPeers.first)

        let removal = Task.immediate { try await harness.controller.revokePeer(peer) }
        #expect(harness.controller.approvalDesk.isWithdrawn)
        #expect(harness.controller.activeSessionID == nil)
        try await removal.value
        await test.value

        #expect(harness.controller.approvalTest == .finished(.ended(.withdrawn)))
    }

    @Test("A removed phone loses its Session before the Mac waits for a log [control:host-approval-removing]")
    func removalEndsTheSessionBeforeEachWait() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }
        let (controller, log, hold) = (harness.controller, ApprovalLogDouble(), DispatchSemaphore(value: 0))
        try await controller.enableRemoteUnlock(password: "a made-up password")
        log.onRecord = { hold.wait() }
        controller.care.unlockAuditWriter = CareAuditWriter(auditLog: log)
        let peer = try #require(controller.pairedPeers.first)
        let revision = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        func click() async throws {
            for isDown in [true, false] {
                let event = InputEvent.pointerButton(
                    button: .left, isDown: isDown, normalizedX: 0.5, normalizedY: 0.5
                )
                let input = try SurfaceInput(surfaceRevision: revision, event: event)
                try await harness.client.sendFrame(WireFrame(channel: .input, payload: input.encode()))
            }
        }
        try await click()
        try await waitUntilMain { harness.injector.count() >= 2 }
        let earlier = harness.injector.count()

        let removal = Task.immediate { try await controller.revokePeer(peer) }
        #expect(controller.activeSessionID == nil)
        #expect(!controller.unlockCoordinator.isOptedIn)
        try await waitUntilMain { controller.pairedPeers.isEmpty }
        try? await click()
        #expect(await controller.askPhone(.test) { _ in .done } == .notAsked(.noDevice))

        hold.signal()
        try await removal.value
        #expect(harness.injector.count() == earlier)
    }

    @Test("A stop of the sharing ends the request, also when the picture comes back [control:host-approval-stopped]")
    func stopOfTheSharingEndsTheRequest() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }
        try await waitUntilMain { harness.controller.surfaceState.activeDisplayStreamID != nil }
        let test = Task { await harness.controller.sendTestApproval() }
        let request = try await harness.nextApprovalRequest()

        await harness.captureSource.simulateDisplayInactive(reason: .userStopped)

        #expect(try await harness.nextApprovalEnd() == .init(id: request.id, end: .withdrawn))
        await test.value
        let shown = try await harness.requestSurface { .selectDisplay(requestID: $0, displayID: 1) }
        #expect(shown.rejection == nil)
        try await harness.answer(request, .approved)
        #expect(try await harness.nextApprovalEnd() == .init(id: request.id, end: .expired))
        #expect(harness.auditLog.readEntries().map(\.result) == ["withdrawn"])
    }

    @Test("A phone that disconnects ends its request [control:host-approval-disconnect]")
    func phoneThatDisconnectsEndsItsRequest() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }
        let test = Task { await harness.controller.sendTestApproval() }
        _ = try await harness.nextApprovalRequest()

        await harness.client.close()
        await test.value

        #expect(harness.controller.approvalTest == .finished(.ended(.withdrawn)))
    }

    @Test(
        "With no phone, an alert goes to each paired phone, and the request waits for it [control:host-alert-connect]"
    )
    func alertBringsThePhone() async throws {
        let sender = AlertRecorder()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: false
        )
        defer { Task { await harness.stop() } }
        harness.useAlerts(sender)
        harness.controller.turnAlerts(true)

        let test = Task { await harness.controller.sendTestApproval() }
        try await waitUntilMain { sender.sent.count == 1 }
        try await waitUntilMain { harness.controller.approvalTest == .alerting }
        let hostKey = try #require(harness.controller.hostPublicKey)
        let seal = try ApprovalAlertSeal(client: harness.clientKey, host: hostKey)
        let alert = try #require(seal.open(sender.sent[0].sealed))
        #expect(alert.endsAtUnixSeconds == UInt64(harness.clockBox.now()) + 60)

        harness.clockBox.advance(by: 40)
        try await harness.sendHello()
        let request = try await harness.nextApprovalRequest()
        #expect(request.secondsLeft == 100)
        try await harness.answer(request, .approved)
        await test.value
        #expect(harness.controller.approvalTest == .finished(.ended(.done)))
        try await waitUntilMain { sender.removed == sender.sent.map(\.recordID) }
    }

    @Test("A slow transport delays neither the phone nor the question [control:host-alert-slow]")
    func slowTransportDelaysNothing() async throws {
        let sender = AlertRecorder(isStuck: true)
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: false
        )
        defer { Task { await harness.stop() } }
        harness.useAlerts(sender)
        harness.controller.turnAlerts(true)

        let test = Task { await harness.controller.sendTestApproval() }
        try await waitUntilMain { sender.sent.count == 1 }
        try await harness.sendHello()
        try await harness.answer(harness.nextApprovalRequest(), .approved)
        await test.value

        #expect(harness.controller.approvalTest == .finished(.ended(.done)))
        #expect(sender.removed.isEmpty)
        sender.release()
        try await waitUntilMain { sender.removed.count == 1 }
    }

    @Test("A request that no phone can get sends no alert [control:host-alert-limits]")
    func impossibleRequestSendsNoAlert() async throws {
        let sender = AlertRecorder()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: false
        )
        defer { Task { await harness.stop() } }
        harness.useAlerts(sender)
        harness.controller.turnAlerts(true)
        let controller = harness.controller

        await controller.setViewOnly(true)
        #expect(await controller.askPhoneAnywhere(.test) { _ in .done } == .notAsked(.viewOnly))
        await controller.setViewOnly(false)
        #expect(sender.sent.isEmpty)

        let first = Task { await controller.askPhoneAnywhere(.test) { _ in .done } }
        try await waitUntilMain { sender.sent.count == 1 }
        #expect(await controller.askPhoneAnywhere(.test) { _ in .done } == .notAsked(.refused(.busy)))
        harness.clockBox.advance(by: 60)
        #expect(await first.value == .notAsked(.nobodyConnected))

        for count in 2 ... 5 {
            let next = Task { await controller.askPhoneAnywhere(.test) { _ in .done } }
            try await waitUntilMain { sender.sent.count == count }
            harness.clockBox.advance(by: 60)
            #expect(await next.value == .notAsked(.nobodyConnected))
        }
        #expect(await controller.askPhoneAnywhere(.test) { _ in .done } == .notAsked(.tooManyAlerts))
        #expect(sender.sent.count == 5)
    }

    @Test("An alert that no server took ends the wait and does not count [control:host-alert-no-server]")
    func alertThatNoServerTookDoesNotCount() async throws {
        let sender = AlertRecorder(isRefused: true)
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: false
        )
        defer { Task { await harness.stop() } }
        harness.useAlerts(sender)
        harness.controller.turnAlerts(true)

        for count in 1 ... 6 {
            #expect(await harness.controller.askPhoneAnywhere(.test) { _ in .done } == .notAsked(.alertNotSent))
            #expect(sender.sent.count == count)
        }
    }

    @Test("Alerts that are off, not ready or without an answer ask nobody [control:host-alert-off]")
    func alertsThatAreOffAskNobody() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: false
        )
        defer { Task { await harness.stop() } }
        let sender = AlertRecorder()
        harness.useAlerts(sender)
        await harness.controller.sendTestApproval()
        #expect(harness.controller.approvalTest == .finished(.notAsked(.noDevice)))
        #expect(sender.sent.isEmpty)

        harness.controller.turnAlerts(true)
        let test = Task { await harness.controller.sendTestApproval() }
        try await waitUntilMain { sender.sent.count == 1 }
        harness.clockBox.advance(by: 60)
        await test.value
        #expect(harness.controller.approvalTest == .finished(.notAsked(.nobodyConnected)))
        try await waitUntilMain { sender.removed.count == 1 }

        let notReady = AlertRecorder(route: .notInThisBuild)
        harness.useAlerts(notReady)
        harness.controller.turnAlerts(true)
        await harness.controller.sendTestApproval()
        #expect(notReady.sent.isEmpty)
        #expect(HostAlertServices.inMemory().sender.route == .notInThisBuild)
        #expect(!HostAlertServices.inMemory().settings.isOn)
    }

    @Test("With an open Session the Mac sends no alert [control:host-alert-session]")
    func openSessionNeedsNoAlert() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }
        let sender = AlertRecorder()
        harness.useAlerts(sender)
        harness.controller.turnAlerts(true)

        let test = Task { await harness.controller.sendTestApproval() }
        try await harness.answer(harness.nextApprovalRequest(), .approved)
        await test.value
        #expect(sender.sent.isEmpty)
    }

    @Test(
        "Settings gives each outcome its own sentence [control:host-approval-sentences]",
        arguments: [
            (.ended(.done), "Approved. Your phone can answer this Mac."),
            (.ended(.denied), "Denied on the phone. This Mac did nothing."),
            (.ended(.expired), "Nobody answered in time. This Mac did nothing."),
            (.ended(.changed), "The request changed before the answer. This Mac did nothing."),
            (.ended(.failed), "This Mac couldn’t finish the request. It did nothing."),
            (.ended(.withdrawn), "The connection or the control of this Mac ended. This Mac did nothing."),
            (.notAsked(.noDevice), "No iPhone or iPad controls this Mac now. Open Vetro there and connect first."),
            (.notAsked(.alertNotSent), "This Mac couldn’t send the alert. Check its connection, then try again."),
            (
                .notAsked(.nobodyConnected),
                "No phone connected in 1 minute. If no alert came, check Alerts From Your Macs there. "
                    + "If one came, check the connection of the phone."
            ),
            (.notAsked(.olderDevice), "Update Vetro on your iPhone or iPad first."),
            (.notAsked(.viewOnly), "View-Only is on, or somebody stopped sharing. No device can approve now."),
            (.notAsked(.refused(.busy)), "Another request waits for its answer."),
            (.notAsked(.refused(.tooMany)), "Too many requests. Wait a minute."),
            (.notAsked(.tooManyAlerts), "Too many alerts. Wait 10 minutes, or open Vetro on your phone.")
        ] as [(ApprovalOutcome, String)]
    )
    func settingsNamesEachOutcome(outcome: ApprovalOutcome, sentence: String) {
        #expect(HostApprovalTest.finished(outcome).line == sentence)
    }

    private func startMac(
        isLocked: Bool = false,
        features: ProtocolFeatureSet = .v1Baseline
    ) async throws -> BiometricUnlockTestHarness {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: isLocked,
            expectedPasswordToUnlock: nil,
            sendHello: false
        )
        try await harness.send(.hello(
            HelloPayload(deviceName: "Owner iPhone", supportsHEVC: true, features: features)
        ))
        try await waitUntilMain { harness.controller.activeSessionWelcomeSent }
        return harness
    }
}

struct ApprovalEnding: Equatable {
    let id: UUID
    let end: ApprovalEnd
}

extension BiometricUnlockTestHarness {
    func nextApprovalRequest() async throws -> ApprovalRequest {
        try await awaitMessage { message in
            if case let .approvalRequest(request) = message { request } else { nil }
        }
    }

    func nextApprovalEnd() async throws -> ApprovalEnding {
        try await awaitMessage { message in
            if case let .approvalEnded(id, end) = message { ApprovalEnding(id: id, end: end) } else { nil }
        }
    }

    func answer(_ request: ApprovalRequest, _ decision: ApprovalDecision) async throws {
        try await send(.approvalAnswer(
            ApprovalAnswer(id: request.id, nonce: request.nonce, decision: decision)
        ))
    }
}

final class AlertRecorder: ApprovalAlertSending {
    private let state = Mutex((sent: [SealedAlert](), removed: [UUID]()))
    private let isStuck: Mutex<Bool>
    private let isRefused: Bool
    let route: AlertRoute

    init(route: AlertRoute = .ready, isStuck: Bool = false, isRefused: Bool = false) {
        self.route = route
        self.isRefused = isRefused
        self.isStuck = Mutex(isStuck)
    }

    func release() {
        isStuck.withLock { $0 = false }
    }

    var sent: [SealedAlert] {
        state.withLock { $0.sent }
    }

    var removed: [UUID] {
        state.withLock { $0.removed }
    }

    func send(_ alert: SealedAlert) async -> Bool {
        state.withLock { $0.sent.append(alert) }
        while isStuck.withLock({ $0 }) {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return !isRefused
    }

    func remove(recordID: UUID) async {
        state.withLock { $0.removed.append(recordID) }
    }
}

extension BiometricUnlockTestHarness {
    func useAlerts(_ sender: AlertRecorder) {
        controller.alerts = HostAlertState(services: HostAlertServices(settings: HostAlertSettings(), sender: sender))
    }
}

extension HostApprovalTests {
    @Test(
        "Settings says that an alert is sent only after a server took it [control:host-alert-test-line]",
        arguments: [true, false]
    )
    func waitsForTheServer(isRefused: Bool) async throws {
        let sender = AlertRecorder(isStuck: true, isRefused: isRefused)
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false, expectedPasswordToUnlock: nil, sendHello: false
        )
        defer { Task { await harness.stop() } }
        harness.useAlerts(sender)
        let controller = harness.controller
        controller.turnAlerts(true)

        let test = Task { await controller.sendTestApproval() }
        try await waitUntilMain { sender.sent.count == 1 }
        #expect(controller.approvalTest == .sendingAlert)
        #expect(controller.approvalTest.line == "This Mac sends an alert to your phone…")
        sender.release()
        if !isRefused {
            try await waitUntilMain { controller.approvalTest == .alerting }
            harness.clockBox.advance(by: 60)
        }
        await test.value
        #expect(controller.approvalTest == .finished(.notAsked(isRefused ? .alertNotSent : .nobodyConnected)))
    }

    enum EndOfWait: CaseIterable {
        case alertsOff, viewOnly, deadline, cancelled
    }

    @Test("A phone that arrives after the wait cannot revive the request", arguments: EndOfWait.allCases)
    func withdrawAlert(reason: EndOfWait) async throws {
        let sender = AlertRecorder()
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false, expectedPasswordToUnlock: nil, sendHello: false
        )
        defer { Task { await harness.stop() } }
        harness.useAlerts(sender)
        let controller = harness.controller
        controller.turnAlerts(true)
        let request = Task { await controller.askPhoneAnywhere(.test) { _ in .done } }
        try await waitUntilMain { sender.sent.count == 1 }
        switch reason {
        case .viewOnly:
            await controller.setViewOnly(true)
            await controller.setViewOnly(false)
            #expect(!controller.alerts.isWaiting)
        case .alertsOff:
            controller.turnAlerts(false)
            controller.turnAlerts(true)
            #expect(!controller.alerts.isWaiting)
        case .deadline:
            harness.clockBox.advance(by: 60)
        case .cancelled:
            request.cancel()
        }
        try await harness.sendHello()
        try await waitUntilMain { controller.activeSessionWelcomeSent && !controller.alerts.isWaiting }
        try await waitUntilMain { sender.removed == sender.sent.map(\.recordID) }
        try #require(!controller.history.entries.contains { $0.event == .requested })
        #expect(await request.value == .notAsked(reason == .deadline ? .nobodyConnected : .noDevice))
    }
}
