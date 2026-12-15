import AppKit
import PDFKit
import SwiftUI
import Testing
import Vision

@MainActor
func visibleText(of view: some View, size: CGSize? = nil) throws -> String {
    let styledView = view.background(Color(nsColor: .windowBackgroundColor))
    let probeView = NSHostingView(rootView: styledView)
    let resolvedSize = size ?? probeView.fittingSize
    try #require(resolvedSize.width >= 1 && resolvedSize.height >= 1, "the view rendered an empty frame")
    let pdfText = try renderedPDFText(
        of: styledView.frame(width: resolvedSize.width, height: resolvedSize.height),
        size: resolvedSize
    )
    let ocrPasses = try [4.0, 2.5].map { scale in
        try recognizeHostedView(styledView, size: resolvedSize, scale: scale)
    }
    return ([pdfText] + ocrPasses).filter { !$0.isEmpty }.joined(separator: "\n")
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
private func recognizeHostedView(_ view: some View, size: CGSize, scale: CGFloat) throws -> String {
    let hostingView = NSHostingView(rootView: view.environment(\.displayScale, scale))
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = hostingView
    hostingView.layoutSubtreeIfNeeded()
    return try recognizeFastText(in: hostingView, bounds: hostingView.bounds, scale: scale)
}

@MainActor
private func recognizeFastText(in view: NSView, bounds: NSRect, scale: CGFloat) throws -> String {
    view.wantsLayer = true
    applyContentsScale(scale, to: view.layer)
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

@MainActor
private func applyContentsScale(_ scale: CGFloat, to layer: CALayer?) {
    guard let layer else { return }
    layer.contentsScale = scale
    layer.setNeedsDisplay()
    for sublayer in layer.sublayers ?? [] {
        applyContentsScale(scale, to: sublayer)
    }
}

@MainActor
private func renderedPDFText(of view: some View, size: CGSize) throws -> String {
    let data = NSMutableData()
    var mediaBox = CGRect(origin: .zero, size: size)
    let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
    let context = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
    let renderer = ImageRenderer(content: view)
    renderer.render { _, draw in
        context.beginPDFPage(nil)
        draw(context)
        context.endPDFPage()
        context.closePDF()
    }
    return PDFDocument(data: data as Data)?.string ?? ""
}
