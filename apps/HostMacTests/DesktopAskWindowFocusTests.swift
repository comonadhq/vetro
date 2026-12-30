import AppKit
import CoreProtocol
import Testing
@testable import VetroHost

@MainActor
@Suite("Ask panel focus preservation and remote Ask frame fence", .serialized)
struct DesktopAskWindowFocusTests {
    @Test("Ask bar avoids stealing key focus while recording, folded, or passively busy and recovers key cleanly")
    func askPanelFocusPreservation() throws {
        let suite = DesktopAskTests()
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        let panel = mac.ask.services.panel
        defer {
            desktop.talk.recorder.cancel()
            panel.close()
        }

        #expect(desktop.talk.recorder.start(on: mac))
        panel.show(mac)
        let window = try #require(panel.window)
        #expect(!panel.shouldAutoFocus)
        #expect(!window.canBecomeKey)
        #expect(!window.isKeyWindow)
        #expect(NSApp.keyWindow !== window)

        desktop.talk.recorder.cancel()
        NSApplication.shared.activate()
        panel.expand()
        #expect(panel.shouldAutoFocus)
        #expect(window.canBecomeKey)
        #expect(window.isKeyWindow)
        #expect(NSApp.keyWindow === window)

        panel.yieldKeyFocus()
        #expect(window.isVisible)
        #expect(!window.isKeyWindow)
        #expect(NSApp.keyWindow !== window)
        #expect(!panel.bar.folded)

        panel.expand()
        #expect(window.isKeyWindow)
        #expect(NSApp.keyWindow === window)

        panel.fold()
        #expect(panel.bar.folded)
        #expect(!panel.shouldAutoFocus)
        #expect(!window.canBecomeKey)
        #expect(!window.isKeyWindow)
        #expect(NSApp.keyWindow !== window)

        panel.expand()
        #expect(!panel.bar.folded)
        #expect(window.isKeyWindow)
        #expect(NSApp.keyWindow === window)

        desktop.phase = .paused(.now, takeover: false)
        #expect(desktop.isBusy && !panel.shouldAutoFocus && window.canBecomeKey)
        desktop.replacement = "New request"
        #expect(panel.shouldAutoFocus)
    }

    @Test("Remote Ask actions advance the display-frame freshness fence on done and unconfirmed outcomes")
    func remoteAskAdvancesFrameFence() async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }

        try await mac.harness.captureSource.emitDisplayFrame(timestampUs: 10000)
        for _ in 0 ..< 50 {
            if await mac.harness.controller.readPipelineLatency().totalRecordedFrames >= 1 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let before = await mac.harness.controller.captureCoordinator.currentFrameFence
        #expect(before.requiredAfterTimestampUs == 0)
        try await mac.ask("Preview")
        #expect(try await mac.stateAfterLooking() == .proposed)
        let (firstRequest, _) = try await mac.nextStep()
        try await mac.answer(firstRequest, .approved)
        #expect(try await mac.nextEnd() == .done)
        #expect(mac.windows.pressed == ["Preview"])
        let afterDone = await mac.harness.controller.captureCoordinator.currentFrameFence
        #expect(afterDone.requiredAfterTimestampUs == 10000)

        try await mac.harness.captureSource.emitDisplayFrame(timestampUs: 20000)
        for _ in 0 ..< 50 {
            if await mac.harness.controller.readPipelineLatency().totalRecordedFrames >= 2 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        mac.windows.state.withLock { $0.pressFailure = .noAnswer }
        try await mac.ask("Preview")
        #expect(try await mac.stateAfterLooking() == .proposed)
        let (secondRequest, _) = try await mac.nextStep()
        try await mac.answer(secondRequest, .approved)
        #expect(try await mac.nextEnd() == .unconfirmed)
        let afterUnconfirmed = await mac.harness.controller.captureCoordinator.currentFrameFence
        #expect(afterUnconfirmed.requiredAfterTimestampUs == 20000)
    }
}
