import CoreGraphics
import CoreProtocol
import Foundation

public extension AccessibilityReader {
    func otherWindows(
        of app: FrontApp, while allowed: @Sendable () -> Bool
    ) -> [PreparedWindowFocus] {
        guard app.canAsk, allowed(), !Task.isCancelled else { return [] }
        let deadline = port.now + Self.lastLookBudget
        let pid = app.processID
        do {
            guard try port.isFrontmost(pid), let source = try port.focusedWindow(of: pid),
                  try port.openQuestion(over: source, of: pid, until: deadline, while: allowed) == nil
            else { return [] }
            let windows = try port.windows(of: pid)
            guard windows.contains(source), windows.count <= 64 else { return [] }
            var options: [PreparedWindowFocus] = []
            for element in windows where element != source {
                guard allowed(), !Task.isCancelled, port.now < deadline else { return [] }
                let part = try port.windowPart(element)
                if WindowRules.isQuestion(part) { return [] }
                guard part.role == "AXWindow", part.subrole == nil || part.subrole == WindowRules.standardWindow,
                      let option = try PreparedWindowFocus(
                          target: port.screenPart(element),
                          source: source,
                          processID: pid,
                          port: port
                      ) else { continue }
                options.append(option)
            }
            guard port.now < deadline, try port.focusedWindow(of: pid) == source, allowed() else { return [] }
            return options.filter { target in
                options.count { $0.title == target.title && $0.frame == target.frame } == 1
            }
        } catch { return [] }
    }
}

public struct PreparedWindowFocus: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let title: String
    public let frame: CGRect
    private let source: AccessibilityElement
    private let destination: AccessibilityElement
    private let processID: Int32
    private let port: any AccessibilityPort

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    fileprivate init?(target: ScreenPart, source: AccessibilityElement, processID: Int32, port: any AccessibilityPort) {
        guard let title = target.windowTitle, title == target.title,
              !title.unicodeScalars.contains(where: \.properties.isBidiControl),
              let frame = target.frame, !frame.isEmpty, frame.width <= 1_000_000, frame.height <= 1_000_000,
              abs(frame.origin.x) <= 1_000_000, abs(frame.origin.y) <= 1_000_000 else { return nil }
        self.title = title
        self.frame = frame
        destination = target.element
        self.source = source
        self.processID = processID
        self.port = port
    }

    public func isCurrent(while allowed: () -> Bool) -> Bool {
        guard allowed(), !Task.isCancelled else { return false }
        let deadline = port.now + AccessibilityReader.lastLookBudget
        do {
            guard try port.isFrontmost(processID), try port.focusedWindow(of: processID) == source,
                  try port.openQuestion(over: source, of: processID, until: deadline, while: allowed) == nil,
                  try port.windows(of: processID).contains(destination),
                  try port.openQuestion(over: destination, of: processID, until: deadline, while: allowed) == nil,
                  allowed() else { return false }
            let item = try port.screenPart(destination)
            return try item.windowTitle == title && item.frame == frame && port.now < deadline &&
                port.focusedWindow(of: processID) == source && port.isFrontmost(processID) && allowed()
        } catch { return false }
    }

    public func apply(while allowed: () -> Bool) -> AskEnd {
        guard isCurrent(while: allowed), allowed() else { return .changed }
        do {
            try port.bringToFront(destination, of: processID)
            return .done
        } catch { return .unconfirmed }
    }

    @concurrent
    public func remainsFocused(while allowed: @Sendable () -> Bool) async -> Bool {
        guard allowed(), !Task.isCancelled else { return false }
        let deadline = port.now + AccessibilityReader.lastLookBudget
        do {
            guard try port.isFrontmost(processID), try port.focusedWindow(of: processID) == destination,
                  try port.openQuestion(over: destination, of: processID, until: deadline, while: allowed) == nil,
                  allowed(), try port.screenPart(destination).windowTitle == title else { return false }
            return try port.focusedWindow(of: processID) == destination && port.isFrontmost(processID) &&
                port.now < deadline && allowed()
        } catch { return false }
    }

    @concurrent
    public func confirmed(while allowed: @Sendable () -> Bool) async -> Bool {
        for delay in [40, 100, 200, 400] {
            guard allowed(), await (try? Task.sleep(for: .milliseconds(delay))) != nil, allowed(),
                  (try? port.isFrontmost(processID)) == true,
                  let focused = try? port.focusedWindow(of: processID) else { return false }
            if focused == destination {
                return await remainsFocused(while: allowed)
            }
            if focused != source { return false }
        }
        return false
    }
}
