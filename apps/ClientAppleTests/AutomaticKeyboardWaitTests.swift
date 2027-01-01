import CoreProtocol
import NetworkAdapters
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("Automatic Keyboard Waits", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct AutomaticKeyboardWaitTests {
    private final class Screen {
        var sawDictation = false
    }

    private struct ObservedScreen: View {
        let store: WorkspaceStore
        let onDictation: (Bool) -> Void

        var body: some View {
            WorkspaceRootView(store: store, observesHardwareInput: false)
                .onChange(of: store.isDictationInUse, initial: true) { onDictation($1) }
        }
    }

    private let screen = Screen()

    @Test(
        "The keyboard stays as it is during dictation, and then it follows the field [control:auto-keyboard-dictation]",
        arguments: [true, false], [ClientDictationState.idle, .failed(.analyzerFailed(""))]
    )
    func keyboardWaitsForDictation(isOpen: Bool, end: ClientDictationState) async throws {
        try await withPhone { phone in
            let store = phone.store
            if isOpen {
                try await openKeyboard(on: phone)
            }
            #expect(!screen.sawDictation)
            store.productivity.dictationState = .listening(volatileText: "")
            try await phone.wait("the dictation on the screen") { screen.sawDictation }
            try await report(isOpen ? nil : 1, to: phone)
            #expect(store.screenSetup.isKeyboardShown == isOpen)

            store.productivity.dictationState = end
            try await phone.wait("the keyboard after dictation") { store.screenSetup.isKeyboardShown != isOpen }
        }
    }

    @Test("A change of the dictation language does not open the keyboard [control:auto-keyboard-language-change]")
    func keyboardWaitsForTheOtherLanguage() async throws {
        try await withPhone { phone in
            let store = phone.store
            store.productivity.dictationState = .listening(volatileText: "")
            try await report(1, to: phone)
            store.productivity.dictationRestart = Task {}
            store.productivity.dictationState = .idle
            store.settleWaitingKeyboard()
            await store.keyboardFollow.settling?.value
            #expect(!store.screenSetup.isKeyboardShown)

            store.productivity.dictationRestart = nil
            try await phone.wait("the keyboard after dictation") { store.screenSetup.isKeyboardShown }
        }
    }

    @Test("A field that comes before its picture opens the keyboard later [control:auto-keyboard-late-picture]")
    func keyboardWaitsForThePicture() async throws {
        try await withPhone { phone in
            let transport = try #require(phone.shelf.last)
            let display = try makeDisplayInfo(id: 1, width: 640, height: 360)
            try await transport.enqueueInbound(
                TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(info: display, surfaceRevision: 2)
            )
            try await report(1, to: phone)
            #expect(phone.store.readyInputSurfaceRevision == nil)
            #expect(!phone.store.screenSetup.isKeyboardShown)

            try await transport.enqueueInbound(
                TestVideoEncoderHelper.makeVideoWireFrame(surfaceRevision: 2, sequence: 1)
            )
            try await phone.wait("the keyboard") { phone.store.screenSetup.isKeyboardShown }
        }
    }

    @Test("A field that comes during a display request opens the keyboard later [control:auto-keyboard-late-answer]")
    func keyboardWaitsForTheAnswer() async throws {
        try await withPhone { phone in
            let transport = try #require(phone.shelf.last)
            await phone.store.selectDisplay(1)
            let requestID = try #require(phone.store.displayFocusState.pendingRequestID)
            try await transport.enqueueInbound(
                TestVideoEncoderHelper.makeVideoWireFrame(surfaceRevision: 2, sequence: 1)
            )
            try await report(1, to: phone)
            #expect(phone.store.videoRenderer.presentedSurfaceRevision == 2)
            #expect(phone.store.readyInputSurfaceRevision == nil)
            #expect(!phone.store.screenSetup.isKeyboardShown)

            try await transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
                info: makeDisplayInfo(id: 1, width: 320, height: 180),
                surfaceRevision: 2,
                requestID: requestID
            ))
            try await phone.wait("the keyboard") { phone.store.screenSetup.isKeyboardShown }
        }
    }

    enum Reconnect: CaseIterable {
        case pictureFirst
        case reportFirst
        case twoDrops
    }

    @Test(
        "An automatic reconnect brings back a keyboard that opened by itself [control:auto-keyboard-reconnect]",
        arguments: Reconnect.allCases
    )
    func reconnectBringsTheKeyboardBack(order: Reconnect) async throws {
        try await withPhone { phone in
            let store = phone.store
            try await openKeyboard(on: phone)
            if order == .twoDrops {
                try await reconnect(phone, hasPicture: false)
                try await report(1, to: phone)
            }
            try await reconnect(phone, hasPicture: order == .pictureFirst)
            try await report(1, to: phone)
            if order != .pictureFirst {
                #expect(!store.screenSetup.isKeyboardShown)
                try await #require(phone.shelf.last).enqueueInbound(
                    TestVideoEncoderHelper.makeInitialSurfaceFrames(display: Self.display, surfaceRevision: 2)
                )
            }
            try await phone.wait("the keyboard after the reconnect") { store.screenSetup.isKeyboardShown }

            try await report(nil, to: phone)
            try await phone.wait("the closed keyboard") { !store.screenSetup.isKeyboardShown }
        }
    }

    @Test("A field that waits for its keyboard keeps it through a reconnect [control:auto-keyboard-reconnect-waiting]")
    func reconnectKeepsAWaitingField() async throws {
        try await withPhone { phone in
            let store = phone.store
            store.productivity.dictationState = .listening(volatileText: "")
            try await report(1, to: phone)
            #expect(!store.screenSetup.isKeyboardShown)
            try await reconnect(phone, hasPicture: true)
            try await report(1, to: phone)
            try await phone.wait("the keyboard after the reconnect") { store.screenSetup.isKeyboardShown }
        }
    }

    @Test("A field that is gone after the reconnect opens no keyboard [control:auto-keyboard-reconnect-no-field]")
    func reconnectWithNoFieldOpensNothing() async throws {
        try await withPhone { phone in
            try await openKeyboard(on: phone)
            try await reconnect(phone, hasPicture: true)
            try await report(nil, to: phone)
            #expect(!phone.store.screenSetup.isKeyboardShown)
        }
    }

    @Test("The keyboard that the phone opened on one Mac changes no other Mac [control:return-own-keyboard]")
    func otherMacKeepsItsOwnKeyboard() async throws {
        try await withPhone { phone in
            let store = phone.store
            let own = ScreenSetup(model: .pointer, view: .split, isKeyboardShown: true)
            ScreenSetupPreference.save(own, hostKey: phone.laptop.publicKeyHex, to: phone.defaults)
            try await openKeyboard(on: phone)
            await store.disconnect(reason: "the person ends the Session")

            store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied)
            store.beginAutomaticFailover(for: phone.laptop)
            await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .wifi))
            try await phone.wait("the other Mac") { store.isInSession(with: phone.laptop) && store.canUseOnScreenKeys }
            try await report(nil, to: phone)
            #expect(store.screenSetup == own)
        }
    }

    @Test("A new connection by hand starts with a closed keyboard [control:auto-keyboard-new-connection]")
    func connectionByHandStartsClosed() async throws {
        try await withPhone { phone in
            try await openKeyboard(on: phone)
            await phone.store.disconnect(reason: "the person ends the Session")
            try await phone.store.connect(to: phone.studio)
            try await phone.wait("the new Session") { phone.store.canUseOnScreenKeys }
            try await report(1, to: phone)
            #expect(!phone.store.screenSetup.isKeyboardShown)
        }
    }

    private static let display = DisplayDescriptor(id: 1, name: "Built-in", width: 320, height: 180, scaleFactor: 2)

    private func reconnect(_ phone: SessionPhone, hasPicture: Bool) async throws {
        let store = phone.store
        let count = phone.shelf.count
        let frames = try TestVideoEncoderHelper.makeWelcomeAndInitialSurfaceFrames(
            hostName: "Mac",
            display: Self.display
        )
        phone.shelf.answerNext(with: hasPicture ? frames : Array(frames.prefix(1)))
        await phone.shelf.last?.simulateDrop()
        try await phone.wait("the reconnect") {
            phone.shelf.count == count + 1
                && store.connectionState.isConnected
                && store.canUseOnScreenKeys == hasPicture
        }
        store.settleKeyboard()
        await store.keyboardFollow.settling?.value
        #expect(!store.screenSetup.isKeyboardShown)
    }

    private func openKeyboard(on phone: SessionPhone) async throws {
        try await report(1, to: phone)
        try await phone.wait("the keyboard") { phone.store.screenSetup.isKeyboardShown }
    }

    private func report(_ field: UInt32?, to phone: SessionPhone) async throws {
        try await phone.receive(.textFocus(field.map { TextFocus(field: $0, isOneLine: true, cursor: nil) }))
        try await phone.wait("the report") {
            phone.store.keyboardFollow.hasFirstReport && phone.store.textFocus?.field == field
        }
        await phone.store.keyboardFollow.settling?.value
    }

    private func withPhone(_ body: @MainActor (SessionPhone) async throws -> Void) async throws {
        let phone = try await SessionPhone.start(reconnects: true)
        let store = phone.store
        ScreenSetupPreference.save(
            ScreenSetup(model: .touch, view: .full, isKeyboardShown: false),
            hostKey: phone.studio.publicKeyHex,
            to: phone.defaults
        )
        store.keyboardFollow.delays = KeyboardFollowRuntime.Delays(
            close: .milliseconds(10),
            afterLift: .milliseconds(10),
            secondTap: .milliseconds(10)
        )
        store.touchAndToolbar.hasEndedPractice = true
        try await store.connect(to: phone.studio)
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
            window.rootViewController = UIHostingController(
                rootView: ObservedScreen(store: store) { screen.sawDictation = $0 }
            )
            window.makeKeyAndVisible()
            try await phone.wait("the first layout") {
                store.deviceDisplay.fit != nil && store.canUseOnScreenKeys
            }
            try await report(nil, to: phone)
            try await body(phone)
        }
        await phone.stop()
    }
}
