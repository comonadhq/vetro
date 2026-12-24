import SwiftUI
import Testing
import UIKit
import Vision

struct RecognizedLine: Equatable {
    let text: String
    let midYFromTop: CGFloat
}

@MainActor
func recognizeRenderedLines(
    in view: some View,
    style: UIUserInterfaceStyle = .unspecified,
    waitUntil ready: (@MainActor () -> Bool)? = nil
) async throws -> [RecognizedLine] {
    let bounds = CGRect(x: 0, y: 0, width: 390, height: 844)
    let images = try await TestWindowLease.withWindow(frame: bounds) { window -> [UIImage] in
        window.overrideUserInterfaceStyle = style
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        CATransaction.flush()

        if let ready {
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(2))
            while !ready(), clock.now < deadline {
                try Task.checkCancellation()
                await Task.yield()
                try await Task.sleep(for: .milliseconds(10))
            }
            window.layoutIfNeeded()
            CATransaction.flush()
        }

        return [3, 2].map { scale in renderedImage(of: window, bounds: bounds, scale: scale) }
    }
    return try images.flatMap { image in try recognizedLines(in: image) }
}

@MainActor
private func renderedImage(of window: UIWindow, bounds: CGRect, scale: CGFloat) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = scale
    format.opaque = true
    return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
        _ = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
    }
}

private func recognizedLines(in image: UIImage) throws -> [RecognizedLine] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .fast
    request.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: #require(image.cgImage)).perform([request])
    return (request.results ?? []).compactMap { observation in
        guard let text = observation.topCandidates(1).first?.string else {
            return nil
        }
        return RecognizedLine(text: text, midYFromTop: 1 - observation.boundingBox.midY)
    }
}
