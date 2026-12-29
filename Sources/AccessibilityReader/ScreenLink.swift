import AskEngine
import CoreProtocol
import Foundation

public extension AccessibilityReader {
    func link(
        _ control: ScreenControl, in look: ScreenLook, while valid: @Sendable () -> Bool
    ) -> ScreenLink? {
        guard control.kind == .link, control.isMadeByPage, !look.reading.isQuestion,
              look.parts.indices.contains(control.id), look.reading.controls.contains(control),
              valid() else { return nil }
        let part = look.parts[control.id]
        guard let url = try? port.linkDestination(part.element),
              url.absoluteString.utf8.count <= 2048 else { return nil }
        let link = ScreenLink(url: url, target: PreparedAsk(part: part, look: look, action: .press, port: port))
        return link.isCurrent(while: valid) ? link : nil
    }
}

public struct ScreenLink: Sendable {
    public let url: URL
    let target: PreparedAsk

    public func isCurrent(while valid: @Sendable () -> Bool) -> Bool {
        target.localRefusal(while: valid) == nil &&
            (try? target.port.linkDestination(target.part.element)) == url && valid()
    }
}

public extension AccessibilityReader {
    enum PageState: Sendable { case unknown, pending, ready }

    func pageState(
        for url: URL, in front: FrontApp, while valid: @Sendable () -> Bool
    ) -> PageState {
        let deadline = port.now + .milliseconds(450)
        do {
            guard valid(), front.canAsk, front.opensWebPages, try port.isFrontmost(front.processID),
                  let window = try port.focusedWindow(of: front.processID),
                  try port.openQuestion(over: window, of: front.processID, until: deadline, while: valid) == nil,
                  let page = try topLevelPage(in: window, until: deadline, while: valid), valid(),
                  let address = try port.linkDestination(page), address == url,
                  let loaded = try port.pageLoaded(page) else { return .unknown }
            guard loaded else { return .pending }
            guard valid(), port.now < deadline, try port.isFrontmost(front.processID),
                  try port.focusedWindow(of: front.processID) == window,
                  try port.linkDestination(page) == url, valid() else { return .unknown }
            return .ready
        } catch { return .unknown }
    }

    private func topLevelPage(
        in window: AccessibilityElement, until deadline: ContinuousClock.Instant, while valid: @Sendable () -> Bool
    ) throws -> AccessibilityElement? {
        var parts = [window]
        var index = 0
        var page: AccessibilityElement?
        while index < parts.count {
            guard valid(), index < 450, port.now < deadline else { return nil }
            let part = try port.screenPart(parts[index])
            index += 1
            if part.role == ScreenRules.webArea {
                guard page == nil else { return nil }
                page = part.element
            } else if ScreenRules.hasParts(part) {
                parts.append(contentsOf: part.children)
            }
        }
        return page
    }
}
