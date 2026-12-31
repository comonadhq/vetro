import CoreGraphics
import CoreText
import Foundation

struct SampleDesktop: Equatable, Sendable {
    enum Window: CaseIterable, Sendable {
        case photos
        case budget
        case tripPlan

        var frame: CGRect {
            switch self {
            case .photos: CGRect(x: 610, y: 58, width: 550, height: 420)
            case .budget: CGRect(x: 520, y: 236, width: 560, height: 420)
            case .tripPlan: CGRect(x: 44, y: 62, width: 600, height: 590)
            }
        }

        fileprivate var uprightShift: CGPoint {
            let place = switch self {
            case .photos: CGPoint(x: 76, y: 56)
            case .budget: CGPoint(x: 62, y: 672)
            case .tripPlan: CGPoint(x: 22, y: 270)
            }
            return CGPoint(x: place.x - frame.minX, y: place.y - frame.minY)
        }
    }

    enum Place: Equatable, Sendable {
        case wallpaper
        case menuBar
        case dock
        case titleBar(Window)
        case button(Window)
        case task(Int)
        case page(Window)
    }

    static let mostTasks = 6
    static let size = CGSize(width: 1200, height: 750)
    static let menuBarHeight: CGFloat = 30
    static let titleBarHeight: CGFloat = 46
    private static let uprightWidth: CGFloat = 644
    private static let taskSize: CGFloat = 20
    private static let taskIndent: CGFloat = 36
    private static let lineHeight: CGFloat = 26
    private static let taskGap: CGFloat = 18

    var order = Window.allCases
    var offsets: [Window: CGPoint] = [:]
    var scroll: CGFloat = 0
    var tasks = ["Book the train", "Rent two bikes", "Pack the camera"]
    var done: Set<Int> = [0, 1]
    var typed = ""
    var prompt: String?
    var words = SampleWords()

    var shareButton: CGRect {
        let width = max(70, DesktopCanvas.width(of: words.share, size: 15, weight: .medium) + 24)
        let page = Window.tripPlan.frame
        return CGRect(x: page.maxX - 24 - width, y: page.minY + 8, width: width, height: 30)
    }

    func frame(of window: Window) -> CGRect {
        let offset = offsets[window] ?? .zero
        return window.frame.offsetBy(dx: offset.x, dy: offset.y)
    }

    func frame(ofTask index: Int) -> CGRect {
        taskFrames[index]
    }

    var taskFrames: [CGRect] {
        let offset = offsets[.tripPlan] ?? .zero
        return rows(of: tasks).map { row in
            CGRect(
                x: Self.landscape.minX + offset.x,
                y: row.top - scroll + offset.y,
                width: Self
                    .taskIndent + (row.lines.map { DesktopCanvas.width(of: $0, size: Self.taskSize) }.max() ?? 0),
                height: row.height
            )
        }
    }

    var longestScroll: CGFloat {
        stayPicture.maxY + 28 - Window.tripPlan.frame.maxY
    }

    var lastLine: ClosedRange<CGFloat> {
        let row = rows(of: lines).last
        return (row?.top ?? Self.firstTask) ... (row?.bottom ?? Self.firstTask)
    }

    var caret: CGRect {
        let offset = offsets[.tripPlan] ?? .zero
        let row = rows(of: lines).last
        let line = shownPrompt == nil ? row?.lines.last ?? "" : ""
        return CGRect(
            x: Self.landscape.minX + Self.taskIndent + DesktopCanvas.width(of: line, size: Self.taskSize) + offset.x,
            y: (row?.bottom ?? Self.firstTask) - 24 - scroll + offset.y,
            width: 2,
            height: 24
        )
    }

