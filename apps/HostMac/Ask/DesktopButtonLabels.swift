import AccessibilityReader
import AskEngine
import CoreGraphics
import Foundation
import ScreenCaptureKit

enum DesktopLabelReading: Equatable, Sendable {
    case match
    case noMatch
    case noPicture
}

enum DesktopLabelFinding: Equatable {
    case button(CGRect)
    case nothing
    case noPicture
}

struct DesktopButtonLabels: Sendable {
    let read: @Sendable (String, CGRect, FrontApp, @Sendable () -> Bool) async -> DesktopLabelReading

    static let unavailable = Self { _, _, _, _ in .noMatch }
    static let live = Self(read: recognize)

    @concurrent
    private static func recognize(
        _ text: String,
        in box: CGRect,
        front: FrontApp,
        allowed: @Sendable () -> Bool
    ) async -> DesktopLabelReading {
        guard allowed() else { return .noMatch }
        do throws(AskScreenProblem) {
            let sources = try await AskScreen.list {
                try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            }
            guard allowed(), let display = sources.displays.first(where: { $0.frame.contains(box) }) else {
                return .noMatch
            }
            let candidates = sources.windows.filter {
                $0.owningApplication?.processID == front.processID && $0.windowLayer == 0 && $0.frame.contains(box)
            }
            guard candidates.count == 1, let window = candidates.first, allowed() else { return .noMatch }
            let filter = SCContentFilter(display: display, including: [window])
            let crop = SCStreamConfiguration()
            crop.sourceRect = box.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            crop.width = Int(ceil(box.width * 2))
            crop.height = Int(ceil(box.height * 2))
            crop.showsCursor = false
            let image = try await AskScreen.picture {
                try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: crop)
            }
            guard allowed() else { return .noMatch }
            return await AskButtonReader.matches(text, in: image) ? .match : .noMatch
        } catch {
            return error == .refused ? .noPicture : .noMatch
        }
    }
}

extension DesktopAsk.Request {
    func buttonLabel(in look: ScreenLook, on mac: HostSessionController) async -> DesktopLabelFinding {
        guard !look.unnamedButtons.isEmpty, mac.ask.services.assistant.readsButtons,
              AskFinder.canNameButton(words), !look.reading.hasWebContent,
              !look.reading.isQuestion else { return .nothing }
        guard mac.askScreenLine == nil else { return .noPicture }
        let power = mac.power.powerControlPort
        let active = mac.ask.services.applications.isFrontmost
        let screen = mac.screenRecordingChecker
        let access = mac.accessibilityChecker
        let permitted: @Sendable () -> Bool = { [front, allowed] in
            allowed() && screen.isScreenRecordingGranted() && !power.isScreenLockedForInput()
                && !power.isSecureEventInputEnabled() && access.isAccessibilityTrusted()
                && access.canControl(.app(bundleID: front.app.bundleID.value)) && active(front.processID)
        }
        var match: UnnamedButton?
        for button in look.unnamedButtons {
            guard permitted(), mac.currentInputBlock == nil, mac.activeSessionID == nil,
                  mac.frontmostAppObserver.frontApp() == front else { return .nothing }
            guard await mac.accessibilityReader.isVisible(button, in: look, while: permitted) else { continue }
            switch await mac.ask.services.labels.read(words, button.frame, front, permitted) {
            case .noMatch:
                continue
            case .noPicture:
                return .noPicture
            case .match:
                guard match == nil else { return .nothing }
                match = button
            }
        }
        guard let match, permitted(), await mac.accessibilityReader.isVisible(match, in: look, while: permitted),
              permitted() else { return .nothing }
        return .button(match.frame)
    }
}
