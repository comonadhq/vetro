import AppKit
import Foundation
import SwiftUI
import Testing
@testable import VetroHost

@Suite(
    "Host screen gallery",
    .enabled(if: ProcessInfo.processInfo.environment["VETRO_SCREENS_OUT"] != nil)
)
@MainActor
struct HostScreenGalleryTests {
    private enum Appearance: String, CaseIterable {
        case light
        case dark

        var name: NSAppearance.Name {
            switch self {
            case .light: .aqua
            case .dark: .darkAqua
            }
        }
    }

    @Test("Each requested Host screen renders a light and a dark PNG")
    func eachRequestedScreenRendersLightAndDarkPNGs() throws {
        let environment = ProcessInfo.processInfo.environment
        let output = try URL(filePath: #require(environment["VETRO_SCREENS_OUT"]), directoryHint: .isDirectory)
        let names = try #require(environment["VETRO_SCREENS"]).split(separator: ",").map(String.init)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        for name in names {
            let screen = try #require(HostScreen(rawValue: name), "unknown Host screen \(name)")
            for appearance in Appearance.allCases {
                let png = try hostPNG(of: screen.fixture, in: appearance.name, settles: true)
                try png.write(to: output.appending(path: "\(name)-\(appearance.rawValue).png"))
            }
        }
    }
}

@MainActor
func hostPNG(of view: some View, in appearance: NSAppearance.Name, settles: Bool = false) throws -> Data {
    let drawingAppearance = try #require(NSAppearance(named: appearance))
    let hostingView = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
    hostingView.appearance = drawingAppearance
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: hostingView.fittingSize),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.isReleasedWhenClosed = false
    window.appearance = drawingAppearance
    window.contentView = hostingView
    hostingView.layoutSubtreeIfNeeded()
    if settles {
        RunLoop.main.run(until: .now.addingTimeInterval(0.3))
        window.setContentSize(hostingView.fittingSize)
        hostingView.layoutSubtreeIfNeeded()
    }
    let bounds = hostingView.bounds
    try #require(bounds.width >= 1 && bounds.height >= 1, "The view rendered an empty frame")
    let bitmap = try #require(hostingView.bitmapImageRepForCachingDisplay(in: bounds))
    drawingAppearance.performAsCurrentDrawingAppearance {
        hostingView.cacheDisplay(in: bounds, to: bitmap)
    }
    return try #require(bitmap.representation(using: .png, properties: [:]))
}
