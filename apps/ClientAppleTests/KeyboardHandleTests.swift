import SwiftUI
import Testing
@testable import VetroClient

@Suite("Form of the Handles", .enabled(if: FullRun.isOn))
@MainActor
struct KeyboardHandleTests {
    enum Handle {
        case hidesTheKeyboard
        case resizesThePicture
    }

    @Test(
        "An arrow down hides the keyboard, and a flat bar resizes the picture [control:keyboard-handle-form]",
        arguments: [
            (Handle.hidesTheKeyboard, 4.0 ... 8.0),
            (.resizesThePicture, -0.5 ... 0.5)
        ]
    )
    func eachHandleHasItsForm(handle: Handle, depth: ClosedRange<Double>) throws {
        for scheme in [ColorScheme.light, .dark] {
            let rows = try luminance(of: handle, on: Color(white: 0.12), in: scheme)
            let whiteRows = try #require(rows.first).indices.compactMap { column in
                let white = rows.indices.filter { rows[$0][column] > 0.8 }
                return white.isEmpty ? nil : Double(white.reduce(0, +)) / Double(white.count)
            }
            #expect(whiteRows.count > 30 * Self.scale, "\(scheme)")
            let ends = try (#require(whiteRows.first) + #require(whiteRows.last)) / 2
            let found = (whiteRows[whiteRows.count / 2] - ends) / Double(Self.scale)
            #expect(depth.contains(found), "\(scheme): \(found)")
        }
    }

    @Test("The arrow shows on a white and on a dark window of the Mac [control:keyboard-handle-contrast]", arguments: [
        1, 0.5, 0.12
    ])
    func arrowShowsOnEachWindow(window: Double) throws {
        let values = try luminance(of: .hidesTheKeyboard, on: Color(white: window), in: .light).flatMap(\.self)
        let contrast = try (#require(values.max()) + 0.05) / (#require(values.min()) + 0.05)
        #expect(contrast >= 2.2, "\(contrast)")
    }

    private static let scale = 3

    @ViewBuilder
    private func view(of handle: Handle) -> some View {
        switch handle {
        case .hidesTheKeyboard: KeyboardHandle {}
        case .resizesThePicture:
            SplitDividerView(
                store: ClientAppBootstrap.makeInitialStore(),
                share: .constant(0.6),
                reachedShare: 0.6,
                containerHeight: 800
            )
        }
    }

    private func luminance(of handle: Handle, on window: Color, in scheme: ColorScheme) throws -> [[Double]] {
        let content = view(of: handle).frame(width: 120, height: 30).background(window).colorScheme(scheme)
        let renderer = ImageRenderer(content: content)
        renderer.scale = CGFloat(Self.scale)
        let image = try #require(renderer.cgImage)
        let (width, height) = (image.width, image.height)
        var bytes = [UInt8](repeating: 0, count: width * height)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return context != nil
        }
        #expect(isDrawn)
        return stride(from: 0, to: bytes.count, by: width).map { start in
            bytes[start ..< start + width].map { byte in
                let value = Double(byte) / 255
                return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
        }
    }
}
