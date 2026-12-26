import Foundation
import XCTest

@MainActor
final class ScreenGalleryUITests: XCTestCase {
    private static let screenArgument = "--vetro-ui-test-screen"
    private static let appearanceArgument = "--vetro-ui-test-appearance"
    private static let textSizeArgument = "-UIPreferredContentSizeCategoryName"
    private static let schemes = ["light", "dark"]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    func testEachRequestedScreenSavesALightAndADarkScreenshot() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let names = environment["VETRO_SCREENS"], let outputPath = environment["VETRO_SCREENS_OUT"] else {
            throw XCTSkip("scripts/export-screens.sh sets VETRO_SCREENS and VETRO_SCREENS_OUT")
        }
        let output = URL(filePath: outputPath, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        if environment["VETRO_SCREENS_TURNED"] != nil {
            XCUIDevice.shared.orientation = .landscapeLeft
        }
        let app = XCUIApplication()
        let textSize = environment["VETRO_SCREENS_TEXT_SIZE"].map { [Self.textSizeArgument, $0] } ?? []
        XCUIDevice.shared.orientation = environment["VETRO_SCREENS_LANDSCAPE"] == nil ? .portrait : .landscapeLeft

        for name in names.split(separator: ",").map(String.init) {
            let parts = name.split(separator: "@").map(String.init)
            let screen = try XCTUnwrap(parts.first)
            let options = parts.dropFirst().map { "--vetro-ui-test-\($0)-picture" } + textSize
            for scheme in Self.schemes {
                app.launchArguments = [Self.screenArgument, screen, Self.appearanceArgument, scheme] + options
                app.launch()
                let marker = app.otherElements["vetro.screen.\(screen)"]
                XCTAssertTrue(marker.waitForExistence(timeout: 20), "\(name) did not show its gallery marker")
                let rendered = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "value == %@", scheme),
                    object: marker
                )
                XCTAssertEqual(XCTWaiter().wait(for: [rendered], timeout: 10), .completed, "\(name) is not \(scheme)")
                dismissSystemBanner()
                let screenshot = try XCTUnwrap(uprightPicture(XCUIScreen.main.screenshot().image).pngData())
                try screenshot.write(to: output.appending(path: "\(name)-\(scheme).png"))
                try savePlaces(in: app, to: output.appending(path: "\(name)-\(scheme).json"))
                app.terminate()
            }
        }
    }

    private func uprightPicture(_ picture: UIImage) -> UIImage {
        UIGraphicsImageRenderer(size: picture.size, format: picture.imageRendererFormat).image { _ in
            picture.draw(at: .zero)
        }
    }

    private func savePlaces(in app: XCUIApplication, to file: URL) throws {
        let window = try app.snapshot()
        var places: [String: [Double]] = [:]
        var waiting: [any XCUIElementSnapshot] = [window]
        while let element = waiting.popLast() {
            waiting += element.children.reversed()
            let frame = element.frame
            if !element.identifier.isEmpty, places[element.identifier] == nil, window.frame.width > 0 {
                places[element.identifier] = [
                    frame.minX / window.frame.width,
                    frame.minY / window.frame.height,
                    frame.width / window.frame.width,
                    frame.height / window.frame.height
                ]
            }
        }
        try JSONEncoder().encode(places).write(to: file)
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
