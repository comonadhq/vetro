import AppKit
import CryptoNoise
import Foundation
import SwiftUI
import Testing
import Vision
@testable import VetroHost

@Suite("Pair Device QR tile")
@MainActor
struct PairDeviceQRTests {
    enum TileAppearance: String, CaseIterable, Sendable {
        case light
        case dark

        var name: NSAppearance.Name {
            switch self {
            case .light: .aqua
            case .dark: .darkAqua
            }
        }
    }

    @Test(
        "A QR detector reads the pairing URI back from the tile with the Vetro mark [control:pair-qr-decodes]",
        arguments: TileAppearance.allCases
    )
    func tileWithMarkDecodesToThePairingURI(appearance: TileAppearance) throws {
        let uri = try PairingPayload(
            hostPublicKey: NoisePublicKey(rawBytes: Data(repeating: 0x2A, count: NoisePublicKey.byteCount)),
            preSharedKey: NoisePreSharedKey(rawBytes: Data(repeating: 0x5C, count: NoisePreSharedKey.byteCount)),
            expiresAtUnixSeconds: 1_796_558_400,
            endpoints: ["lan://192.168.1.24:47800", "ts://studio-mac-vetro.tail1a2b3.ts.net"],
            hostName: "Studio Mac",
            stableNodeID: "nStudio1CNTRL",
            signerLoginName: "owner@example.com"
        ).encodeURI()

        let image = try render(PairingCodeTile(qrURI: uri), in: appearance)

        #expect(try qrPayloads(in: image) == [uri])
    }

    @Test("The tile asks for level H, so a 247-byte URI draws 81 modules and not the 61 of level M")
    func tileAsksForCorrectionLevelH() throws {
        let uri = "vetro://pair?" + String(repeating: "a", count: 234)

        let image = try #require(PairingCodeTile.codeImage(for: uri))

        #expect(image.width == (81 + 2) * 8)
    }

    @Test("A blank tile with the Vetro mark decodes to nothing [control:pair-qr-blank-tile]")
    func blankTileDecodesToNothing() throws {
        let image = try render(PairingCodeTile(qrURI: ""), in: .light)

        #expect(try qrPayloads(in: image).isEmpty)
    }

    private func render(_ tile: PairingCodeTile, in appearance: TileAppearance) throws -> CGImage {
        let drawingAppearance = try #require(NSAppearance(named: appearance.name))
        let hostingView = NSHostingView(rootView: tile)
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
        let bounds = hostingView.bounds
        try #require(bounds.width >= 1 && bounds.height >= 1, "the tile rendered an empty frame")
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
        drawingAppearance.performAsCurrentDrawingAppearance {
            hostingView.cacheDisplay(in: bounds, to: bitmap)
        }
        return try #require(bitmap.cgImage)
    }

    private func qrPayloads(in image: CGImage) throws -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap(\.payloadStringValue)
    }
}
