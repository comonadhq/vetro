import CoreGraphics
import UIKit
import Vision
import XCTest

@MainActor
final class PrivacySnapshotUITests: XCTestCase {
    private static let cardIdentifierPrefix = "card:uk.co.comonad.vetro.client:"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:app-switcher-no-mac]
    func testTheAppSwitcherShowsNoMacWithAppLockOnAndOff() throws {
        try requirePhone()
        let app = launchWithAPicture()
        try checkTheAppSwitcherHidesTheMac(in: app, "App Lock is on")

        app.activate()
        let unlock = app.buttons["Unlock with Face ID"]
        XCTAssertTrue(unlock.appears())
        XCTAssertTrue(app.staticTexts["Vetro Locked"].exists)
        let controls = ["workspace.videoSurface", "workspace.trackpadSurface", "workspace.toolButton"]
        for control in controls {
            XCTAssertFalse(app.descendants(matching: .any)[control].exists, "\(control) shows behind App Lock")
        }
        unlock.tap()
        waitForThePicture(in: app)
        for control in controls {
            XCTAssertTrue(app.descendants(matching: .any)[control].firstMatch.appears(), "no \(control)")
        }

        changeTheApp("lock-off")
        let open = try pictureInTheAppSwitcher(of: app)
        XCTAssertGreaterThanOrEqual(countRedSentinelSamples(in: open), 8, "The test does not see a picture")
        XCTAssertTrue(try readsThePIN(in: open), "The test does not read a picture")
        app.activate()
        waitForThePicture(in: app)

        changeTheApp("paired-mac")
        try checkTheAppSwitcherHidesTheMac(in: app, "App Lock is off")
        app.activate()
        waitForThePicture(in: app)
        XCTAssertFalse(app.staticTexts["Vetro Locked"].exists)
    }

    // [control:client-applock-cold-launch-voiceover]
    func testColdLaunchPersistedLockStartsLockedAndHidesLobbyFromVoiceOver() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-cold-launch-locked"]
        app.launch()

        let lockedTitle = app.staticTexts["Vetro Locked"]
        let unlockButton = app.buttons["Unlock with Face ID"]
        XCTAssertTrue(lockedTitle.appears())
        XCTAssertTrue(unlockButton.exists)
        let macs = app.buttons.matching(identifier: "lobby.mac")
        XCTAssertEqual(macs.count, 0)
        XCTAssertFalse(app.staticTexts["Secret banner error"].exists)
        XCTAssertFalse(app.buttons["lobby.settingsButton"].exists)
        XCTAssertFalse(app.buttons["lobby.addMacButton"].exists)
        try performStrictAudit(on: app, screen: "the lock of a cold launch")

        unlockButton.tap()
        XCTAssertTrue(macs.firstMatch.appears())
        XCTAssertTrue(macs.firstMatch.label.hasPrefix("Secret Studio Mac"))
        XCTAssertTrue(app.staticTexts["Secret banner error"].exists)
        XCTAssertTrue(app.buttons["lobby.settingsButton"].exists)
        XCTAssertTrue(app.buttons["lobby.addMacButton"].exists)
        XCTAssertFalse(lockedTitle.exists)
    }

    private func changeTheApp(_ name: String) {
        let done = XCTDarwinNotificationExpectation(notificationName: "uk.co.comonad.vetro.ui-test-\(name).done")
        postNotice(name)
        wait(for: [done], timeout: 10)
    }

    private func launchWithAPicture() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-privacy-snapshot"]
        app.launch()
        waitForThePicture(in: app)
        return app
    }

    private func waitForThePicture(in app: XCUIApplication) {
        XCTAssertTrue(app.otherElements["vetro.privacySnapshotSentinel"].appears())
        XCTAssertTrue(holds { countRedSentinelSamples(in: XCUIScreen.main.screenshot().image) >= 8 })
    }

    private func checkTheAppSwitcherHidesTheMac(in app: XCUIApplication, _ state: String) throws {
        let card = try pictureInTheAppSwitcher(of: app)
        XCTAssertEqual(countRedSentinelSamples(in: card), 0, "The app switcher shows the picture of the Mac. \(state)")
        XCTAssertFalse(try readsThePIN(in: card), "The app switcher shows the PIN. \(state)")
    }

    private func pictureInTheAppSwitcher(of app: XCUIApplication) throws -> UIImage {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(holds { [.runningBackground, .runningBackgroundSuspended].contains(app.state) })
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let predicate = NSPredicate(format: "identifier BEGINSWITH %@", Self.cardIdentifierPrefix)
        let card = springboard.descendants(matching: .other).matching(predicate).firstMatch
        let start = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99))
        let middle = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        for velocity in [XCUIGestureVelocity(600), .slow, .slow] {
            start.press(forDuration: 0.05, thenDragTo: middle, withVelocity: velocity, thenHoldForDuration: 0.6)
            if holds(within: 3, { card.exists && card.frame.height > 100 }) {
                return card.screenshot().image
            }
        }
        XCTFail("No \(Self.cardIdentifierPrefix) card in the app switcher:\n\(springboard.debugDescription)")
        throw NSError(domain: "PrivacySnapshotUITests", code: 1)
    }

    private func readsThePIN(in image: UIImage) throws -> Bool {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: XCTUnwrap(image.cgImage)).perform([request])
        let digits = (request.results ?? []).flatMap { $0.topCandidates(3) }.map { $0.string.filter(\.isNumber) }
        return digits.contains { $0.contains("48") || $0.contains("821") }
    }

    private struct SamplePixel {
        let red: UInt8
        let green: UInt8
        let blue: UInt8
    }

    private func countRedSentinelSamples(in image: UIImage) -> Int {
        var redCount = 0
        for row in 1 ... 4 {
            for col in 1 ... 4 {
                let nx = CGFloat(col) / 5.0
                let ny = CGFloat(row) / 5.0
                if let pixel = samplePixel(in: image, normalizedX: nx, normalizedY: ny),
                   pixel.red > 200,
                   pixel.green < 60,
                   pixel.blue < 60 {
                    redCount += 1
                }
            }
        }
        return redCount
    }

    private func samplePixel(
        in image: UIImage,
        normalizedX: CGFloat,
        normalizedY: CGFloat
    ) -> SamplePixel? {
        guard let cgImage = image.cgImage else {
            return nil
        }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else {
            return nil
        }
        let x = min(width - 1, max(0, Int((CGFloat(width) * normalizedX).rounded(.down))))
        let y = min(height - 1, max(0, Int((CGFloat(height) * normalizedY).rounded(.down))))
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixel,
                  width: 1,
                  height: 1,
                  bitsPerComponent: 8,
                  bytesPerRow: 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return nil
        }
        context.draw(
            cgImage,
            in: CGRect(x: -x, y: -(height - 1 - y), width: width, height: height)
        )
        return SamplePixel(red: pixel[0], green: pixel[1], blue: pixel[2])
    }
}
