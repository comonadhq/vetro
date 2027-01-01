import CoreProtocol
import Foundation
import SwiftUI
import Synchronization
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("The cover hides what the Privacy setting says", .timeLimit(.minutes(1)))
struct PrivacyCoverTests {
    @Test("The cover follows the strength and the zoom [control:privacy-cover-cells]")
    func coverFollowsTheSetting() async throws {
        struct Setting {
            let strength: CoverStrength
            let zoom: CGFloat
            let columns: Int?
        }
        let settings = [
            Setting(strength: .soft, zoom: 1, columns: 24),
            Setting(strength: .soft, zoom: 3, columns: 8),
            Setting(strength: .soft, zoom: 8, columns: 8),
            Setting(strength: .strong, zoom: 1, columns: 8),
            Setting(strength: .plain, zoom: 1, columns: nil)
        ]
        try await withPrivacyWindow { window in
            try await waitForDrawing(of: window)
            for setting in settings {
                let store = try await privacyStore(with: privacyLock(isOn: false))
                store.privacy.cover = setting.strength
                store.cursorState.setZoomScale(setting.zoom)
                let cover = try cover(of: store, in: window)
                #expect(cover.frost?.cells.columns == setting.columns, "\(setting)")
                cover.removeFromSuperview()
            }
        }
    }

    @Test("Reduce Transparency and Increase Contrast give the plain page [control:privacy-cover-plain]")
    func accessibilityGivesThePlainPage() async throws {
        let covers = WindowPrivacyCoverCoordinator(hidesShapes: { true })
        try await withPrivacyWindow { window in
            covers.installCoversSynchronously(in: [window], cells: 24)
            let cover = try #require(window.subviews.last as? PrivacyCoverView)
            #expect(cover.frost == nil && covers.frost == nil)
        }
    }

    @Test("An open cover gets plain when Reduce Transparency goes on [control:privacy-cover-turns-plain]")
    func openCoverTurnsPlain() async throws {
        let isOn = Mutex(false)
        let covers = WindowPrivacyCoverCoordinator(hidesShapes: { isOn.withLock { $0 } })
        try await withPrivacyWindow { window in
            try await waitForDrawing(of: window)
            covers.installCoversSynchronously(in: [window], cells: 8)
            let cover = try #require(window.subviews.last as? PrivacyCoverView)
            try #require(cover.frost != nil && !cover.subviews.isEmpty)

            isOn.withLock { $0 = true }
            #expect(covers.frostOfTheScreen(cells: 8, picture: nil, in: [window]) == nil)
            NotificationCenter.default.post(
                name: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
                object: nil
            )
            try await waitForClientCondition(label: "the plain page") { cover.frost == nil && cover.subviews.isEmpty }
            #expect(covers.frost == nil && covers.hasInstalledCover)
        }
    }

    @Test("A held blur gets plain when an accessibility setting goes on [control:held-picture-turns-plain]")
    func heldBlurTurnsPlain() async throws {
        let orange = FrostCells(columns: 2, rows: 2, colors: Array(repeating: SIMD3(1, 0.5, 0), count: 4))
        let frost = try #require(PrivacyFrost(orange))
        let held = PrivacyFrostView(frost: frost)
        try await withPrivacyWindow { window in
            let blur = try await tint(of: held, in: window)
            let opaque = try await tint(of: held.environment(\._accessibilityReduceTransparency, true), in: window)
            let contrast = try await tint(of: held.environment(\._colorSchemeContrast, .increased), in: window)
            #expect(blur > 0.3 && opaque < 0.1 && contrast < 0.1, "\(blur), \(opaque), \(contrast)")
        }
    }

