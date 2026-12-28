import AppKit
import SwiftUI
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    private static let imageFolder = ProcessInfo.processInfo.environment["VETRO_VISION_TEST"]

    private func isolatedVision() throws -> DesktopVision {
        try DesktopVision(enabled: true, folder: URL(filePath: #require(Self.imageFolder)))
    }

    @Test("An absent image model never triggers capture or a different model")
    func missingVision() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        trainWindow()
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Find the van in this picture"
        await ask.find(on: mac)
        try #require(ask.phase == .readConsent)
        #expect(ask.visionChoice(on: mac) == nil)
        for input in [DesktopExplanation.Input.vision, .locate] {
            await ask.explain(on: mac, input: input, capture: { _, _, _ in
                Issue.record("Captured a window for an unavailable model")
                return nil
            })
        }
        #expect(ask.phase == .readConsent)
        #expect(DesktopVision.subject("Where is the bicycle in the image?") == "bicycle")
        #expect(DesktopVision.subject("Find the picture of a truck") == "truck")
        #expect(DesktopVision.subject("Where is the camera icon?") == "camera")
        #expect(DesktopVision.subject("Find the icon of a bicycle in this screenshot.") == "bicycle")
        #expect(DesktopVision.subject("Show me the blue circle in my photo") == "blue circle")
        #expect(DesktopVision.subject("Click the trash icon") == nil)
        #expect(DesktopVision.subject("Show the icon") == nil)
        #expect(DesktopVision.subject("Where is Preview?") == nil)
        #expect(DesktopVision.subject("Find this in the document") == nil)
        try requestImage(mac, name: "vision-setup", height: 490, expected: [
            "Find the van in this picture", "Vision", "Optional image descriptions",
            mac.ask.services.assistant.vision.size, "Scan Window Image Once", "Download"
        ])
    }

    @Test("A late window check cannot highlight an earlier image result")
    func replacedLocation() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        trainWindow()
        let ask = mac.ask.services.desktop
        defer {
            mac.ask.services.panel.mark(nil)
            ask.reset()
        }
        ask.words = "Read this window"
        await ask.find(on: mac)
        await ask.inspect(on: mac, image: false)
        try #require(ask.request?.inspection?.imageArea != nil)
        var reading = DesktopReading([], image: true, partial: false)
        reading.usesVision = true
        ask.phase = .reading(reading)
        ask.explanation = .location("circle", CGRect(x: 100, y: 100, width: 80, height: 80))
        let next = DesktopExplanation.location("square", CGRect(x: 230, y: 100, width: 90, height: 90))
        windows.state.withLock { state in
            state.beforeScreenPart = { [windows] in
                windows.state.withLock { $0.beforeScreenPart = nil }
                DispatchQueue.main.sync { MainActor.assumeIsolated { ask.explanation = next } }
            }
        }
        let before = Set(NSApplication.shared.windows)
        await ask.highlightLocation(on: mac)
        #expect(ask.explanation == next)
        let added = Set(NSApplication.shared.windows).subtracting(before)
        #expect(!added.contains { $0 is NSPanel && $0.isVisible && $0.ignoresMouseEvents })
    }

    @Test(
        "A second field check protects a streamed image answer",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_VISION_TEST"] != nil),
        arguments: ImageCase.allCases
    )
    func visionAccess(_ sample: ImageCase) async throws {
        let mac = try makeMac(vision: isolatedVision(), screenGranted: sample != .revoked)
        mac.turnAsk(true)
        trainWindow(field: sample == .field)
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Describe this picture"
        await ask.find(on: mac)
        let picture = try exampleImage()
        await ask.explain(
            on: mac,
            input: .vision,
            capture: { _, _, valid in
                #expect(sample != .field && sample != .revoked && valid())
                return picture
            },
            generate: { [windows] source, _, update in
                guard case .image = source else {
                    Issue.record("Missing image")
                    return
                }
                #expect(sample != .revoked && sample != .field)
                _ = await update("Travel")
                if sample == .fieldAppears {
                    windows.changeFirst([.window("Departures", [FakePart(role: "AXTextField")])])
                }
                if sample == .changed { windows.show([.window("Departures")]) }
                _ = await update("Click Preview")
            }
        )
        #expect((ask.explanation == .answer("Click Preview")) == (sample == .allowed))
        await ask.approve(on: mac)
        #expect(windows.pressed.isEmpty && windows.state.withLock { $0.typed.isEmpty })
    }

    @Test(
        "Qwen Vision reads the ticket directly from one approved picture",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_VISION_TEST"] != nil)
    )
    func visionTicket() async throws {
        let model = try isolatedVision()
        let mac = try makeMac(vision: model)
        mac.turnAsk(true)
        trainWindow()
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Which platform do I need?"
        await ask.find(on: mac)
        try #require(ask.visionChoice(on: mac) == .vision)
        let ticket = try exampleImage()
        try requestImage(mac, name: "vision-options", height: 490, expected: [
            "Ask Qwen Vision", "Scan Window Image Once", "Read Visible Text", "Stop"
        ])
        await ask.explain(on: mac, input: .vision, capture: { _, _, _ in ticket })
        guard case let .answer(text) = ask.explanation, case let .reading(result) = ask.phase else {
            Issue.record("Missing offline image answer \(String(describing: ask.explanation))")
            await model.shutdown()
            return
        }
        print("Vision ticket answer: \(text)")
        #expect(text.contains("6") && result.rows.isEmpty && result.usesVision)
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        try requestImage(mac, name: "vision-ticket", height: 354, expected: [
            "Qwen Vision", "6", "Read Aloud", "Reading Options"
        ])
        await model.shutdown()
    }

    @Test(
        "A suggested image location never becomes a control or a click",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_VISION_TEST"] != nil)
    )
    func visionTarget() async throws {
        let model = try isolatedVision()
        let mac = try makeMac(vision: model)
        mac.turnAsk(true)
        trainWindow()
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        let canvas = ZStack(alignment: .topLeading) {
            Color.white
            Circle().fill(.blue).frame(width: 112, height: 112).offset(x: 48, y: 56)
            Color.red.frame(width: 100, height: 100).offset(x: 320, y: 172)
        }.frame(width: 512, height: 320)
        let data = try hostPNG(of: canvas, in: .aqua)
        let picture = try #require(NSBitmapImageRep(data: data)?.cgImage)
        ask.words = "Find the blue circle in this image"
        await ask.find(on: mac)
        try #require(ask.visionChoice(on: mac) == .locate)
        await ask.explain(on: mac, input: .locate, capture: { _, _, _ in picture })
        guard case let .location(name, frame?) = ask.explanation, let scan = ask.request?.inspection,
              let box = scan.imageArea else {
            Issue.record("Missing image match \(String(describing: ask.explanation))")
            await model.shutdown()
            return
        }
        #expect(name == "blue circle")
        #expect(frame.contains(CGPoint(x: box.minX + box.width * 0.20, y: box.minY + box.height * 0.35)))
        #expect(ask.request?.look == nil && !ask.canContinueAnswer)
        try requestImage(mac, name: "vision-match", height: 420, expected: [
            "Possible match", "blue circle", "Highlight", "Reading Options"
        ])
        await ask.approve(on: mac)
        #expect(windows.pressed.isEmpty)
        windows.show([.window("Other")])
        await ask.highlightLocation(on: mac)
        #expect(ask.phase == .ended(.changed))
        await model.shutdown()
    }

    @Test(
        "Visual search distinguishes a package from a truck and a lock from a key",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_VISION_TEST"] != nil),
        arguments: ["package", "lock"]
    )
    func nativeIcons(_ name: String) async throws {
        let vision = try isolatedVision()
        let mac = try makeMac(vision: vision)
        mac.turnAsk(true)
        trainWindow()
        let ask = mac.ask.services.desktop
        defer { ask.reset() }
        ask.words = "Where is the \(name) icon?"
        await ask.find(on: mac)
        try #require(ask.visionChoice(on: mac) == .locate)
        let image = try symbolGrid(monochrome: name == "package")
        await ask.explain(on: mac, input: .locate, capture: { _, _, _ in image })
        await vision.shutdown()
        let area = try #require(ask.request?.inspection?.imageArea)
        guard case let .location(item, frame?) = ask.explanation else {
            Issue.record("No visual match for \(name)")
            return
        }
        let fraction: CGFloat = name == "package" ? 97 / 704 : 607 / 704
        let other: CGFloat = name == "package" ? 97 / 704 : 437 / 704
        #expect(item == name)
        #expect(frame.contains(CGPoint(x: area.minX + fraction * area.width, y: area.minY + 204 / 280 * area.height)))
        #expect(!frame.contains(CGPoint(x: area.minX + other * area.width, y: area.minY + 76 / 280 * area.height)))
        await ask.approve(on: mac)
        #expect(windows.pressed.isEmpty && ask.request?.look == nil)
    }

    private func symbolGrid(monochrome: Bool) throws -> CGImage {
        let names = monochrome
            ? [
                "truck.box.fill",
                "envelope.fill",
                "magnifyingglass",
                "trash",
                "shippingbox.fill",
                "camera.fill",
                "bicycle",
                "airplane"
            ]
            : [
                "heart.fill",
                "printer.fill",
                "key.fill",
                "house.fill",
                "cart.fill",
                "bell.fill",
                "star.fill",
                "lock.fill"
            ]
        let tints = [Color.red, .blue, .purple, .mint, .teal, .orange, .yellow, .indigo]
        let columns = Array(repeating: GridItem(.fixed(158), spacing: 12), count: 4)
        let grid = LazyVGrid(columns: columns, spacing: 12) {
            ForEach(names.indices, id: \.self) { index in
                Image(systemName: names[index])
                    .font(.system(size: monochrome ? 54 : 46))
                    .foregroundStyle(monochrome ? Color.primary : tints[index])
                    .frame(width: 158, height: 116)
                    .background(.primary.opacity(0.07), in: .rect(cornerRadius: 14))
            }
        }
        .frame(width: 668, height: 244).padding(18).background(.black).environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: grid)
        renderer.scale = monochrome ? 1.5 : 2
        return try #require(renderer.cgImage)
    }
}
