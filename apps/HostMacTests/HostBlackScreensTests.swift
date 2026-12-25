import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("Black Screens on the Mac", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostBlackScreensTests {
    enum End: String, CaseIterable, Sendable {
        case lostConnection
        case removedDevice
        case anotherPhone
        case sleepOfTheMac
        case stopOfTheSharing
        case quit
        case viewOnly
        case missingPermission
        case stopAtTheMac
        case switchOnThePhone
    }

    @Test("Each end brings the picture back one time [control:host-black-ends]", arguments: End.allCases)
    func eachEndBringsThePictureBack(end: End) async throws {
        let sleep = ScriptedSystemSleep()
        let rig = try await BlackScreensRig.startBlack(sleepObserver: sleep)
        defer { rig.stop() }
        let controller = rig.harness.controller

        switch end {
        case .lostConnection: await rig.harness.client.close()
        case .removedDevice: try await controller.revokePeer(#require(controller.peerStore.loadPeers().first))
        case .anotherPhone: await controller.handleSessionEvent(.connected(silentSession(of: rig)))
        case .sleepOfTheMac: await sleep.macWillSleep()
        case .stopOfTheSharing: await controller.stopHosting()
        case .quit: await controller.shutdownForTermination()
        case .viewOnly: await controller.setViewOnly(true)
        case .missingPermission:
            rig.harness.accessibilityChecker.setTrusted(false)
            await controller.recheckPermissions()
        case .stopAtTheMac: await rig.harness.captureSource.simulateDisplayInactive(reason: .userStopped)
        case .switchOnThePhone: _ = try await rig.set(isOn: false)
        }

        try await waitUntilMain(timeout: .seconds(20)) { rig.hiddenProcess.processID == nil }
        #expect(rig.helper.log == ["start 0", "show", "end"])
        #expect(!rig.person.isWatching)
        #expect(controller.blackScreens?.isOn == false)
    }

    @Test("The screens turn black only after the picture leaves the helper out [control:host-black-order]")
    func pictureChangesBeforeTheScreens() async throws {
        let rig = try await BlackScreensRig.start { rig in await rig.harness.captureSource.holdNextUpdate() }
        defer { rig.stop() }
        await rig.harness.captureSource.awaitHeldUpdate()
        let logDuringTheChange = rig.helper.log
        let hidden = rig.hiddenProcess.processID
        await rig.harness.captureSource.releaseHeldUpdate()

        #expect(try await rig.nextMessage() == .state(isOn: true))
        #expect(logDuringTheChange == ["start 0"])
        #expect(rig.helper.log == ["start 0", "show"])
        #expect(await rig.harness.captureSource.hiddenAtUpdates == [hidden])
        #expect(hidden == rig.helper.lastHold?.processID)
        #expect(await rig.harness.captureSource.startCallCount() == 1)
    }

    @Test(
        "When a part refuses, the screens stay normal and the phone says so [control:host-black-refused]",
        arguments: ["picture", "helper", "byte", "watch"]
    )
    func refusalKeepsTheScreens(part: String) async throws {
        let rig = try await BlackScreensRig.start { rig in
            switch part {
            case "picture": await rig.harness.captureSource.refuseNextUpdate()
            case "helper": rig.helper.refuseNextStart()
            case "byte": rig.helper.refuseNextShow()
            default: rig.person.isRefusing = true
            }
        }
        defer { rig.stop() }

        guard case .refused(_, .screensStillShow) = try await rig.nextMessage() else {
            Issue.record("The phone got no refusal")
            return
        }
        let expected = switch part {
        case "helper": ["start 0"]
        case "byte": ["start 0", "show", "end"]
        default: ["start 0", "end"]
        }
        #expect(rig.helper.log == expected)
        try await waitUntilMain(timeout: .seconds(20)) { rig.hiddenProcess.processID == nil }
        #expect(!rig.person.isWatching)
        #expect(rig.harness.controller.activeSessionID != nil)
    }

    @Test("Each next picture leaves the helper out until it is gone [control:host-black-next-picture]")
    func nextPicturesLeaveTheHelperOut() async throws {
        let rig = try await BlackScreensRig.startBlack()
        defer { rig.stop() }
        let helper = try #require(rig.helper.lastHold?.processID)
        let request = try VirtualDisplayRequest(
            viewport: ViewportPixels(width: 1200, height: 2600),
            aspect: .viewport
        )
        _ = try await rig.harness.requestSurface { .selectDisplay(requestID: $0, displayID: 2) }
        _ = try await rig.harness.requestSurface { .configureVirtualDisplay(requestID: $0, request: request) }
        _ = try await rig.set(isOn: false)
        try await waitUntilMain(timeout: .seconds(20)) { rig.hiddenProcess.processID == nil }
        _ = try await rig.harness.requestSurface { .selectDisplay(requestID: $0, displayID: 1) }

        #expect(await rig.harness.captureSource.hiddenAtStarts == [nil, helper, helper, nil])
        #expect(rig.helper.log == ["start 0", "show", "leave out 777", "end"])
    }

    @Test("A new Session leaves its Vetro Display out from the start [control:host-black-vetro-display]")
    func startLeavesTheVetroDisplayOut() async throws {
        let rig = try await BlackScreensRig.start(startsBlack: false)
        defer { rig.stop() }
        let request = try VirtualDisplayRequest(
            viewport: ViewportPixels(width: 1200, height: 2600),
            aspect: .viewport
        )
        _ = try await rig.harness.requestSurface { .configureVirtualDisplay(requestID: $0, request: request) }

        #expect(try await rig.set(isOn: true).answer == .state(isOn: true))
        #expect(rig.helper.log == ["start 777", "show"])
    }

    @Test("A Vetro Display that comes during the start stays free until its end [control:host-black-new-display]")
    func helperFollowsTheVetroDisplay() async throws {
        let rig = try await BlackScreensRig.start(startsBlack: false)
        defer { rig.stop() }
        let request = try VirtualDisplayRequest(
            viewport: ViewportPixels(width: 1200, height: 2600),
            aspect: .viewport
        )
        await rig.helper.startGate.arm()
        try await rig.harness.send(.blackScreens(.set(requestID: UUID(), isOn: true)))
        await rig.helper.startGate.awaitEntered()
        _ = try await rig.harness.requestSurface { .configureVirtualDisplay(requestID: $0, request: request) }
        await rig.helper.startGate.release()

        #expect(try await rig.nextMessage() == .state(isOn: true))
        #expect(rig.helper.log == ["start 0", "leave out 777", "show"])

        _ = try await rig.harness.requestSurface { .configureVirtualDisplay(requestID: $0, request: nil) }
        await rig.harness.controller.handleSystemDisplaysReconfigured()
        #expect(rig.helper.log == ["start 0", "leave out 777", "show", "leave out 0"])
    }

    @Test("A picture that cannot find the helper shows the Mac again [control:host-black-lost-helper]")
    func pictureWithNoHelperStartsAgain() async throws {
        let rig = try await BlackScreensRig.startBlack()
        defer { rig.stop() }
        await rig.harness.captureSource.loseTheHelper()

        let outcome = try await rig.harness.requestSurface { .selectDisplay(requestID: $0, displayID: 2) }

        #expect(outcome.rejection == nil && outcome.surfaceRevision > 0)
        #expect(rig.helper.log == ["start 0", "show", "end"])
        #expect(await rig.harness.captureSource.hiddenAtStarts.last == .some(nil))
    }

    @Test("A picture that ends the start of Black Screens gives the phone a reason [control:host-black-lost-start]")
    func pictureWithNoHelperEndsTheStart() async throws {
        let rig = try await BlackScreensRig.start(startsBlack: false)
        defer { rig.stop() }
        let source = rig.harness.captureSource
        await source.loseTheHelper()
        await source.holdNextUpdate()
        try await rig.harness.send(.blackScreens(.set(requestID: UUID(), isOn: true)))
        await source.awaitHeldUpdate()

        try await rig.harness.send(.selectDisplay(requestID: UUID(), displayID: 2))
        while true {
            if case .refused(_, .screensStillShow) = try await rig.nextMessage() {
                break
            }
        }
        await source.releaseHeldUpdate()

        try await waitUntilMain(timeout: .seconds(20)) { await source.startCallCount() == 2 }
        #expect(await source.hiddenAtStarts == [nil, nil])
        #expect(rig.helper.log.last == "end")
        #expect(rig.harness.controller.blackScreens?.isOn == false)
    }

    @Test("The picture leaves the helper out until macOS reports its end [control:host-black-slow-end]")
    func slowHelperStaysOutOfThePicture() async throws {
        let rig = try await BlackScreensRig.start { rig in rig.helper.endSlowly() }
        defer { rig.stop() }
        #expect(try await rig.nextMessage() == .state(isOn: true))
        let helper = try #require(rig.helper.lastHold?.processID)

        #expect(try await rig.set(isOn: false).answer == .state(isOn: false))
        _ = try await rig.harness.requestSurface { .selectDisplay(requestID: $0, displayID: 2) }
        #expect(await rig.harness.captureSource.hiddenAtStarts == [nil, helper])
        rig.helper.lastHold?.crash()

        try await waitUntilMain(timeout: .seconds(20)) { rig.hiddenProcess.processID == nil }
    }

    private func silentSession(of rig: BlackScreensRig) -> AuthenticatedPeerSession {
        AuthenticatedPeerSession(
            sessionID: UUID(),
            peerID: "owner",
            peerPublicKey: rig.harness.clientKey.publicKey,
            shortAuthenticationString: "123-456",
            wasNewlyPaired: false,
            sessionState: SessionStateMachine(),
            transportKind: .localNetwork
        )
    }
}
