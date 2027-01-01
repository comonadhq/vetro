import AskEngine
import CoreGraphics
import Foundation

public struct WindowInspection: Sendable {
    public struct Fragment: Equatable, Sendable {
        public let text: String
        public let frame: CGRect

        public init(text: String, frame: CGRect) {
            self.text = text
            self.frame = frame
        }
    }

    public let visible: [Fragment]
    public let complete: Bool
    public let images: [CGRect]
    public let imageArea: CGRect?
    let window: ScreenPart
    let process: Int32
    let bars: [ScreenPart]
    let drawing: ScreenPart?
    let sources: [ScreenPart]
    let port: any AccessibilityPort

    public func isCurrent(while allowed: @Sendable () -> Bool) -> Bool {
        guard allowed(), (try? port.isFrontmost(process)) == true,
              (try? port.focusedWindow(of: process)) == window.element,
              let now = try? port.screenPart(window.element), now.frame == window.frame,
              now.title == window.title, now.children == window.children else { return false }
        do {
            return try port.openQuestion(
                over: window.element, of: process, until: port.now + .milliseconds(400), while: allowed
            ) == nil && allowed()
        } catch { return false }
    }

    public enum ScrollDistance: Equatable, Sendable {
        case small, normal, large, edge

        var delta: Double {
            switch self {
            case .small: 0.07
            case .normal: 0.15
            case .large: 0.35
            case .edge: 1.0
            }
        }
    }

    public var windowElement: AccessibilityElement { window.element }
    public var windowTitle: String { window.windowTitle ?? "" }

    public func scroll(down: Bool, distance: ScrollDistance = .normal) -> WindowScroll? {
        makeScroll(down: down, distance: distance, from: bars, anchor: nil)
    }

    public func scroll(
        to target: Double,
        from expectedCurrent: Double? = nil,
        tolerance: Double = 0.03
    ) -> WindowScroll? {
        guard complete, bars.count == 1, let bar = bars.first, let current = bar.number,
              (0 ... 1).contains(current), (0 ... 1).contains(target) else { return nil }
        if let expectedCurrent, abs(current - expectedCurrent) > tolerance { return nil }
        guard abs(current - target) > 0.001 else { return nil }
        return WindowScroll(inspection: self, bar: bar, anchor: nil, start: current, target: target)
    }

    fileprivate func makeScroll(
        down: Bool,
        distance: ScrollDistance = .normal,
        from candidates: [ScreenPart],
        anchor: ScrollAnchor?
    ) -> WindowScroll? {
        guard complete, candidates.count == 1, let bar = candidates.first, let start = bar.number,
              (0 ... 1).contains(start) else { return nil }
        let next = switch distance {
        case .edge: down ? 1.0 : 0.0
        default: min(1, max(0, start + (down ? distance.delta : -distance.delta)))
        }
        guard start != next else { return nil }
        return WindowScroll(inspection: self, bar: bar, anchor: anchor, start: start, target: next)
    }
}

public struct WindowScroll: Sendable {
    let inspection: WindowInspection
    let bar: ScreenPart
    fileprivate let anchor: ScrollAnchor?
    public var near: String? { anchor?.name }
    public var windowElement: AccessibilityElement { inspection.windowElement }
    public var windowTitle: String { inspection.windowTitle }
    public let start: Double
    public let target: Double

    public func isCurrent(while allowed: @Sendable () -> Bool) -> Bool {
        inspection.isCurrent(while: allowed) && (try? inspection.port.screenPart(bar.element)) == bar
            && anchor?.isCurrent(in: inspection, while: allowed) != false && allowed()
    }

    public func apply(while allowed: @Sendable () -> Bool) throws {
        guard isCurrent(while: allowed) else { throw AccessibilityFailure.gone }
        try inspection.port.moveScrollBar(bar.element, to: target)
    }

    public func confirmed(while allowed: @Sendable () -> Bool) async -> Bool {
        for delay in [0, 80, 160, 320] {
            guard allowed(), await (try? inspection.port.pause(for: .milliseconds(delay))) != nil,
                  inspection.isCurrent(while: allowed),
                  let value = try? inspection.port.screenPart(bar.element).number else { return false }
            if abs(value - target) < min(0.02, abs(start - target)), allowed() { return true }
        }
        return false
    }
}

public extension AccessibilityReader {
    func inspectWindow(
        _ front: FrontApp,
        readingText: Bool,
        previewing: Bool = false,
        continuing previous: WindowInspection? = nil,
        while allowed: @Sendable () -> Bool
    ) -> WindowInspection? {
        let deadline = port.now + .milliseconds(1800)
        guard front.canAsk, allowed(), (try? port.isFrontmost(front.processID)) == true,
              let element = try? port.focusedWindow(of: front.processID),
              let root = try? port.screenPart(element) else { return nil }
        if let previous {
            guard previous.process == front.processID, previous.window.element == element,
                  previous.window.title == root.title else { return nil }
        }
        do {
            guard try port.openQuestion(
                over: element, of: front.processID, until: deadline, while: allowed
            ) == nil else { return nil }
            var scan = WindowScan()
            var pending = root.children
            var index = 0
            while index < min(pending.count, 1500), port.now < deadline, scan.lines.count < 180 {
                guard allowed(), !Task.isCancelled else { return nil }
                let part = try port.screenPart(pending[index])
                index += 1
                if part.subrole == "AXSecureTextField" || part.role == "AXSecureTextField" { return nil }
                if ScreenRules.hasParts(part) { pending.append(contentsOf: part.children) }
                try scan.include(part, readingText: readingText, in: root.frame, port: port, until: deadline)
            }
            let finished = index == pending.count && port.now < deadline
            let result = WindowInspection(
                visible: scan.lines,
                complete: finished && !scan.truncated,
                images: scan.images,
                imageArea: finished && (readingText || previewing) && !scan.hasFields ? root.frame : nil,
                window: root,
                process: front.processID,
                bars: scan.bars,
                drawing: finished && !scan.hasFields && !scan.hasWebContent && !front.opensWebPages
                    && scan.drawings.count == 1 ? scan.drawings.first : nil,
                sources: scan.sources,
                port: port
            )
            return result.isCurrent(while: allowed) ? result : nil
        } catch { return nil }
    }
}

