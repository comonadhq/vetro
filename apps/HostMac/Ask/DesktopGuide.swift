import AccessibilityReader
import AskEngine
import Commander
import CoreGraphics
import CoreProtocol
import Foundation

extension DesktopAsk {
    private var isManualGuideStep: Bool {
        guard case let .show(control, _) = phase, let request else { return false }
        return control.kind == .field || request.isGuideScroll
    }

    var isGuidingInteractiveStep: Bool {
        guard currentMode == .show, request != nil else { return false }
        if case .show = phase { return !isManualGuideStep }
        return false
    }

    var canContinueGuideStep: Bool {
        guard currentMode == .show, !remaining.isEmpty, request != nil else { return false }
        return isManualGuideStep
    }

    func continueGuideStep(on mac: HostSessionController) async {
        guard canContinueGuideStep, let current = request, canContinue(current, on: mac) else { return }
        let halts = talk.halts
        let nextStep = remaining.removeFirst()
        current.stop.set()
        request = nil
        await mac.accessibilityReader.invalidateScreenCache()
        guard talk.halts == halts else { return }
        number += 1
        await start(nextStep.value, on: mac, requiring: current.front)
    }

    @discardableResult
    func applyGuideModeIfRequested() -> Bool {
        guard let body = GuideRequest.parse(words) else { return false }
        words = body
        talk.guideRequested = true
        return true
    }

    func handleGuideHardwareClick(
        source: Int64, at point: CGPoint, isMouseUp: Bool, on mac: HostSessionController
    ) {
        guard isMouseUp else {
            if source == 0,
               isGuidingInteractiveStep,
               case let .show(control, _) = phase,
               let current = request,
               canContinue(current, on: mac),
               let rect = frame(of: control),
               rect.contains(point) {
                talk.guidePressedRequest = current
            } else {
                talk.guidePressedRequest = nil
            }
            return
        }
        let pressed = talk.guidePressedRequest
        talk.guidePressedRequest = nil
        guard source == 0,
              isGuidingInteractiveStep,
              case let .show(control, _) = phase,
              let current = request,
              pressed === current,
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
