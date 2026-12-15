import AppKit
import SwiftUI
import Testing
import Vision

@MainActor
func visibleText(of view: some View, size: CGSize? = nil) throws -> String {
    let hostingView = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size ?? hostingView.fittingSize),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = hostingView
    hostingView.layoutSubtreeIfNeeded()
    return try recognizedText(in: hostingView)
}

@MainActor
func waitForVisibleText(_ expected: String, in view: NSView, timeout: Duration = .seconds(2)) async throws -> String {
    let deadline = ContinuousClock.now + timeout
    var text = try recognizedText(in: view)
    while !text.contains(expected), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
        text = try recognizedText(in: view)
    }
    return text
}

@MainActor
func recognizedText(in view: NSView) throws -> String {
    let bounds = view.bounds
    try #require(bounds.width >= 1 && bounds.height >= 1, "the view rendered an empty frame")
    let passes = try [4.0, 2.5].map { scale in
        try recognizeFastText(in: view, bounds: bounds, scale: scale)
    }
    return passes.joined(separator: "\n")
}

@MainActor
private func recognizeFastText(in view: NSView, bounds: NSRect, scale: CGFloat) throws -> String {
    let bitmap = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(bounds.width * scale),
        pixelsHigh: Int(bounds.height * scale),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ))
    bitmap.size = bounds.size
    view.cacheDisplay(in: bounds, to: bitmap)
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .fast
    request.usesLanguageCorrection = false
    request.minimumTextHeight = 0
    try VNImageRequestHandler(cgImage: #require(bitmap.cgImage)).perform([request])
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
}
