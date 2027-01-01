import SwiftUI
import Testing
import UIKit
import Vision

struct RecognizedLine: Equatable {
    let text: String
    let midX: CGFloat
    let midYFromTop: CGFloat
    let height: CGFloat
}

@MainActor
func recognizeRenderedLines(
    in view: some View,
    size: CGSize = CGSize(width: 390, height: 844),
    style: UIUserInterfaceStyle = .unspecified,
    waitUntil ready: (@MainActor () -> Bool)? = nil
) async throws -> [RecognizedLine] {
    let bounds = CGRect(origin: .zero, size: size)
    let images = try await TestWindowLease.withWindow(frame: bounds) { window -> [UIImage] in
        window.overrideUserInterfaceStyle = style
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = style
        let root = UIViewController()
        window.rootViewController = root
        root.addChild(host)
        root.view.addSubview(host.view)
        host.view.frame = bounds
        host.didMove(toParent: root)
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

        return [3, 2].map { scale in renderedImage(of: host.view, scale: scale) }
    }
    return try images.flatMap { image in try recognizedLines(in: image) }
}

@MainActor
func recognizedText(in view: UIView) throws -> String {
    try [3, 2].flatMap { try recognizedLines(in: renderedImage(of: view, scale: $0)) }
        .map(\.text)
        .joined(separator: " ")
}

@MainActor
func renderedImage(of view: UIView, scale: CGFloat) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = scale
    format.opaque = true
    return UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
        _ = view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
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
        return RecognizedLine(
            text: text.replacing("'", with: "’"),
            midX: observation.boundingBox.midX,
            midYFromTop: 1 - observation.boundingBox.midY,
            height: observation.boundingBox.height
        )
    }
}
