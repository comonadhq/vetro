import AppKit
import PDFKit
import SwiftUI
import Testing
import Vision

@MainActor
func visibleText(of view: some View, size: CGSize? = nil, expecting expected: [String] = []) throws -> String {
    let styledView = view.background(Color(nsColor: .windowBackgroundColor))
    let probeView = NSHostingView(rootView: styledView)
    let resolvedSize = size ?? probeView.fittingSize
    try #require(resolvedSize.width >= 1 && resolvedSize.height >= 1, "the view rendered an empty frame")
    let pdfText = try renderedPDFText(
        of: styledView.frame(width: resolvedSize.width, height: resolvedSize.height),
        size: resolvedSize
    )
    return try addRecognizedText(to: pdfText, expecting: expected) { scale in
        try recognizeHostedView(styledView, size: resolvedSize, scale: scale)
    }
}

@MainActor
func waitForVisibleText(
    _ expected: String...,
    in view: NSView,
    timeout: Duration = .seconds(2)
) async throws -> String {
    let deadline = ContinuousClock.now + timeout
    var text = try recognizedText(in: view, expecting: expected)
    while !showsAll(expected, in: text), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
        text = try recognizedText(in: view, expecting: expected)
    }
    return text
}

@MainActor
private func recognizedText(in view: NSView, expecting expected: [String]) throws -> String {
    let bounds = view.bounds
    try #require(bounds.width >= 1 && bounds.height >= 1, "the view rendered an empty frame")
    return try addRecognizedText(to: "", expecting: expected) { scale in
        try recognizeFastText(in: view, bounds: bounds, scale: scale)
    }
}

@MainActor
private func addRecognizedText(
    to initialText: String,
    expecting expected: [String],
    recognize: (CGFloat) throws -> String
) throws -> String {
    let scales: [CGFloat] = [2.5, 4.0]
    var text = initialText
    for scale in scales where expected.isEmpty || !showsAll(expected, in: text) {
        text = try [recognize(scale), text].filter { !$0.isEmpty }.joined(separator: "\n")
    }
    let misread = expected.filter { !text.contains($0) && shows($0, in: text) }
    return ([text] + misread).joined(separator: "\n")
}

private func showsAll(_ expected: [String], in text: String) -> Bool {
    expected.allSatisfy { shows($0, in: text) }
}

func starts(with expected: String, in recognized: String) -> Bool {
    let letters = recognized.filter { !$0.isWhitespace }
    return shows(expected, in: String(letters.prefix(expected.count)))
}

func shows(_ expected: String, in recognized: String) -> Bool {
    let lettersPerMistake = 15
    let wanted = expected.lowercased().filter { !$0.isWhitespace }
    var mistakes = Array(repeating: 0, count: recognized.count + 1)
    let shown = Array(recognized.lowercased().filter { !$0.isWhitespace })
    for letter in wanted {
        var previous = mistakes[0]
        mistakes[0] += 1
        for (index, other) in shown.enumerated() {
            let best = min(
                mistakes[index + 1] + 1,
                mistakes[index] + 1,
                previous + (letter == other ? 0 : 1)
            )
            previous = mistakes[index + 1]
            mistakes[index + 1] = best
        }
    }
    let fewest = mistakes.prefix(shown.count + 1).min() ?? wanted.count
    return fewest <= wanted.count / lettersPerMistake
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
