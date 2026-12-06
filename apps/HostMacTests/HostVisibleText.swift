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
    let bounds = hostingView.bounds
    try #require(bounds.width >= 1 && bounds.height >= 1, "the view rendered an empty frame")
    let bitmap = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(bounds.width * 2),
        pixelsHigh: Int(bounds.height * 2),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ))
    bitmap.size = bounds.size
    hostingView.cacheDisplay(in: bounds, to: bitmap)
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: #require(bitmap.cgImage)).perform([request])
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
}