private struct WindowScan {
    var lines: [WindowInspection.Fragment] = []
    var sources: [ScreenPart] = []
    var bars: [ScreenPart] = []
    var images: [CGRect] = []
    var hasFields = false
    var hasWebContent = false
    var drawings: [ScreenPart] = []
    var truncated = false

    mutating func include(
        _ part: ScreenPart,
        readingText: Bool,
        in window: CGRect?,
        port: any AccessibilityPort,
        until deadline: ContinuousClock.Instant
    ) throws {
        if part.role == ScreenRules.webArea { hasWebContent = true }
        if ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(part.role) { hasFields = true }
        guard let box = part.frame, box.width > 1, box.height > 1, !box.isInfinite,
              window?.contains(box) != false else { return }
        if WindowCanvas.accepts(part), window?.contains(box) == true { drawings.append(part) }
        if part.role == "AXScrollBar", box.height > box.width, part.isEnabled {
            bars.append(part)
            return
        }
        guard readingText, part.role == WindowRules.staticText || part.role == "AXImage",
              try port.isOnTop(part.element, at: CGPoint(x: box.midX, y: box.midY), until: deadline),
              try port.screenPart(part.element) == part else { return }
        if part.role == "AXImage", images.count < 8, box.width >= 40, box.height >= 40 {
            images.append(box)
        }
        let raw = try part.role == WindowRules.staticText
            ? port.text(of: part.element) ?? part.title : part.title.isEmpty ? part.help : part.title
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if text.utf8.count > 2048 {
            truncated = true
            return
        }
        sources.append(part)
        lines.append(.init(text: text, frame: box))
    }
}

public extension WindowInspection {
    func includes(_ look: ScreenLook) -> Bool {
        guard let document = look.window else { return false }
        return process == document.process && window.element == document.element
            && window.windowTitle == document.title && !look.reading.isQuestion
    }

    func uniqueLabel(_ text: String) -> WindowLabel? {
        guard complete else { return nil }
        let matches = visible.indices.filter {
            visible[$0].text.localizedCaseInsensitiveCompare(text) == .orderedSame
        }
        guard matches.count == 1, let index = matches.first, sources.indices.contains(index),
              sources[index].role == WindowRules.staticText else { return nil }
        return WindowLabel(inspection: self, part: sources[index], value: visible[index])
    }
}

public struct WindowLabel: Sendable {
    let inspection: WindowInspection
    let part: ScreenPart
    public let value: WindowInspection.Fragment

    public func isCurrent(while valid: @Sendable () -> Bool) -> Bool {
        let port = inspection.port
        let middle = CGPoint(x: value.frame.midX, y: value.frame.midY)
        guard inspection.isCurrent(while: valid), (try? port.screenPart(part.element)) == part,
              (try? port.isOnTop(part.element, at: middle, until: port.now + .milliseconds(300))) == true else {
            return false
        }
        do {
            let text = try port.text(of: part.element) ?? part.title
            return text.trimmingCharacters(in: .whitespacesAndNewlines) == value.text && valid()
        } catch { return false }
    }
}

private struct ScrollAnchor: Sendable {
    let name: String
    let part: ScreenPart
    let area: ScreenPart

    static func containing(
        _ part: ScreenPart, in scan: WindowInspection, while valid: @Sendable () -> Bool
    ) -> ScreenPart? {
        let port = scan.port
        guard let frame = part.frame, valid(), (try? port.screenPart(part.element)) == part,
              (try? port.isOnTop(
                  part.element,
                  at: CGPoint(x: frame.midX, y: frame.midY),
                  until: port.now + .milliseconds(350)
              )) == true else { return nil }
        var child = part.element
        for _ in 0 ..< 20 {
            guard valid(), let parent = try? port.parent(of: child), parent != scan.window.element,
                  let next = try? port.screenPart(parent), next.children.contains(child) else { return nil }
            if next.role == "AXScrollArea" { return next }
            child = parent
        }
        return nil
    }

    func isCurrent(in scan: WindowInspection, while valid: @Sendable () -> Bool) -> Bool {
        Self.containing(part, in: scan, while: valid) == area
    }
}

public extension AccessibilityReader {
    func scroll(
        down: Bool, near item: ScreenControl, in look: ScreenLook, front: FrontApp, while valid: @Sendable () -> Bool
    ) -> WindowScroll? {
        guard look.processID == front.processID, look.question == nil, look.parts.indices.contains(item.id),
              look.reading.controls.contains(item),
              let scan = inspectWindow(front, readingText: false, while: valid) else { return nil }
        let part = look.parts[item.id]
        guard let area = ScrollAnchor.containing(part, in: scan, while: valid), valid() else { return nil }
        let candidates = scan.bars.filter { area.children.contains($0.element) }
        let anchor = ScrollAnchor(name: item.name, part: part, area: area)
        return scan.makeScroll(down: down, from: candidates, anchor: anchor)
    }
}
