import XCTest

@MainActor
final class SearchFieldEdgeUITests: XCTestCase {
    private static let unreadable = 0.04

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:search-field-edge]
    func testNoLetterShowsBehindOrBelowASearchField() throws {
        for screen in ["lobby-search", "workspace-commands"] {
            let app = XCUIApplication()
            app.launchArguments = ["--vetro-ui-test-screen", screen]
            app.launch()
            let field = screen == "lobby-search"
                ? app.searchFields.firstMatch
                : app.textFields["commands.searchField"]
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            for step in 1 ... 3 {
                let page = app.frame
                let middle = field.frame.midY
                let behind = CGRect(x: page.width * 0.45, y: middle - 8, width: page.width * 0.3, height: 16)
                XCTAssertLessThan(try contrast(in: behind), Self.unreadable, "\(screen), step \(step), behind")
                if page.maxY - middle < 70 {
                    let below = CGRect(
                        x: page.width * 0.15,
                        y: middle + 28,
                        width: page.width * 0.17,
                        height: page.maxY - middle - 30
                    )
                    XCTAssertLessThan(try contrast(in: below), Self.unreadable, "\(screen), step \(step), below")
                }
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
                start.press(
                    forDuration: 0.05,
                    thenDragTo: start.withOffset(CGVector(dx: 0, dy: -30)),
                    withVelocity: .slow,
                    thenHoldForDuration: 0.3
                )
            }
        }
    }

    private func contrast(in area: CGRect) throws -> Double {
        let image = XCUIScreen.main.screenshot().image
        let pixels = area.applying(CGAffineTransform(scaleX: image.scale, y: image.scale)).integral
        let part = try XCTUnwrap(image.cgImage?.cropping(to: pixels))
        var luma = [UInt8](repeating: 0, count: part.width * part.height)
        let context = try XCTUnwrap(CGContext(
            data: &luma,
            width: part.width,
            height: part.height,
            bitsPerComponent: 8,
            bytesPerRow: part.width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        context.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        let darkest = try XCTUnwrap(luma.min())
        let lightest = try XCTUnwrap(luma.max())
        return Double(lightest - darkest) / 255
    }
}
