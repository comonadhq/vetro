import Foundation
import XCTest

@MainActor
final class ScreenGalleryUITests: XCTestCase {
    private static let screenArgument = "--vetro-ui-test-screen"
    private static let appearanceArgument = "--vetro-ui-test-appearance"
    private static let schemes = ["light", "dark"]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testEachRequestedScreenSavesALightAndADarkScreenshot() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let names = environment["VETRO_SCREENS"], let outputPath = environment["VETRO_SCREENS_OUT"] else {
            throw XCTSkip("scripts/export-screens.sh sets VETRO_SCREENS and VETRO_SCREENS_OUT")
        }
        let output = URL(filePath: outputPath, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let app = XCUIApplication()

        for name in names.split(separator: ",").map(String.init) {
            for scheme in Self.schemes {
                app.launchArguments = [Self.screenArgument, name, Self.appearanceArgument, scheme]
                app.launch()
                let marker = app.otherElements["vetro.screen.\(name)"]
                XCTAssertTrue(marker.waitForExistence(timeout: 20), "\(name) did not show its gallery marker")
                let rendered = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "value == %@", scheme),
                    object: marker
                )
                XCTAssertEqual(XCTWaiter().wait(for: [rendered], timeout: 10), .completed, "\(name) is not \(scheme)")
                dismissSystemBanner()
                let screenshot = XCUIScreen.main.screenshot().pngRepresentation
                try screenshot.write(to: output.appending(path: "\(name)-\(scheme).png"))
                app.terminate()
            }
        }
    }

    private func dismissSystemBanner() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let banner = springboard.descendants(matching: .any)["NotificationShortLookView"]
        guard banner.exists else {
            return
        }
        banner.swipeUp()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 10), "a system banner still covers the screen")
    }
}
