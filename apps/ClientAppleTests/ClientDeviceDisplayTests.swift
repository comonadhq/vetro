import CoreGraphics
import CoreProtocol
import Foundation
import Testing
import TransportCore
@testable import VetroClient

@Suite("The phone asks for the Mac display and keeps the choice")
@MainActor
struct ClientDeviceDisplayTests {
    @Test("Ten changes in a row send one request, and a later change waits for the answer [control:device-display-one]")
    func changesSendOneRequest() async throws {
        let phone = try await DisplayPhone.start(settleTime: .milliseconds(400))
        await phone.turnOn()
        try await phone.answer(with: phone.vetroDisplay, revision: 2)

        for width in 1001 ... 1010 {
            phone.show(width: CGFloat(width))
            try await Task.sleep(for: .milliseconds(50))
        }
        try await phone.wait { await phone.requests().count == 2 }
        #expect(await phone.requests() == [phone.request(width: 1210), phone.request(width: 1010)])

        phone.show(width: 900)
        await phone.settle()
        #expect(await phone.requests().count == 2)
        try await phone.answer(with: phone.vetroDisplay, revision: 3)
        try await phone.wait { await phone.requests().count == 3 }
        #expect(await phone.requests().last == phone.request(width: 900))
        await phone.stop()
    }

    @Test("A refused size does not go out again until the shape changes [control:device-display-refused]")
    func refusedSizeDoesNotRepeat() async throws {
        let phone = try await DisplayPhone.start()
        await phone.turnOn()
        try await phone.answer(with: phone.vetroDisplay, revision: 2)
        await phone.settle()
        phone.show(width: 900)
        try await phone.wait { await phone.requests().count == 2 }
        try await phone.answer(with: phone.vetroDisplay, revision: 2, rejection: .modeApplyRejected)
        phone.show(width: 900)
        await phone.settle()
        #expect(await phone.requests().count == 2)

        phone.show(width: 1210)
        try await phone.wait { await phone.requests().count == 3 }
        await phone.stop()
    }

    @Test("A person in another picture, or a phone in the background, sends no size [control:device-display-away]")
    func otherPicturesSendNoSize() async throws {
        let phone = try await DisplayPhone.start()
        await phone.turnOn()
        try await phone.answer(with: phone.vetroDisplay, revision: 2)
        await phone.store.selectDisplay(1)
        try await phone.answer(with: phone.builtIn, revision: 3)
        phone.show(width: 900)
        await phone.settle()
        #expect(await phone.requests().count == 1)

        await phone.store.selectDisplay(77)
        try await phone.answer(with: phone.vetroDisplay, revision: 4)
        phone.store.isSceneActive = false
        await phone.settle()
        #expect(await phone.requests().count == 1)

        phone.store.isSceneActive = true
        phone.store.settleDeviceDisplay()
        try await phone.wait { await phone.requests().count == 2 }
        await phone.stop()
    }

    @Test("A blocked Mac gets the request after the block ends [control:device-display-blocked]")
    func blockedMacGetsTheRequestLater() async throws {
        let phone = try await DisplayPhone.start(saved: DeviceDisplayChoice(isOn: true, textSize: .standard))
        phone.store.handleIncomingInputBlock(.screenLocked)
        phone.show(width: 1210)
        await phone.settle()
        #expect(await phone.requests().isEmpty)

        phone.store.handleIncomingInputBlock(nil)
        phone.store.settleDeviceDisplay()
        try await phone.wait { await phone.requests() == [phone.request(width: 1210)] }
        await phone.stop()
    }

    @Test("A new size waits until the person drops a locked item [control:device-display-drag-lock]")
    func newSizeWaitsForTheDrop() async throws {
        let phone = try await DisplayPhone.start(saved: DeviceDisplayChoice(isOn: true, textSize: .standard))
        phone.store.lockItem()
        phone.show(width: 1210)
        await phone.settle()
        #expect(await phone.requests().isEmpty)
        #expect(phone.store.dragLock == .locked)

        phone.store.dropLockedItem()
        try await phone.wait { await phone.requests() == [phone.request(width: 1210)] }
        await phone.stop()
    }

    @Test("A choice of the person comes before the saved display [control:device-display-first]")
    func personChoosesBeforeTheSavedDisplay() async throws {
        let phone = try await DisplayPhone.start(saved: DeviceDisplayChoice(isOn: true, textSize: .standard))
        await phone.store.selectDisplay(2)
        phone.show(width: 1210)
        try await phone.answer(with: phone.builtIn, revision: 2)
        await phone.settle()
        #expect(await phone.requests().isEmpty)
        await phone.stop()
    }

