import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@MainActor
extension PictureLiftTests {
    @Test("A lower text cursor in the same field moves the picture again [control:picture-lift-text-cursor]")
    func lowerTextCursorMovesThePicture() async throws {
        try await withTextField { store in
            try report(cursorAt: 0.6, on: store)
            store.noteTyping()
            try await mount(store, band: Self.band) { region in
                #expect(await textCursor(0.6, settlesAt: 149, in: region))
                try report(cursorAt: 0.9, on: store)
                #expect(await textCursor(0.9, settlesAt: 149, in: region))

                store.pictureTouched()
                store.pictureTouchEnded()
                await store.screenState.pictureReturn?.value
                #expect(store.screenState.typingView == .touchedAfterTyping)
                try report(cursorAt: 0.95, on: store)
                #expect(await textCursor(0.9, settlesAt: 149, in: region))
                store.noteTyping()
                #expect(await textCursor(0.95, settlesAt: 149, in: region))
            }
        }
    }

    @Test("An enlarged picture in Split goes to the next text cursor [control:picture-zoom-text-cursor]")
    func enlargedPictureGoesToTheTextCursor() async throws {
        try await withTextField { store in
            store.cursorState.setZoomScale(3, centeredAt: .zero)
            try report(cursorAt: 0.2, on: store)
            store.noteTyping()
            try await mount(store, band: nil) { region in
                try report(cursorAt: 0.9, on: store)
                try await waitForClientCondition(label: "the enlarged part") {
                    region.window.layoutIfNeeded()
                    return store.cursorState.viewportOffset.y > 0.5
                }
                #expect(store.cursorState.viewportOffset.y + 1.0 / 3 >= 0.9)
            }
        }
    }

    private func textCursor(_ place: CGFloat, settlesAt y: CGFloat, in region: Region) async -> Bool {
        let store = region.store
        func shownY() -> CGFloat {
            let picture = store.cursorState.shownPictureRect(
                videoSize: store.videoRenderer.videoSize,
                in: Self.screen
            )
            return (picture.minY + place * picture.height).rounded()
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while shownY() != y || store.screenState.pictureTarget != nil, ContinuousClock.now < deadline {
            region.window.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(10))
        }
        return shownY() == y
    }

    private func report(cursorAt y: Float, on store: WorkspaceStore) throws {
        let revision = try #require(store.readyInputSurfaceRevision)
        let place = try TextCursorPlace(surfaceRevision: revision, left: 0.3, top: y - 0.05, right: 0.3, bottom: y)
        store.handleIncomingTextFocus(TextFocus(field: 1, isOneLine: false, cursor: place))
    }

    private func withTextField(_ body: @MainActor (WorkspaceStore) async throws -> Void) async throws {
        let suite = "vetro.test.picture-text-cursor.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = try await KeyboardToolbarTests().makeConnectedToolbarStore(defaults: defaults).store
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: true, keyboard: .phone))
        store.screenState.pictureMotionSeconds = Self.shortMotionSeconds
        store.screenState.pictureReturnDelay = .milliseconds(10)
        try await body(store)
        await store.disconnect(reason: "test complete")
    }
}
