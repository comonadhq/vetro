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

    func testBackgroundTransitionCoversAppSwitcherSnapshotAndLocksOnReturn() throws {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

        let unprotectedApp = XCUIApplication()
        unprotectedApp.launchArguments = [
            "--vetro-ui-test-privacy-snapshot",
            "--vetro-ui-test-lock-disabled"
        ]
        unprotectedApp.launch()
        XCTAssertTrue(unprotectedApp.otherElements["vetro.privacySnapshotSentinel"].waitForExistence(timeout: 10))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(waitForBackground(unprotectedApp))
        let unprotectedCard = try openAppSwitcherAndLocateVetroCard(in: springboard)
        let unprotectedRedSamples = countRedSentinelSamples(in: unprotectedCard.screenshot().image)
        XCTAssertGreaterThanOrEqual(
            unprotectedRedSamples,
            8,
            "Positive control expected red sentinel pixels in App Switcher snapshot with no paired Mac and no lock"
        )
        XCTAssertTrue(try readsThePIN(in: unprotectedCard.screenshot().image))
        unprotectedApp.terminate()

        let protectedApp = XCUIApplication()
        protectedApp.launchArguments = ["--vetro-ui-test-privacy-snapshot"]
        protectedApp.launch()

        let sentinel = protectedApp.otherElements["vetro.privacySnapshotSentinel"]
        XCTAssertTrue(sentinel.waitForExistence(timeout: 10))

        let foregroundCenter = try XCTUnwrap(
            samplePixel(in: XCUIScreen.main.screenshot().image, normalizedX: 0.5, normalizedY: 0.5)
        )
        XCTAssertGreaterThan(foregroundCenter.red, 220)
        XCTAssertLessThan(foregroundCenter.green, 30)
        XCTAssertLessThan(foregroundCenter.blue, 30)

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(waitForBackground(protectedApp))

        let protectedCard = try openAppSwitcherAndLocateVetroCard(in: springboard)
        let protectedRedSamples = countRedSentinelSamples(in: protectedCard.screenshot().image)
        XCTAssertEqual(
            protectedRedSamples,
            0,
            "Protected App Switcher snapshot leaked \(protectedRedSamples) red sentinel pixels"
        )
        XCTAssertFalse(try readsThePIN(in: protectedCard.screenshot().image))

        protectedApp.activate()
        let unlockButton = protectedApp.buttons["Unlock with Face ID"]
        XCTAssertTrue(unlockButton.waitForExistence(timeout: 10))
        XCTAssertTrue(protectedApp.staticTexts["Vetro Locked"].exists)
        XCTAssertFalse(protectedApp.otherElements["workspace.videoSurface"].exists)
        XCTAssertFalse(protectedApp.otherElements["workspace.trackpadSurface"].exists)
        XCTAssertFalse(protectedApp.buttons["workspace.toolButton"].exists)
        unlockButton.tap()
        XCTAssertTrue(sentinel.waitForExistence(timeout: 10))
        XCTAssertTrue(protectedApp.otherElements["workspace.videoSurface"].waitForExistence(timeout: 10))
        XCTAssertTrue(protectedApp.otherElements["workspace.trackpadSurface"].exists)
        XCTAssertTrue(protectedApp.buttons["workspace.toolButton"].exists)
    }

    // [control:app-switcher-no-mac]
    func testAppSwitcherShowsNoMacWithAppLockOff() throws {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let app = XCUIApplication()
        app.launchArguments = [
            "--vetro-ui-test-privacy-snapshot",
            "--vetro-ui-test-lock-disabled",
            "--vetro-ui-test-paired-mac"
        ]
        app.launch()
        let picture = app.otherElements["vetro.privacySnapshotSentinel"]
        XCTAssertTrue(picture.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(countRedSentinelSamples(in: XCUIScreen.main.screenshot().image), 8)

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(waitForBackground(app))
        let card = try openAppSwitcherAndLocateVetroCard(in: springboard)
        XCTAssertEqual(countRedSentinelSamples(in: card.screenshot().image), 0)
        XCTAssertFalse(try readsThePIN(in: card.screenshot().image))

        app.activate()
        XCTAssertTrue(picture.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Vetro Locked"].exists)
        XCTAssertGreaterThanOrEqual(countRedSentinelSamples(in: XCUIScreen.main.screenshot().image), 8)
    }

    // [control:client-applock-cold-launch-voiceover]
    func testColdLaunchPersistedLockStartsLockedAndHidesLobbyFromVoiceOver() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-cold-launch-locked"]
        app.launch()

        let lockedTitle = app.staticTexts["Vetro Locked"]
        let unlockButton = app.buttons["Unlock with Face ID"]
        XCTAssertTrue(lockedTitle.waitForExistence(timeout: 10))
        XCTAssertTrue(unlockButton.exists)
        let macs = app.buttons.matching(identifier: "lobby.mac")
        XCTAssertEqual(macs.count, 0)
        XCTAssertFalse(app.staticTexts["Secret banner error"].exists)
        XCTAssertFalse(app.buttons["lobby.settingsButton"].exists)
        XCTAssertFalse(app.buttons["lobby.addMacButton"].exists)

        var auditIssues: [String] = []
        let auditTypes: XCUIAccessibilityAuditType = [
            .sufficientElementDescription,
            .trait,
            .hitRegion,
            .elementDetection
        ]
        try app.performAccessibilityAudit(for: auditTypes) { issue in
            let element = issue.element?.debugDescription.prefix(200) ?? "no element"
            auditIssues.append("\(issue.auditType.rawValue): \(issue.compactDescription) \(element)")
            return true
        }
        XCTAssertTrue(
            auditIssues.isEmpty,
            "Cold-launch lock overlay failed accessibility audit:\n" + auditIssues.joined(separator: "\n")
        )

        unlockButton.tap()
        XCTAssertTrue(macs.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(macs.firstMatch.label.hasPrefix("Secret Studio Mac"))
        XCTAssertTrue(app.staticTexts["Secret banner error"].exists)
        XCTAssertTrue(app.buttons["lobby.settingsButton"].exists)
        XCTAssertTrue(app.buttons["lobby.addMacButton"].exists)
        XCTAssertFalse(lockedTitle.exists)
    }

    private func waitForBackground(_ app: XCUIApplication) -> Bool {
        app.wait(for: .runningBackground, timeout: 10)
            || app.wait(for: .runningBackgroundSuspended, timeout: 10)
    }

    private func openAppSwitcherAndLocateVetroCard(in springboard: XCUIApplication) throws -> XCUIElement {
        let predicate = NSPredicate(format: "identifier BEGINSWITH %@", Self.cardIdentifierPrefix)
        let cardQuery = springboard.descendants(matching: .other).matching(predicate)
        let start = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99))
        let mid = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))

        for _ in 0 ..< 3 {
            start.press(forDuration: 0.05, thenDragTo: mid, withVelocity: .slow, thenHoldForDuration: 0.6)
            let candidate = cardQuery.firstMatch
            if candidate.waitForExistence(timeout: 3), candidate.frame.height > 100 {
                return candidate
            }
        }
        let debugHierarchy = springboard.debugDescription
        XCTFail("Could not locate \(Self.cardIdentifierPrefix) card in App Switcher:\n\(debugHierarchy)")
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
