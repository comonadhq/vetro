import CoreGraphics
import SwiftUI
import Testing
@testable import VetroClient

@Suite("The Page of a Mac Says One Thing")
@MainActor
struct MacPageStateTests {
    @Test("Ready shows only when nothing says that the Mac is out of reach [control:mac-reach-state]", arguments: [
        (MacState.known(.awake, battery: nil), "Ready", true),
        (.known(.asleep, battery: nil), "Ready", true),
        (.checking, "Ready", true),
        (.missed(.needsSignIn), "Ready", true),
        (.missed(.outOfReach), "Signed in to Tailscale", false),
        (.missed(.noAnswer), "Signed in to Tailscale", false),
        (.missed(.noNetwork), "No Network", false)
    ])
    func readyFollowsTheState(state: MacState, title: String, isReady: Bool) throws {
        let row = try #require(MacReachRow(reach: .ready, state: state, hostName: "Studio Mac"))
        #expect(String(localized: row.title) == title)
        #expect(row.isReady == isReady)
        #expect((row.line != nil) == isReady)
        #expect(String(localized: row.routeWord) == (isReady ? "Ready" : "Saved"))
        #expect(MacReachRow(reach: .signIn, state: state, hostName: "Studio Mac") == nil)
    }

    @Test("The dot stands on the first line of the state [control:mac-state-dot]", arguments: [
        (DynamicTypeSize.large, CGFloat(120)),
        (.accessibility5, 260)
    ])
    func dotStandsOnTheFirstLine(textSize: DynamicTypeSize, narrowWidth: CGFloat) throws {
        let oneLine = try StatePicture(of: .missed(.outOfReach), textSize: textSize, width: 2000)
        let severalLines = try StatePicture(of: .missed(.outOfReach), textSize: textSize, width: narrowWidth)
        #expect(severalLines.height * 2 > oneLine.height * 3)
        #expect(severalLines.dotMiddle == oneLine.dotMiddle)
        let lineHeight = CGFloat(oneLine.height)
        #expect(abs(oneLine.dotMiddle - lineHeight / 2) < lineHeight * 0.12)
    }
}

private struct StatePicture {
    let height: Int
    let dotMiddle: CGFloat

    @MainActor
    init(of state: MacState, textSize: DynamicTypeSize, width: CGFloat) throws {
        let line = MacStateLine(state: state, isNetworkCardShown: false)
            .frame(width: width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(.white)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, textSize)
        let image = try #require(ImageRenderer(content: line).cgImage)
        height = image.height
        let dotWidth = 6
        var pixels = [UInt8](repeating: 255, count: dotWidth * image.height)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try #require(CGContext(
                data: bytes.baseAddress,
                width: dotWidth,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: dotWidth,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let rows = (0 ..< image.height).filter { row in
            pixels[row * dotWidth ..< (row + 1) * dotWidth].contains { $0 < 200 }
        }
        let first = try #require(rows.first)
        let last = try #require(rows.last)
        dotMiddle = CGFloat(first + last) / 2
    }
}
