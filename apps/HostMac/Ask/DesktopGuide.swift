import AccessibilityReader
import AskEngine
import Commander
import CoreGraphics
import CoreProtocol
import Foundation

extension DesktopAsk {
    var isGuidingInteractiveStep: Bool {
        guard currentMode == .show, request != nil else { return false }
        if case .show = phase { return true }
        return false
    }

    @discardableResult
    func applyGuideModeIfRequested() -> Bool {
        guard let body = GuideRequest.parse(words) else { return false }
        words = body
        talk.guideRequested = true
        return true
    }

    func handleGuideHardwareClick(source: Int64, at point: CGPoint, on mac: HostSessionController) {
        guard source == 0,
              isGuidingInteractiveStep,
              case let .show(control, _) = phase,
              let current = request,
              canContinue(current, on: mac),
              let rect = frame(of: control),
              rect.contains(point)
        else { return }
        let halts = talk.halts
        let front = current.front
        if remaining.isEmpty {
            finish(.done)
            talk.notice = .missed("Guide complete.")
            Task { await mac.accessibilityReader.invalidateScreenCache() }
            return
        }
        let nextStep = remaining.removeFirst()
        current.stop.set()
        request = nil
        phase = .looking
        Task { [weak self, weak mac] in
            guard let self, let mac else { return }
            await self.advanceInteractiveGuide(to: nextStep, in: front, halts: halts, on: mac)
        }
    }

    func advanceInteractiveGuide(
        to nextStep: AskText,
        in front: FrontApp,
        halts: Int,
        on mac: HostSessionController
    ) async {
        await mac.accessibilityReader.invalidateScreenCache()
        try? await Task.sleep(for: .milliseconds(120))
        guard talk.halts == halts,
              currentMode == .show,
              mac.ask.isOn,
              mac.currentInputBlock == nil,
              mac.activeSessionID == nil,
              mac.ask.task == nil,
              mac.frontmostAppObserver.frontApp() == front
        else {
            if talk.halts == halts { finish(.changed) }
            return
        }
        number += 1
        await start(nextStep.value, on: mac, requiring: front)
    }
}