    func place(at point: CGPoint) -> Place {
        if point.y < Self.menuBarHeight {
            return .menuBar
        }
        if Self.dock(in: Self.size, apps: DockIcon.all.count).contains(point) {
            return .dock
        }
        guard let window = order.last(where: { frame(of: $0).contains(point) }) else {
            return .wallpaper
        }
        let offset = offsets[window] ?? .zero
        let own = CGPoint(x: point.x - offset.x, y: point.y - offset.y)
        guard own.y >= window.frame.minY + Self.titleBarHeight else {
            let isButton = own.x < window.frame.minX + 78 || window == .tripPlan && shareButton.contains(own)
            return isButton ? .button(window) : .titleBar(window)
        }
        let task = window == .tripPlan ? taskFrames.firstIndex { $0.contains(point) } : nil
        return task.map(Place.task) ?? .page(window)
    }

    func image(pixels: CGSize) -> CGImage? {
        Self.image(pixels: pixels) { draw(on: $0, area: $1) }
    }

    static func image(pixels: CGSize, draw: (DesktopCanvas, CGSize) -> Void) -> CGImage? {
        let context = CGContext(
            data: nil,
            width: Int(pixels.width),
            height: Int(pixels.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: .picture,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
        guard let context else {
            return nil
        }
        let scale = pixels.height > pixels.width
            ? pixels.width / uprightWidth
            : min(pixels.width / size.width, pixels.height / size.height)
        context.translateBy(x: 0, y: pixels.height)
        context.scaleBy(x: scale, y: -scale)
        draw(DesktopCanvas(context: context), CGSize(width: pixels.width / scale, height: pixels.height / scale))
        return context.makeImage()
    }
}

private struct TaskRow {
    let lines: [String]
    let top: CGFloat
    let height: CGFloat

    var bottom: CGFloat {
        top + height
    }
}

private struct DockIcon {
    let top: UInt32
    let bottom: UInt32

    static let all = [
        Self(top: 0x4F9DF7, bottom: 0x1D5FD6), Self(top: 0xFDD75B, bottom: 0xF2A516),
        Self(top: 0x5FD37A, bottom: 0x1F9E4B), Self(top: 0xF7867E, bottom: 0xD9423F),
        Self(top: 0xB08BF5, bottom: 0x6C3FD1), Self(top: 0x63D6D9, bottom: 0x1794A5),
        Self(top: 0xE8EAF0, bottom: 0xA9AEBB)
    ]
    static let width: CGFloat = 50
    static let gap: CGFloat = 12
}

private extension SampleDesktop {
    static var landscape: CGRect {
        let frame = Window.tripPlan.frame
        return CGRect(x: frame.minX + 34, y: frame.minY + 70, width: frame.width - 68, height: 190)
    }

    static var firstTask: CGFloat {
        landscape.maxY + 104
    }

    static func dock(in area: CGSize, apps: Int) -> CGRect {
        let width = CGFloat(apps) * (DockIcon.width + DockIcon.gap) + DockIcon.gap
        return CGRect(x: (area.width - width) / 2, y: area.height - 78, width: width, height: DockIcon.width + 20)
    }

    var stayTop: CGFloat {
        max((rows(of: lines).last?.bottom ?? Self.firstTask) + 28, Window.tripPlan.frame.maxY + 8)
    }

    var stayPicture: CGRect {
        CGRect(x: Self.landscape.minX, y: stayTop + 70, width: Self.landscape.width, height: 190)
    }

    var shownPrompt: String? {
        typed.isEmpty && tasks.count < Self.mostTasks ? prompt : nil
    }

    var lines: [String] {
        typed.isEmpty ? tasks + [shownPrompt].compactMap(\.self) : tasks + [typed]
    }

    func rows(of lines: [String]) -> [TaskRow] {
        var top = Self.firstTask
        return lines.map { line in
            let wrapped = DesktopCanvas.lines(
                of: line,
                size: Self.taskSize,
                width: Self.landscape.width - Self.taskIndent
            )
            let row = TaskRow(lines: wrapped, top: top, height: 24 + CGFloat(wrapped.count - 1) * Self.lineHeight)
            top = row.bottom + Self.taskGap
            return row
        }
    }

    func draw(on canvas: DesktopCanvas, area: CGSize) {
        let isUpright = area.height > area.width
        let middle = CGPoint(x: (area.width - Self.size.width) / 2, y: (area.height - Self.size.height) / 2)
        drawWallpaper(canvas, area: area)
        for window in order {
            let place = isUpright ? window.uprightShift : middle
            let offset = offsets[window] ?? .zero
            canvas.context.saveGState()
            canvas.context.translateBy(x: place.x + offset.x, y: place.y + offset.y)
            drawFrame(of: window, on: canvas)
            switch window {
            case .photos: drawPhotos(on: canvas)
            case .budget: drawBudget(on: canvas)
            case .tripPlan: drawTripPlan(on: canvas)
            }
            canvas.context.restoreGState()
        }
        drawMenuBar(canvas, width: area.width, front: order.last.map(words.title) ?? "")
        drawDock(canvas, area: area, apps: isUpright ? 5 : 7)
    }
}

extension SampleDesktop {
    func drawWallpaper(_ canvas: DesktopCanvas, area: CGSize) {
        let all = CGRect(origin: .zero, size: area)
        canvas.fill(all, from: .rgb(0x1B2A6B), to: .rgb(0xF2A58E), endY: 0.92)
        let hills: [CGColor] = [.rgb(0x7C5BA6, 0.75), .rgb(0x4A4A9C, 0.85), .rgb(0x263B80, 0.95), .rgb(0x131F4F)]
        for (index, color) in hills.enumerated() {
            let level = CGFloat(index)
            canvas.hill(
                at: area.height * (0.58 + level * 0.114),
                height: 62 - level * 11,
                shift: level * 1.7,
                area: area,
                color
            )
        }
    }

    func drawMenuBar(_ canvas: DesktopCanvas, width: CGFloat, front: String) {
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: Self.menuBarHeight), .rgb(0x0B1230, 0.32))
        var x: CGFloat = 26
        for (index, title) in ([front] + words.menus).enumerated() {
            x += canvas.text(
                title,
                at: CGPoint(x: x, y: 7),
                size: 14,
                weight: index == 0 ? .bold : .medium,
                .rgb(0xFFFFFF)
            ) + 24
        }
        canvas.text(words.clock, at: CGPoint(x: width - 80, y: 7), size: 14, weight: .medium, .rgb(0xFFFFFF))
    }

