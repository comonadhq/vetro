import AgentHook
import AppKit
import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import AccessibilityReader
@testable import VetroHost

extension DesktopAskTests {
    @Test("An app name can narrow access but never replaces helper identity or review")
    func scopedClient() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let link = mac.ask.services.link
        let desktop = mac.ask.services.desktop
        let folder = URL(filePath: "/private/tmp/\(UUID().uuidString)")
        defer {
            link.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        let app = try #require(front.front)
        link.connect(
            on: mac,
            to: app,
            readOnly: true,
            options: .init(client: .codex),
            path: folder.appending(path: "test.sock").path
        )
        try #require(link.connected)
        #expect(link.accessSummary == "Waiting for Codex · Read only")
        let peer = Data([3])
        #expect(await link.handle(.look(""), from: peer, on: mac).hasPrefix("Stopped"))
        #expect(await link.handle(.look(""), from: peer, reporting: .cursor, on: mac).hasPrefix("Stopped"))
        #expect(desktop.phase == .idle && link.reportedClient == nil)
        let task = Task { await link.handle(.look("Preview"), from: peer, reporting: .codex, on: mac) }
        defer { task.cancel() }
        try await waitUntil { if case .share = desktop.phase { true } else { false } }
        #expect(link.accessSummary == "Reports Codex · Read only")
        #expect(await link.handle(.stop, from: Data([5]), reporting: .codex, on: mac).hasPrefix("Stopped"))
        #expect(await link.handle(.stop, from: peer, reporting: .cursor, on: mac).hasPrefix("Stopped"))
        try requestImage(mac, name: "scope", height: 355, expected: ["Codex", "Preview", "Share", "Stop"])
        await link.share(on: mac)
        let result = await task.value
        let id = try #require(UUID(uuidString: String(result.dropFirst().prefix(36))))
        #expect(await link.handle(.click(id), from: peer, reporting: .codex, on: mac).hasPrefix("Stopped"))
        let second = Task { await link.handle(.look("Preview"), from: peer, reporting: .codex, on: mac) }
        defer { second.cancel() }
        try await waitUntil { if case .share = desktop.phase { true } else { false } }
        let interrupted = try #require(desktop.takeoverHandler(on: mac))
        interrupted(0)
        await link.share(on: mac)
        #expect(await second.value.hasPrefix("Stopped"))
        #expect(desktop.phase == .idle)
        link.disconnect()
        #expect(link.reportedClient == nil && windows.pressed.isEmpty)
    }