    @Test("The choice returns for its Mac only and goes away with the Pairing [control:device-display-kept]")
    func choiceIsKeptForItsMac() async throws {
        let phone = try await DisplayPhone.start()
        await phone.turnOn()
        #expect(phone.saved == nil)
        try await phone.answer(with: phone.vetroDisplay, revision: 2)
        try await phone.wait { phone.saved == DeviceDisplayChoice(isOn: true, textSize: .standard) }
        await phone.store.chooseMacTextSize(.large)
        #expect(phone.saved == DeviceDisplayChoice(isOn: true, textSize: .large))
        #expect(await phone.requests().last == phone.request(width: 1210, size: .large))
        #expect(DeviceDisplayPreference.load(hostKey: "another Mac", from: phone.defaults) == nil)

        await phone.store.setVetroDisplay(isOn: false)
        try await phone.receive(.surfaceChanged(SurfaceOutcome(
            requestID: nil, surfaceRevision: 3, surface: .display(phone.vetroDisplay)
        )))
        try await phone.wait { phone.store.displayFocusState.lastNonZeroRevision == 3 }
        #expect(phone.saved == DeviceDisplayChoice(isOn: false, textSize: .large))
        #expect(await phone.requests().last == .some(nil))

        await phone.stop()
        await phone.store.removeHost(phone.record)
        #expect(phone.saved == nil)
    }

    @Test("A new size of the phone keeps the keyboard and releases held keys [control:device-display-keys]")
    func newSizeKeepsTheKeyboard() async throws {
        let phone = try await DisplayPhone.start(saved: DeviceDisplayChoice(isOn: true, textSize: .standard))
        await phone.store.enqueuePhysicalKeyDown(hidUsageCode: 4, modifiers: [])?.value
        phone.show(width: 1210)
        try await phone.wait { await phone.requests().count == 1 }
        try await phone.wait { await phone.keys().last == .key(scancode: 0, isDown: false, modifiers: []) }

        let request = try #require(phone.store.displayFocusState.pendingRequestID)
        try await enqueueSurfaceAndKeyframe(
            on: phone.transport, info: phone.vetroDisplay, revision: 2, requestID: request
        )
        try await phone.wait { phone.store.readyInputSurfaceRevision == 2 }
        await phone.store.enqueuePhysicalKeyDown(hidUsageCode: 5, modifiers: [])?.value
        try await phone.wait { await phone.keys().last == .key(scancode: 11, isDown: true, modifiers: []) }
        await phone.stop()
    }

    @Test("A Mac that cannot make the display turns the choice off [control:device-display-gone]")
    func missingDisplayTurnsTheChoiceOff() async throws {
        let phone = try await DisplayPhone.start(saved: DeviceDisplayChoice(isOn: true, textSize: .standard))
        phone.show(width: 1210)
        try await phone.wait { await phone.requests().count == 1 }
        try await phone.answer(with: phone.builtIn, revision: 2, rejection: .virtualDisplayUnavailable)
        #expect(phone.saved == DeviceDisplayChoice(isOn: false, textSize: .standard))

        phone.store.loadDeviceDisplayChoice(isPad: true)
        await phone.settle()
        #expect(await phone.requests().count == 1)
        await phone.stop()
    }

    @Test(
        "A refused text size goes back, and a second tap asks again [control:device-display-text-back]",
        arguments: [SurfaceRejectionReason.modeApplyRejected, .viewOnlyBlocked, .captureFailed]
    )
    func refusedTextSizeGoesBack(rejection: SurfaceRejectionReason) async throws {
        let phone = try await DisplayPhone.start()
        await phone.turnOn()
        try await phone.answer(with: phone.vetroDisplay, revision: 2)
        await phone.store.chooseMacTextSize(.moreSpace)
        try await phone.answer(with: phone.vetroDisplay, revision: 2, rejection: rejection)

        #expect(phone.store.deviceDisplay.choice.textSize == .standard)
        #expect(phone.saved == DeviceDisplayChoice(isOn: true, textSize: .standard))
        await phone.settle()
        #expect(await phone.requests().count == 2)
        #expect(phone.store.displayFocusState.surfaceNoticeBanner != nil)

        await phone.store.chooseMacTextSize(.moreSpace)
        #expect(await phone.requests().last == phone.request(width: 1210, size: .moreSpace))
        #expect(await phone.requests().count == 3)
        await phone.stop()
    }

    @Test("A text size chosen during a turn goes back to the size of the Mac [control:device-display-text-turn]")
    func textSizeDuringATurnGoesBack() async throws {
        let phone = try await DisplayPhone.start()
        await phone.turnOn()
        try await phone.answer(with: phone.vetroDisplay, revision: 2)
        phone.show(width: 1010)
        try await phone.wait { await phone.requests().count == 2 }
        await phone.store.chooseMacTextSize(.moreSpace)
        try await phone.answer(with: phone.vetroDisplay, revision: 3)
        try await phone.wait { await phone.requests().last == phone.request(width: 1010, size: .moreSpace) }

        try await phone.answer(with: phone.vetroDisplay, revision: 3, rejection: .modeApplyRejected)
        #expect(phone.saved == DeviceDisplayChoice(isOn: true, textSize: .standard))
        await phone.stop()
    }