    func drawDock(_ canvas: DesktopCanvas, area: CGSize, apps: Int) {
        let dock = Self.dock(in: area, apps: apps)
        canvas.fill(dock, .rgb(0xFFFFFF, 0.28), radius: 20)
        for (index, icon) in DockIcon.all.prefix(apps).enumerated() {
            let frame = CGRect(
                x: dock.minX + DockIcon.gap + CGFloat(index) * (DockIcon.width + DockIcon.gap),
                y: dock.minY + 10,
                width: DockIcon.width,
                height: DockIcon.width
            )
            canvas.icon(in: frame, from: .rgb(icon.top), to: .rgb(icon.bottom), glyph: index)
        }
    }
}

private extension SampleDesktop {
    func drawFrame(of window: Window, on canvas: DesktopCanvas) {
        canvas.shadowed(window.frame, radius: 14, .rgb(0xFBFBFD))
        canvas.windowButtons(at: CGPoint(x: window.frame.minX + 24, y: window.frame.minY + 23))
        canvas.text(
            words.title(of: window),
            at: CGPoint(x: window.frame.midX, y: window.frame.minY + 14),
            size: 15,
            weight: .semibold,
            .rgb(0x3A3A40),
            isCentered: true
        )
        canvas.fill(
            CGRect(
                x: window.frame.minX,
                y: window.frame.minY + Self.titleBarHeight,
                width: window.frame.width,
                height: 1
            ),
            .rgb(0xE4E4EA)
        )
    }

