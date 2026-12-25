import CoreProtocol
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("Automatic Keyboard Waits", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct AutomaticKeyboardWaitTests {
    private final class Screen {
        var frames = WorkspaceMeasuredFrames()
    }

    private let screen = Screen()

    @Test(
        "The keyboard stays as it is during dictation, and then it follows the field [control:auto-keyboard-dictation]",
        arguments: [true, false], [ClientDictationState.idle, .failed("Dictation stopped.")]
    )
    func keyboardWaitsForDictation(isOpen: Bool, end: ClientDictationState) async throws {
        try await withPhone { phone in
            let store = phone.store
            if isOpen {
                try await openKeyboard(on: phone)
            }
            #expect(screen.frames.statusBannerFrame.isEmpty)
            store.productivity.dictationState = .listening(volatileText: "")
            try await phone.wait("the dictation banner") { !screen.frames.statusBannerFrame.isEmpty }
            try await report(isOpen ? nil : 1, to: phone)
            #expect(store.screenSetup.isKeyboardShown == isOpen)

            store.productivity.dictationState = end
            try await phone.wait("the keyboard after dictation") { store.screenSetup.isKeyboardShown != isOpen }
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
        let phone = try await SessionPhone.start()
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
                rootView: WorkspaceRootView(
                    store: store,
                    observesHardwareInput: false,
                    onMeasuredFramesChange: { screen.frames = $0 }
                )
            )
            window.makeKeyAndVisible()
            try await phone.wait("the first layout") {
                store.deviceDisplay.fit != nil && store.readyInputSurfaceRevision != nil
            }
            try await report(nil, to: phone)
            try await body(phone)
        }
        await phone.stop()
    }
}