    @Test("The switch shows the display that the Mac has [control:device-display-switch]")
    func switchShowsTheDisplayOfTheMac() async throws {
        let phone = try await DisplayPhone.start()
        #expect(!phone.store.isVetroDisplayOn)
        await phone.turnOn()
        #expect(phone.store.isVetroDisplayOn)
        try await phone.answer(with: phone.builtIn, revision: 2, rejection: .virtualDisplayUnavailable)
        #expect(!phone.store.isVetroDisplayOn)

        await phone.turnOn()
        try await phone.answer(with: phone.vetroDisplay, revision: 3)
        try await phone.receive(.displaysUpdated([phone.display(1), phone.display(77)]))
        await phone.store.selectDisplay(1)
        try await phone.answer(with: phone.builtIn, revision: 4)
        #expect(phone.store.isVetroDisplayOn)
        try await phone.receive(.displaysUpdated([phone.display(1)]))
        try await phone.wait { !phone.store.isVetroDisplayOn }
        await phone.stop()
    }
}

@MainActor
private struct DisplayPhone {
    let store: WorkspaceStore
    let transport: ScriptedDisplayFocusTransport
    let record: PairedHostRecord
    let defaults: UserDefaults
    let vetroDisplay: DisplaySurfaceInfo
    let builtIn: DisplaySurfaceInfo
    let settleTime: Duration

    static func start(
        saved: DeviceDisplayChoice? = nil,
        settleTime: Duration = .milliseconds(30)
    ) async throws -> Self {
        let defaults = try #require(UserDefaults(suiteName: "device-display-\(UUID().uuidString)"))
        let fixture = try await makeDisplayFocusClientFixture(
            productivityConfig: ClientProductivityConfiguration(
                toolbarDefaults: defaults,
                displaySettleTime: settleTime
            )
        )
        let phone = try Self(
            store: fixture.store,
            transport: fixture.transport,
            record: fixture.hostRecord,
            defaults: defaults,
            vetroDisplay: makeDisplayInfo(id: 77, isVirtual: true, aspect: .viewport, width: 1210, height: 834),
            builtIn: makeDisplayInfo(id: 1, width: 320, height: 180),
            settleTime: settleTime
        )
        await fixture.transport.answerWindows([11])
        if let saved {
            DeviceDisplayPreference.save(saved, hostKey: fixture.hostRecord.publicKeyHex, to: defaults)
        }
        phone.store.loadDeviceDisplayChoice(isPad: true)
        return phone
    }

    var saved: DeviceDisplayChoice? {
        DeviceDisplayPreference.load(hostKey: record.publicKeyHex, from: defaults)
    }

    func show(width: CGFloat) {
        store.displayFitChanged(to: DisplayFit(region: CGSize(width: width, height: 834), isPad: true))
    }

    func turnOn() async {
        show(width: 1210)
        await store.setVetroDisplay(isOn: true)
    }

    func request(width: CGFloat, size: MacTextSize = .standard) -> VirtualDisplayRequest? {
        DisplayFit(region: CGSize(width: width, height: 834), isPad: true).request(for: size)
    }

    func requests() async -> [VirtualDisplayRequest?] {
        await transport.displayRequests
    }

    func keys() async -> [InputEvent] {
        await transport.sentSurfaceInputs.map(\.event)
    }

    func answer(
        with info: DisplaySurfaceInfo,
        revision: UInt64,
        rejection: SurfaceRejectionReason? = nil
    ) async throws {
        let request = try #require(store.displayFocusState.pendingRequestID)
        try await transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
            info: info, surfaceRevision: revision, requestID: request, rejection: rejection
        ))
        try await wait { store.displayFocusState.pendingRequestID != request }
    }

    func receive(_ message: ControlMessage) async throws {
        try await transport.enqueueInbound(WireFrame(channel: .control, payload: message.encode()))
    }

    func display(_ id: UInt32) -> DisplayDescriptor {
        DisplayDescriptor(id: id, name: "Display \(id)", width: 1210, height: 834, scaleFactor: 2)
    }

    func settle() async {
        try? await Task.sleep(for: settleTime + .milliseconds(100))
    }

    func wait(_ condition: () async -> Bool) async throws {
        try await waitForClientCondition(condition: condition)
    }

    func stop() async {
        await store.disconnect(reason: "test complete")
    }
}