    func drawTripPlan(on canvas: DesktopCanvas) {
        canvas.fill(shareButton, .rgb(0xE9EBF1), radius: 8)
        canvas.text(
            words.share,
            at: CGPoint(x: shareButton.midX, y: shareButton.minY + 6),
            size: 15,
            weight: .medium,
            isCentered: true
        )
        canvas.context.saveGState()
        canvas.clip(to: Window.tripPlan.frame, below: Self.titleBarHeight + 1, radius: 14)
        canvas.context.translateBy(x: 0, y: -scroll)
        drawPage(on: canvas)
        canvas.context.restoreGState()
    }

    func drawPage(on canvas: DesktopCanvas) {
        let picture = Self.landscape
        let left = picture.minX
        canvas.landscape(in: picture, .sea)
        canvas.text(words.headline, at: CGPoint(x: left, y: picture.maxY + 20), size: 28, weight: .bold)
        canvas.text(words.detail, at: CGPoint(x: left, y: picture.maxY + 60), size: 16, .rgb(0x6A6A73))
        let rows = rows(of: lines)
        for (index, row) in rows.enumerated() {
            canvas.checkbox(at: CGPoint(x: left, y: row.top), isOn: done.contains(index) && index < tasks.count)
            let isPrompt = index == tasks.count && typed.isEmpty
            for (number, line) in row.lines.enumerated() {
                canvas.text(
                    line,
                    at: CGPoint(x: left + Self.taskIndent, y: row.top + CGFloat(number) * Self.lineHeight),
                    size: Self.taskSize,
                    isPrompt ? .rgb(0x9A9AA3) : .rgb(0x1C1C21)
                )
            }
        }
        canvas.text(words.stay, at: CGPoint(x: left, y: stayTop), size: 22, weight: .bold)
        canvas.text(words.stayDetail, at: CGPoint(x: left, y: stayTop + 34), size: 16, .rgb(0x6A6A73))
        canvas.landscape(in: stayPicture, .dusk)
    }

    func drawBudget(on canvas: DesktopCanvas) {
        let frame = Window.budget.frame
        let rows = Array(zip(words.expenses, [120, 380, 64, 150]))
        let colors: [CGColor] = [.rgb(0x3B82F6), .rgb(0x8B5CF6), .rgb(0x14B8A6), .rgb(0xF59E0B)]
        for (index, row) in rows.enumerated() {
            let y = frame.minY + 76 + CGFloat(index) * 62
            canvas.text(row.0, at: CGPoint(x: frame.minX + 34, y: y), size: 18, weight: .medium)
            canvas.fill(CGRect(x: frame.minX + 130, y: y + 3, width: 300, height: 16), .rgb(0xEEF0F4), radius: 8)
            canvas.fill(
                CGRect(x: frame.minX + 130, y: y + 3, width: 300 * CGFloat(row.1) / 400, height: 16),
                colors[index],
                radius: 8
            )
            canvas.text("$\(row.1)", at: CGPoint(x: frame.minX + 456, y: y), size: 18, .rgb(0x55555E))
        }
        canvas.fill(
            CGRect(x: frame.minX + 34, y: frame.minY + 330, width: frame.width - 68, height: 1),
            .rgb(0xE4E4EA)
        )
        canvas.text(words.total, at: CGPoint(x: frame.minX + 34, y: frame.minY + 352), size: 22, weight: .bold)
        canvas.text("$714", at: CGPoint(x: frame.minX + 448, y: frame.minY + 352), size: 22, weight: .bold)
    }

    func drawPhotos(on canvas: DesktopCanvas) {
        let frame = Window.photos.frame
        let cell = CGSize(width: 156, height: 156)
        for (index, scene) in DesktopCanvas.Scene.allCases.enumerated() {
            let column = CGFloat(index % 3)
            let row = CGFloat(index / 3)
            let origin = CGPoint(
                x: frame.minX + 24 + column * (cell.width + 17),
                y: frame.minY + 68 + row * (cell.height + 17)
            )
            canvas.landscape(in: CGRect(origin: origin, size: cell), scene)
        }
    }
}