    @Test("A page that opens later stays below the cover [control:privacy-cover-above]")
    func laterPageStaysBelow() async throws {
        let store = try await privacyStore(with: privacyLock(isOn: false))
        store.privacy.cover = .plain
        try await withPrivacyWindow { window in
            try await waitForDrawing(of: window)
            _ = try cover(of: store, in: window)
            let page = UIViewController()
            page.view.backgroundColor = .red
            page.modalPresentationStyle = .fullScreen
            window.rootViewController?.present(page, animated: false)
            try await waitForClientCondition(label: "the page") { page.view.window != nil }
            let drawn = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let color = try color(inTheMiddleOf: #require(drawn.cgImage))
            #expect(color.y > 0.5 || color.x < 0.5, "The page shows above the cover: \(color)")
        }
    }

    @Test("A check of a locked Vetro uses the same blur again [control:privacy-cover-kept]")
    func lockedVetroKeepsItsBlur() async throws {
        let store = try await privacyStore(with: privacyLock())
        #expect(await store.unlockWithFaceID())
        try await withPrivacyWindow { window in
            window.rootViewController?.view.backgroundColor = .orange
            try await waitForDrawing(of: window)
            _ = store.applyScenePhaseChangeSynchronously(.background, targetWindows: [window])
            let first = try #require(store.privacyCoverCoordinator.frost)
            _ = store.applyScenePhaseChangeSynchronously(.active, targetWindows: [window])
            store.privacyCoverCoordinator.removeCovers()
            window.rootViewController?.view.backgroundColor = .blue
            try await Task.sleep(for: .milliseconds(40))
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
            #expect(store.faceIDLockController.isLocked)
            #expect(store.privacyCoverCoordinator.frost == first)
        }
    }

    @Test("A cover gives its blur back to the lock page [control:privacy-cover-reused]")
    func usedCoverGivesItsBlurBack() async throws {
        let covers = WindowPrivacyCoverCoordinator(hidesShapes: { false })
        try await withPrivacyWindow { window in
            try await waitForDrawing(of: window)
            covers.installCoversSynchronously(in: [window], cells: 8)
            let first = try #require(covers.frost)
            covers.forgetFrost()
            covers.installCoversSynchronously(in: [window], cells: 8)
            #expect(covers.frost == first)
        }
    }

    @Test("A saved cover comes back at the next start [control:privacy-cover-saved]", arguments: CoverStrength.allCases)
    func savedCoverComesBack(strength: CoverStrength) async throws {
        let name = "uk.co.comonad.vetro.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = try await privacyStore(with: privacyLock(isOn: false), defaults: defaults)
        var next = store.privacyChoice
        next.cover = strength
        #expect(await store.setPrivacy(next))
        let restarted = try await privacyStore(with: privacyLock(isOn: false), defaults: defaults)
        #expect(restarted.privacyChoice.cover == strength)
    }

    @Test("The blur waits for the first picture, but not longer than its limit [control:privacy-cover-waits]")
    func blurWaitsForThePicture() async throws {
        let phone = try await makeDisplayFocusClientFixture(lock: privacyLock(isOn: false))
        let store = phone.store
        try await waitForClientCondition(label: "the first picture") { store.readyInputSurfaceRevision != nil }
        #expect(!store.videoRenderer.isWaitingForPicture)
        store.videoRenderer.blankForPrivacy()
        #expect(store.videoRenderer.isWaitingForPicture)
        #expect(PrivacyRuntime.longestPictureWait == .milliseconds(900))
        let start = ContinuousClock.now
        await store.waitForPicture(longest: .milliseconds(60))
        let waited = start.duration(to: .now)
        #expect(waited >= .milliseconds(60) && waited < .seconds(3))
        await store.disconnect(reason: "test complete")
        #expect(!store.connectionState.isConnected)
        let second = ContinuousClock.now
        await store.waitForPicture(longest: .seconds(5))
        #expect(second.duration(to: .now) < .seconds(4))
    }

    @Test("Customize stays open after a search showed App Lock [control:privacy-customize-open]")
    func customizeStaysOpen() async throws {
        let store = try await privacyStore(with: privacyLock(isOn: false))
        store.shownFunction = .appLock
        let size = CGSize(width: 402, height: 1400)
        let start = ContinuousClock.now
        let lines = try await recognizeRenderedLines(
            in: PrivacySettingsView(store: store),
            size: size,
            style: .light,
            waitUntil: {
                if start.duration(to: .now) > .milliseconds(50) { store.shownFunction = nil }
                return start.duration(to: .now) > .milliseconds(200)
            }
        )
        #expect(store.shownFunction == nil)
        #expect(lines.contains { $0.text.contains("Soft Blur") })
    }

    private func waitForDrawing(of window: UIWindow) async throws {
        try await waitForClientCondition(label: "the first drawing") {
            PrivacyFrostSampler.frost(of: window, cells: 1, picture: nil) != nil
        }
    }

    private func cover(of store: WorkspaceStore, in window: UIWindow) throws -> PrivacyCoverView {
        _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [window])
        return try #require(window.subviews.last as? PrivacyCoverView)
    }

    private func tint(of page: some View, in window: UIWindow) async throws -> Float {
        window.rootViewController = UIHostingController(rootView: page)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(30))
        let drawn = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let middle = try color(inTheMiddleOf: #require(drawn.cgImage))
        return middle.max() - middle.min()
    }

    private func color(inTheMiddleOf image: CGImage) throws -> SIMD3<Float> {
        var bytes = [UInt8](repeating: 0, count: 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: &bytes,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        var place = CGRect(origin: .zero, size: CGSize(width: image.width, height: image.height))
        place.origin = CGPoint(x: -place.midX, y: -place.midY)
        context.draw(image, in: place)
        return SIMD3(Float(bytes[0]), Float(bytes[1]), Float(bytes[2])) / 255
    }
}
