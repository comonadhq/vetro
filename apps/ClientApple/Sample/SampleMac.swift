import CoreGraphics
import CoreProtocol

struct SampleMac: Equatable, Sendable {
    private struct Grip: Equatable {
        let window: SampleDesktop.Window
        let hold: CGPoint
    }

    static let mostTasks = 6
    static let longestLine = 400
    static let reachableTitle: CGFloat = 80

    private(set) var desktop: SampleDesktop
    private(set) var pointer = CGPoint(x: 600, y: 375)
    private(set) var refusals = 0
    private var grip: Grip?

    init(desktop: SampleDesktop = SampleDesktop()) {
        self.desktop = desktop
    }

    func after(_ event: InputEvent) -> Self {
        var next = self
        next.take(event)
        return next
    }

    func kind(at point: CGPoint) -> PointKind {
        switch desktop.place(at: point) {
        case .titleBar: .handle
        case .page, .task: .page
        case .wallpaper, .menuBar, .dock, .button: .unknown
        }
    }

    static func point(x: Float, y: Float) -> CGPoint? {
        guard x.isFinite, y.isFinite else {
            return nil
        }
        let size = SampleDesktop.size
        return CGPoint(x: CGFloat(min(max(x, 0), 1)) * size.width, y: CGFloat(min(max(y, 0), 1)) * size.height)
    }
}

private extension SampleMac {
    mutating func take(_ event: InputEvent) {
        switch event {
        case let .pointerMove(x, y):
            move(to: Self.point(x: x, y: y))
        case let .pointerButton(button, isDown, x, y):
            move(to: Self.point(x: x, y: y))
            click(button, isDown: isDown)
        case let .scroll(_, deltaY, _, _):
            scroll(by: deltaY)
        case let .key(scancode, isDown, modifiers):
            if isDown {
                press(scancode, with: modifiers)
            }
        case let .dictatedText(text):
            write(text)
        case let .typedText(text, deleting):
            write(text, deleting: Int(deleting))
        case .systemAction, .contentZoom(phase: .began, _):
            refusals += 1
        case .contentZoom, .device:
            break
        }
    }

    mutating func move(to point: CGPoint?) {
        guard let point else {
            return
        }
        pointer = point
        guard let grip else {
            return
        }
        let (own, area) = (grip.window.frame, SampleDesktop.size)
        let left = min(max(point.x - grip.hold.x, Self.reachableTitle - own.width), area.width - Self.reachableTitle)
        let lowest = area.height - Self.reachableTitle - SampleDesktop.titleBarHeight
        let top = min(max(point.y - grip.hold.y, SampleDesktop.menuBarHeight), lowest)
        desktop.offsets[grip.window] = CGPoint(x: left - own.minX, y: top - own.minY)
    }

    mutating func click(_ button: MouseButton, isDown: Bool) {
        switch (button, isDown) {
        case (.left, true): press()
        case (.left, false): grip = nil
        case (_, true): refusals += 1
        case (_, false): break
        }
    }

    mutating func press() {
        switch desktop.place(at: pointer) {
        case .wallpaper:
            break
        case .menuBar, .dock:
            refusals += 1
        case let .button(window):
            show(window)
            refusals += 1
        case let .task(index):
            show(.tripPlan)
            desktop.done.formSymmetricDifference([index])
        case let .titleBar(window), let .page(window):
            show(window)
            let frame = desktop.frame(of: window)
            grip = Grip(window: window, hold: CGPoint(x: pointer.x - frame.minX, y: pointer.y - frame.minY))
        }
    }

    mutating func show(_ window: SampleDesktop.Window) {
        desktop.order.removeAll { $0 == window }
        desktop.order.append(window)
    }

    mutating func scroll(by deltaY: Float) {
        let window = desktop.order.last { desktop.frame(of: $0).contains(pointer) }
        guard deltaY.isFinite, window == .tripPlan else {
            return
        }
        desktop.scroll = min(max(desktop.scroll - CGFloat(deltaY), 0), desktop.longestScroll)
    }

    mutating func press(_ scancode: UInt16, with modifiers: KeyModifiers) {
        switch SampleKey(scancode: scancode, modifiers: modifiers) {
        case .modifier: break
        case let .text(text): write(text)
        case .delete: write("", deleting: 1)
        case .enter: keepLine()
        case .other: refusals += 1
        }
    }

    mutating func write(_ text: String, deleting: Int = 0) {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        desktop.typed = String((desktop.typed.dropLast(deleting) + line).suffix(Self.longestLine))
        showLastLine()
    }

    mutating func keepLine() {
        let line = desktop.typed.trimmingCharacters(in: .whitespaces)
        if !line.isEmpty, desktop.tasks.count < Self.mostTasks {
            desktop.tasks.append(line)
            desktop.typed = ""
        }
        showLastLine()
    }

    mutating func showLastLine() {
        show(.tripPlan)
        let own = SampleDesktop.Window.tripPlan.frame
        let (top, bottom) = (own.minY + SampleDesktop.titleBarHeight + 12, own.maxY - 24)
        let line = desktop.lastLine
        let wanted = min(max(desktop.scroll, line.upperBound - bottom), line.lowerBound - top)
        desktop.scroll = min(max(wanted, 0), desktop.longestScroll)
    }
}

enum SampleKey: Equatable {
    case modifier
    case text(String)
    case delete
    case enter
    case other

    private static let modifiers = Set<UInt16>([0x36, 0x37, 0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F])

    init(scancode: UInt16, modifiers: KeyModifiers) {
        if Self.modifiers.contains(scancode) {
            self = .modifier
        } else if !modifiers.isDisjoint(with: [.command, .control]) {
            self = .other
        } else {
            self = Self.plain(scancode, modifiers: modifiers)
        }
    }

    private static func plain(_ scancode: UInt16, modifiers: KeyModifiers) -> Self {
        switch scancode {
        case MacKeycodeMap.space: return .text(" ")
        case MacKeycodeMap.deleteBackward: return .delete
        case MacKeycodeMap.returnKey: return .enter
        default: break
        }
        guard let label = MacKeyboardView.writingLabel(ofScancode: scancode) else {
            return .other
        }
        let isShifted = modifiers.contains(.shift)
        if let mark = MacKeyboardView.KeyCap.shiftedLabels[label] {
            return .text(isShifted ? mark : label)
        }
        return .text(isShifted != modifiers.contains(.capsLock) ? label : label.lowercased())
    }
}