    @Test("Control sharing needs local review, binds the tool process and expires on a window change")
    func toolReview() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let link = mac.ask.services.link
        let desktop = mac.ask.services.desktop
        let folder = URL(filePath: "/private/tmp/\(UUID().uuidString)")
        defer {
            link.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        let app = try #require(front.front)
        link.connect(on: mac, to: app, readOnly: false, path: folder.appending(path: "test.sock").path)
        try #require(link.connected)
        let peer = Data([1])
        let task = Task { await link.handle(.look("Preview"), from: peer, on: mac) }
        for _ in 0 ..< 100 {
            if case .share = desktop.phase { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        guard case let .share(items) = desktop.phase else {
            Issue.record("No request to share")
            task.cancel()
            return
        }
        #expect(items.map(\.name) == ["Preview"])
        try requestImage(mac, name: "tool", height: 355, expected: ["Preview", "Share", "Stop"])
        await link.share(on: mac)
        let answer = await task.value
        #expect(answer.contains("Preview") && !answer.contains("Search"))
        let id = try #require(UUID(uuidString: String(answer.dropFirst().prefix(36))))
        let stranger = await link.handle(.click(id), from: Data([2]), on: mac)
        #expect(stranger.hasPrefix("Stopped"))
        windows.edit("AXButton") { $0.title = "Replaced" }
        #expect(await link.handle(.click(id), from: peer, on: mac).hasPrefix("Stopped"))
        #expect(windows.pressed.isEmpty)
        power.setScreenLocked(true)
        try await Task.sleep(for: .milliseconds(350))
        #expect(!link.connected)
    }

    @Test("An approved look allows one proposed action and never presses on behalf of the reviewer")
    func reviewedToolStep() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let link = mac.ask.services.link
        let desktop = mac.ask.services.desktop
        let folder = URL(filePath: "/private/tmp/\(UUID().uuidString)")
        defer {
            link.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        let app = try #require(front.front)
        link.connect(on: mac, to: app, readOnly: false, path: folder.appending(path: "test.sock").path)
        let peer = Data([3])
        let look = Task { await link.handle(.look("Search"), from: peer, on: mac) }
        for _ in 0 ..< 100 {
            if case .share = desktop.phase { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        await link.share(on: mac)
        let message = await look.value
        let id = try #require(UUID(uuidString: String(message.dropFirst().prefix(36))))
        let action = Task { await link.handle(.type(id, "one then two"), from: peer, on: mac) }
        for _ in 0 ..< 100 {
            if case .review = desktop.phase { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(windows.state.withLock { $0.typed }.isEmpty)
        await desktop.approve(on: mac)
        #expect(await action.value.contains("expected number"))
        #expect(windows.state.withLock { $0.typed } == ["Search: one then two"])
        #expect(await link.handle(.type(id, "again"), from: peer, on: mac).hasPrefix("Stopped"))
        #expect(windows.state.withLock { $0.typed.count } == 1)
    }
}

extension DesktopAskTests {
    @Test("The tool only receives reviewed static rows, and changed rows cancel the share", arguments: [false, true])
    func extraLook(change: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let link = mac.ask.services.link
        let desktop = mac.ask.services.desktop
        let folder = URL(filePath: "/private/tmp/\(UUID().uuidString)")
        defer {
            link.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        let window = FakePart(
            role: "AXWindow",
            title: "Document",
            frame: .init(x: 0, y: 0, width: 600, height: 300),
            parts: [
                .text("Local text").placed(x: 50, y: 80),
                FakePart(role: "AXTextField", title: "Title", text: "Secret").placed(
                    x: 60,
                    y: 120
                )
            ]
        )
        windows.show([window])
        try link.connect(
            on: mac,
            to: #require(front.front),
            readOnly: true,
            path: folder.appending(path: "a.sock").path
        )
        let peer = Data([6])
        for tool in [DesktopTool.open("Calculator"), .screenshot, .inspect("", .drawings), .scroll(down: true)] {
            #expect(await link.handle(tool, from: peer, on: mac).hasPrefix("Stopped"))
        }
        let look = Task { await link.handle(.inspect("", .text), from: peer, on: mac) }
        try await waitForTool(desktop)
        #expect(desktop.phase == .tool(.textConsent("")))
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        await link.reviewExtra(on: mac)
        #expect(desktop.phase == .tool(.lines("Visible text", ["Local text"])))
        if change { windows.edit("AXStaticText") { $0.text = "Revised text" } }
        await link.reviewExtra(on: mac)
        let result = await look.value
        #expect(change ? result.hasPrefix("Stopped") : result == "Local text")
        #expect(desktop.phase == .idle && !link.isPending)
    }

    @Test("A drawing uses a short-lived ID for one canvas and discards the stroke when the canvas changes")
    func scopedDrawing() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let link = mac.ask.services.link
        let desktop = mac.ask.services.desktop
        let folder = URL(filePath: "/private/tmp/\(UUID().uuidString)")
        defer {
            link.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        let frame = CGRect(x: 60, y: 30, width: 320, height: 160)
        windows.show([FakePart(
            role: "AXWindow",
            title: "Document",
            frame: .init(x: 0, y: 0, width: 600, height: 300),
            parts: [FakePart(role: "AXGroup", title: "Drawing area", frame: frame)]
        )])
        try link.connect(
            on: mac,
            to: #require(front.front),
            readOnly: false,
            options: .init(drawing: true),
            path: folder.appending(path: "a.sock").path
        )
        let peer = Data([7])
        let look = Task { await link.handle(.inspect("", .drawings), from: peer, on: mac) }
        try await waitForTool(desktop)
        #expect(desktop.phase == .tool(.canvas("Drawing area", frame)))
        await link.reviewExtra(on: mac)
        let result = await look.value
        let id = try #require(UUID(uuidString: String(result.dropFirst().prefix(36))))
        let points = [CGPoint(x: 12, y: 15), CGPoint(x: 40, y: 85), CGPoint(x: 87, y: 15)]
        let action = Task { await link.handle(.drag(id, points), from: peer, on: mac) }
        try await waitForTool(desktop)
        guard case let .tool(.stroke(_, path)) = desktop.phase else {
            Issue.record("No drawing preview")
            return
        }
        #expect(path.count > 3 && path.allSatisfy(frame.contains))
        try requestImage(mac, name: "stroke", height: 480, expected: ["Draw Stroke", "Stop"])
        windows.edit("AXGroup") { $0.title = "Another drawing" }
        await link.reviewExtra(on: mac)
        #expect(await action.value.hasPrefix("Stopped"))
        #expect(await link.handle(.drag(id, points), from: peer, on: mac).hasPrefix("Stopped"))
        #expect(windows.pressed.isEmpty)
    }

    private func waitForTool(_ desktop: DesktopAsk) async throws {
        for _ in 0 ..< 100 {
            if case .tool = desktop.phase { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(Bool(false), "Tool preview did not appear")
    }
}

extension DesktopAskTests {
    @Test("Image consent precedes capture and only the displayed image can leave", arguments: [true, false])
    func imageReview(locked: Bool) async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let link = mac.ask.services.link
        let desktop = mac.ask.services.desktop
        let folder = URL(filePath: "/private/tmp/\(UUID().uuidString)")
        defer {
            link.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        let frame = CGRect(x: 0, y: 0, width: 480, height: 160)
        let preview = Text("Departure    10:42").font(.title.bold()).frame(width: 480, height: 160).background(.white)
        let bitmap = try #require(NSBitmapImageRep(data: hostPNG(of: preview, in: .aqua))?.cgImage)
        let captures = Mutex(0)
        link.capture = { area, _, valid in
            guard area == frame, valid() else { return nil }
            captures.withLock { $0 += 1 }
            return bitmap
        }
        windows.show([FakePart(role: "AXWindow", title: "Trip", frame: frame, parts: [
            .text("Departure    10:42").placed(x: 20, y: 40)
        ])])
        try link.connect(
            on: mac,
            to: #require(front.front),
            readOnly: true,
            options: .init(images: true),
            path: folder.appending(path: "a.sock").path
        )
        let action = Task { await link.handle(.screenshot, from: Data([8]), on: mac) }
        try await waitForTool(desktop)
        #expect(desktop.phase == .tool(.imageConsent))
        #expect(captures.withLock { $0 } == 0)
        await link.reviewExtra(on: mac)
        guard case let .tool(.image(data)) = desktop.phase else {
            Issue.record("Missing image")
            return
        }
        #expect(link.sharedText == nil && captures.withLock { $0 } == 1)
        if locked {
            power.setScreenLocked(true)
        } else {
            try requestImage(mac, name: "image", height: 516, expected: ["Share Image", "Stop"])
        }
        await link.reviewExtra(on: mac)
        let result = await action.value
        #expect(locked ? result.hasPrefix("Stopped") : result == data.base64EncodedString())
        #expect(desktop.phase == .idle)
        #expect(captures.withLock { $0 } == 1)
    }

    @Test("A local tool can propose a destination but cancellation makes approval inert")
    func openByTool() async throws {
        let candidate = try #require(InstalledMacApp.lookup("Calculator").first)
        let mac = try makeMac(applications: .init(
            running: { [] },
            activate: { _, _ in false },
            isFrontmost: { _ in true },
            opening: .init(
                lookup: { _ in [candidate] },
                unchanged: { _ in true },
                open: { _, done in
                    Issue.record("An unapproved app opened")
                    done(nil)
                }
            )
        ))
        mac.turnAsk(true)
        let link = mac.ask.services.link
        let desktop = mac.ask.services.desktop
        let folder = URL(filePath: "/private/tmp/\(UUID().uuidString)")
        defer {
            link.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        try link.connect(
            on: mac,
            to: #require(front.front),
            readOnly: false,
            options: .init(destinations: true),
            path: folder.appending(path: "a.sock").path
        )
        let peer = Data([3])
        #expect(await link.handle(.open("file:///private"), from: peer, on: mac).hasPrefix("Stopped"))
        let task = Task { await link.handle(.open(candidate.name), from: peer, on: mac) }
        try await waitUntil { desktop.phase == .bringForward(.installed(candidate)) }
        task.cancel()
        #expect(await task.value.hasPrefix("Stopped"))
        await desktop.approveAppChange(on: mac)
        #expect(desktop.phase == .idle)
    }
}

extension DesktopAskTests {
    @Test("A local client can copy a path with spaces and quotes as JSON or one shell command")
    func toolSetup() throws {
        let setup = DesktopToolSetup(bundle: "/Applications/Owner's Vetro.app")
        let data = try #require(setup.configuration?.data(using: .utf8))
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: [String: [String: Any]]])
        let entry = try #require(root["mcpServers"]?["vetro"])
        #expect(entry["command"] as? String == setup.path)
        #expect(entry["args"] as? [String] == ["--mcp"])
        #expect(setup.command == "'/Applications/Owner'\\''s Vetro.app" + AgentHookSettings.helperPath + "' --mcp")
    }
}

extension DesktopAskTests {
    @Test("A reviewed window combines text with references and targets only the containing scroll area")
    func scrollArea() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let link = mac.ask.services.link
        let desktop = mac.ask.services.desktop
        let folder = URL(filePath: "/private/tmp/\(UUID().uuidString)")
        defer {
            link.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        showTwoScrollAreas()
        try link.connect(
            on: mac,
            to: #require(front.front),
            readOnly: false,
            path: folder.appending(path: "a.sock").path
        )
        let peer = Data([14])
        let look = Task { await link.handle(.inspect("", .window), from: peer, on: mac) }
        try await waitForTool(desktop)
        #expect(desktop.phase == .tool(.windowConsent("")))
        #expect(windows.state.withLock { $0.rolesOfReadTexts.isEmpty })
        await link.reviewExtra(on: mac)
        guard case let .tool(.window(rows)) = desktop.phase else {
            Issue.record("No window preview")
            return
        }
        #expect(rows.map(\.name) == ["Departures", "Preview", "Filter"])
        try requestImage(mac, name: "mixed", height: 420, expected: ["Departures", "Preview", "Share 3 Rows"])
        await link.reviewExtra(on: mac)
        let output = await look.value
        #expect(!output.contains("Private"))
        let row = try #require(output.split(separator: "\n").first { $0.contains("Preview") })
        let id = try #require(UUID(uuidString: String(row.dropFirst().prefix(36))))
        let step = Task { await link.handle(.scroll(down: true, target: id), from: peer, on: mac) }
        for _ in 0 ..< 100 {
            if case .scroll = desktop.phase { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(desktop.phase == .scroll(0.5, 0.65))
        #expect(desktop.request?.scroll?.near == "Preview")
        #expect(windows.state.withLock { $0.scrolls }.isEmpty)
        await desktop.approveScroll(on: mac)
        #expect(await step.value.contains("requested scroll position"))
        #expect(windows.state.withLock { $0.scrolls } == [0.65])
        #expect(await link.handle(.scroll(down: true, target: id), from: peer, on: mac).hasPrefix("Stopped"))
        link.disconnect()
        desktop.words = "Scroll up near Preview"
        await desktop.find(on: mac)
        try #require(desktop.phase == .scroll(0.65, 0.5))
        windows.edit("AXButton") { $0.title = "Different" }
        await desktop.approveScroll(on: mac)
        #expect(windows.state.withLock { $0.scrolls } == [0.65])
    }

    private func showTwoScrollAreas() {
        let other = FakePart(role: "AXScrollBar", number: 0.6, frame: .init(x: 4, y: 18, width: 12, height: 350))
        let bar = FakePart(role: "AXScrollBar", number: 0.5, frame: .init(x: 580, y: 18, width: 12, height: 350))
        let detail = FakePart(role: "AXScrollArea", parts: [
            FakePart(role: "AXButton", title: "Preview").placed(x: 350, y: 100),
            .text("Departures").placed(x: 350, y: 50),
            FakePart(role: "AXTextField", title: "Filter", text: "Private").placed(x: 350, y: 140),
            bar
        ])
        windows.show([FakePart(
            role: "AXWindow",
            title: "Board",
            frame: .init(x: 0, y: 0, width: 600, height: 400),
            parts: [FakePart(role: "AXScrollArea", parts: [other]), detail]
        )])
    }
}

extension DesktopAskTests {
    @Test("A tool proposes a definite switch state and a user change cancels it before the press")
    func proposedSwitch() async throws {
        let mac = try makeMac()
        mac.turnAsk(true)
        let link = mac.ask.services.link
        let desktop = mac.ask.services.desktop
        let folder = URL(filePath: "/private/tmp/\(UUID().uuidString)")
        defer {
            link.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
        windows.show([.window("Plan", [.box("Show labels", 0).placed(x: 60, y: 60)])])
        try link.connect(
            on: mac,
            to: #require(front.front),
            readOnly: false,
            path: folder.appending(path: "a.sock").path
        )
        let peer = Data([16])
        let look = Task { await link.handle(.look("Show labels"), from: peer, on: mac) }
        try await waitUntil { if case .share = desktop.phase { return true }
            return false
        }
        await link.share(on: mac)
        let message = await look.value
        let id = try #require(UUID(uuidString: String(message.dropFirst().prefix(36))))
        let action = Task { await link.handle(.click(id), from: peer, on: mac) }
        try await waitUntil { if case .review = desktop.phase { return true }
            return false
        }
        guard case .review(_, .turnOn, .exactName) = desktop.phase else {
            Issue.record("Expected the switch to be turned on")
            return
        }
        windows.edit("AXCheckBox") { $0.number = 1 }
        await desktop.approve(on: mac)
        #expect(await action.value.hasPrefix("Stopped"))
        #expect(windows.pressed.isEmpty)
    }
}
