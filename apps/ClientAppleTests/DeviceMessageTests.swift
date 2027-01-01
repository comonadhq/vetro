import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("The messages of the devices wait in the one order", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct DeviceMessageTests {
    private let place = MessagePlace.workspace(isCovered: false, showsGuide: true)

    private func kinds(on store: WorkspaceStore) -> [MessageKind] {
        store.messages(in: place).map(\.id.kind)
    }

    @Test("The microphone asks after an approval, and VoiceOver waits for it [control:client-message-microphone]")
    func microphoneWaitsForTheApproval() async throws {
        let store = try await makeDisplayFocusClientFixture(features: .v1Baseline.union(.microphone)).store
        let request = try ApprovalRequest.sample()
        store.applyApprovalControl(.approvalRequest(request))
        _ = store.takeWords(in: place)
        store.microphoneListenersChanged(
            to: MicrophoneListeners(revision: 1, all: [MicrophoneListener(id: 1, name: "Call")])
        )
        #expect(kinds(on: store) == [.approvalAsks])
        #expect(store.takeWords(in: place) == nil)

        store.applyApprovalControl(.approvalEnded(id: request.id, .withdrawn))
        store.closeApproval(request.id)
        #expect(kinds(on: store) == [.microphoneAsks])
        #expect(store.takeWords(in: place)?.contains("Call") == true)
        #expect(store.takeWords(in: place) == nil)
        #expect(store.messagesThatEnd(in: place).isEmpty)
        await store.disconnect(reason: "test complete")
    }

    @Test("The offer for a controller waits for its turn and then ends by itself [control:client-message-controller]")
    func offerWaitsForItsTurn() async throws {
        let store = try await makeDisplayFocusClientFixture(features: .v1Baseline).store
        let request = try ApprovalRequest.sample()
        store.applyApprovalControl(.approvalRequest(request))
        store.controllerConnected(true)
        #expect(kinds(on: store) == [.approvalAsks])
        store.endMessages(store.messagesThatEnd(in: place))
        #expect(store.gamepad.offersController)

        store.applyApprovalControl(.approvalEnded(id: request.id, .withdrawn))
        store.closeApproval(request.id)
        #expect(store.messagesThatEnd(in: place).map(\.kind) == [.controllerOffer])
        store.endMessages(store.messagesThatEnd(in: place))
        #expect(!store.gamepad.offersController)
        #expect(!kinds(on: store).contains(.controllerOffer))
        await store.disconnect(reason: "test complete")
    }

    @Test("The offer to draw waits for its turn and then ends by itself [control:client-message-pencil]")
    func offerToDrawWaitsForItsTurn() async throws {
        let store = try await makeDisplayFocusClientFixture(features: .v1Baseline).store
        store.touchAndToolbar.practice = nil
        let request = try ApprovalRequest.sample()
        store.applyApprovalControl(.approvalRequest(request))
        store.offerPencil()
        #expect(kinds(on: store) == [.approvalAsks])
        store.endMessages(store.messagesThatEnd(in: place))
        #expect(store.productivity.devices.offersPencil)

        store.applyApprovalControl(.approvalEnded(id: request.id, .withdrawn))
        store.closeApproval(request.id)
        #expect(store.messagesThatEnd(in: place).map(\.kind) == [.pencilOffer])
        #expect(store.takeWords(in: place) == String(localized: PencilOffer.question))
        store.endMessages(store.messagesThatEnd(in: place))
        #expect(!store.productivity.devices.offersPencil)
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "The badge of a mode shows its words only in the first 4 seconds [control:mode-badge-small]",
        arguments: [(Duration.zero, true), (.seconds(5), false)]
    )
    func badgeStaysSmall(age: Duration, showsWords: Bool) async throws {
        let badge = ModeBadge(function: .simulatorFingers, stopLabel: "Stop Simulator Fingers") {}
            .environment(\.modeStart, .now - age)
        let lines = try await recognizeRenderedLines(in: badge, size: CGSize(width: 402, height: 80), style: .light)
        #expect(lines.contains { $0.text.contains("Simulator") } == showsWords, "\(lines.map(\.text))")
    }

    @Test("A panel that hides the badge starts no new time, and a new mode does [control:mode-badge-clock]")
    func timeBelongsToTheMode() async throws {
        let probe = ClockProbe()
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100)) { window in
            window.rootViewController = UIHostingController(rootView: ClockProbeView(probe: probe))
            window.makeKeyAndVisible()
            try await waitForClientCondition(label: "the start of the mode") { probe.start != nil }
            let first = probe.start
            probe.isHidden = true
            try await waitForClientCondition(label: "the panel") { probe.start == nil }
            probe.isHidden = false
            try await waitForClientCondition(label: "the badge again") { probe.start != nil }
            #expect(probe.start == first)
            probe.tool = .simulatorFingers
            try await waitForClientCondition(label: "the next mode") { probe.start != first }
        }
    }

    @Test("A tool on the picture stays in reach, and the gamepad shows no guide [control:client-message-tool]")
    func toolStaysInReach() async throws {
        let store = try await makeDisplayFocusClientFixture(features: .v1Baseline).store
        store.productivity.devices.pictureTool = .pencil
        try store.applyApprovalControl(.approvalRequest(.sample()))
        #expect(kinds(on: store) == [.approvalAsks, .pictureMode])

        store.productivity.devices.pictureTool = nil
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
        store.touchAndToolbar.waitingHint = .tool(.touch)
        #expect(store.openMessages.contains { $0.id.kind == .guide })
        store.setGamepad(isOn: true)
        #expect(!store.openMessages.contains { $0.id.kind == .guide })
        await store.disconnect(reason: "test complete")
    }
}

@MainActor
@Observable
private final class ClockProbe {
    var tool: PictureTool? = .pencil
    var isHidden = false
    @ObservationIgnored var start: ContinuousClock.Instant?
}

private struct ClockProbeView: View {
    private struct Badge: View {
        let probe: ClockProbe
        @Environment(\.modeStart) private var start

        var body: some View {
            Color.clear
                .onChange(of: start, initial: true) { probe.start = start }
                .onDisappear { probe.start = nil }
        }
    }

    let probe: ClockProbe

    var body: some View {
        ZStack {
            if !probe.isHidden {
                Badge(probe: probe)
            }
        }
        .modifier(ModeClock(tool: probe.tool))
    }
}
