import AppKit
import SwiftUI
import Testing
@testable import VetroHost

extension DesktopAskTests {
    private func sampleChart() throws -> CGImage {
        let chart = VStack(alignment: .leading, spacing: 30) {
            HStack(spacing: 80) {
                Circle().fill(.blue).frame(width: 44, height: 44)
                Rectangle().fill(.orange).frame(width: 54, height: 54)
            }
            Rectangle().fill(.red).frame(width: 260, height: 20)
            Rectangle().fill(.red).frame(width: 128, height: 20)
            Circle().stroke(.blue, lineWidth: 4).frame(width: 44, height: 44)
        }.padding(30).background(.white)
        let data = try hostPNG(of: chart, in: .aqua)
        return try #require(NSBitmapImageRep(data: data)?.cgImage)
    }

    @Test("Flat color marks keep their positions on offset displays and ignore outlines")
    func colorRegions() async throws {
        let frame = CGRect(x: -900, y: 80, width: 640, height: 664)
        let chart = try sampleChart()
        let scan = await DesktopColors.scan(chart, frame: frame, while: { true })
        let colors = try #require(scan)
        #expect(colors.marks.count == 4)
        let circle = try #require(colors.results(for: "What colour is the circle?").first)
        #expect(circle.color == "blue" && circle.hex.hasPrefix("#"))
        #expect(circle.frame.contains(CGPoint(x: -796, y: 194)))
        #expect(colors.results(for: "Where is the blue dot?") == [circle])
        #expect(colors.results(for: "Find the blue circle in this image") == [circle])
        #expect(colors.results(for: "Show orange squares").count == 1)
        #expect(colors.results(for: "How many red bars are there?").count == 2)
        #expect(colors.results(for: "Show colors and shapes").count == 4)
        #expect(colors.results(for: "").count == 4)
        #expect(colors.results(for: "red").count == 2)
        #expect(colors.results(for: "bars").count == 2)
        #expect(!DesktopReading.recognizes("Red Square"))
        #expect(!DesktopReading.recognizes("Click the red square"))
        #expect(DesktopReading.recognizes("Find the red square"))
        #expect(colors.results(for: "Find a green circle").isEmpty)
        #expect(colors.results(for: "Click the blue dot").isEmpty)
        #expect(colors.results(for: "Show blue circles and click Delete").isEmpty)
        let refused = await DesktopColors.scan(chart, frame: frame, while: { false })
        #expect(refused == nil)
    }

    @Test("Reading a color needs permission and never gives the picture to a model", arguments: ImageCase.allCases)
    func localColors(_ sample: ImageCase) async throws {
        let mac = try makeMac(screenGranted: sample != .revoked)
        mac.turnAsk(true)
        mac.ask.services.assistant.select(.exact)
        trainWindow(field: sample == .field)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Show colors and shapes"
        await ask.find(on: mac)
        try #require(ask.phase == .readConsent)
        let chart = try sampleChart()
        #expect(ask.canInspectColors(on: mac) == (sample != .revoked))
        await ask.explain(
            on: mac,
            input: .colors,
            capture: { [windows] _, _, allowed in
                #expect(sample != .field && sample != .revoked && allowed())
                if sample == .changed { windows.show([.window("Another window")]) }
                if sample == .fieldAppears {
                    windows.changeFirst([.window("Departures", [FakePart(role: "AXTextField")])])
                }
                return chart
            },
            generate: { _, _, _ in Issue.record("A color question called a model") }
        )
        #expect(ask.explanation == nil && windows.pressed.isEmpty)
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        if case let .reading(reading) = ask.phase {
            try #require(sample == .allowed)
            #expect(ask.statusLine == "Colors & Shapes")
            #expect(reading.answer(ask.words).rows.count == 4)
            try requestImage(mac, name: "colors", height: 610, expected: [
                "Colors & Shapes", "Blue circle", "Orange square", "Red bar", "Reading Options", "Stop"
            ])
            ask.reviewReading(on: mac)
            #expect(ask.phase == .readConsent)
        } else {
            #expect(sample != .allowed)
        }
    }

    @Test("Read offers a local shape scan without a typed question and filters it without a second capture")
    func filterColors() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        trainWindow()
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.mode = .read
        await ask.find(on: mac)
        try #require(ask.canInspectColors(on: mac))
        let image = try sampleChart()
        await ask.explain(on: mac, input: .colors, capture: { _, _, _ in image })
        guard case let .reading(result) = ask.phase else {
            Issue.record("No results from the window")
            return
        }
        #expect(result.answer(ask.words).rows.count == 4)
        ask.words = "red bars"
        #expect(result.answer(ask.words).rows.count == 2)
        ask.words = "blue circle"
        let row = try #require(result.answer(ask.words).rows.first)
        #expect(!ask.canCheckRow(row, on: mac))
        await ask.approve(on: mac)
        #expect(windows.pressed.isEmpty && ask.phase == .reading(result))
        ask.reviewReading(on: mac)
        #expect(ask.phase == .readConsent && ask.words.isEmpty)
    }
}
