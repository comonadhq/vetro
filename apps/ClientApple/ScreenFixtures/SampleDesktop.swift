#if DEBUG
    import CoreGraphics
    import CoreText
    import Foundation

    struct SampleDesktop {
        enum Window: CaseIterable, Sendable {
            case photos
            case budget
            case tripPlan

            var title: String {
                switch self {
                case .photos: "Photos"
                case .budget: "Budget"
                case .tripPlan: "Trip Plan"
                }
            }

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

        static let size = CGSize(width: 1200, height: 750)
        private static let uprightWidth: CGFloat = 644
        static let shareButton = CGRect(
            x: Window.tripPlan.frame.maxX - 94,
            y: Window.tripPlan.frame.minY + 8,
            width: 70,
            height: 30
        )
        private static let taskSize: CGFloat = 20
        private static let taskIndent: CGFloat = 36

        var order = Window.allCases
        var tasks = ["Book the train", "Rent two bikes", "Pack the camera"]
        var doneTasks = 2
        var typed = ""
        var scene = Scene.windows

        func frame(ofTask index: Int) -> CGRect {
            CGRect(
                origin: Self.place(ofTask: index),
                size: CGSize(
                    width: Self.taskIndent + DesktopCanvas.width(of: tasks[index], size: Self.taskSize),
                    height: 24
                )
            )
        }

        private static var landscape: CGRect {
            let frame = Window.tripPlan.frame
            return CGRect(x: frame.minX + 34, y: frame.minY + 70, width: frame.width - 68, height: 190)
        }

        private static func place(ofTask index: Int) -> CGPoint {
            CGPoint(x: landscape.minX, y: landscape.maxY + 104 + CGFloat(index) * 42)
        }

        func draw(in context: CGContext, pixels: CGSize) {
            let isUpright = pixels.height > pixels.width
            let scale = isUpright
                ? pixels.width / Self.uprightWidth
                : min(pixels.width / Self.size.width, pixels.height / Self.size.height)
            let area = CGSize(width: pixels.width / scale, height: pixels.height / scale)
            let middle = CGPoint(x: (area.width - Self.size.width) / 2, y: (area.height - Self.size.height) / 2)
            context.saveGState()
            context.translateBy(x: 0, y: pixels.height)
            context.scaleBy(x: scale, y: -scale)
            let canvas = DesktopCanvas(context: context)
            defer { context.restoreGState() }
            guard scene != .walk else {
                drawWalk(on: canvas, area: area)
                return
            }
            drawWallpaper(canvas, area: area)
            for window in scene == .drawing ? [] : order {
                let shift = isUpright ? window.uprightShift : middle
                context.saveGState()
                context.translateBy(x: shift.x, y: shift.y)
                drawFrame(of: window, on: canvas)
                switch window {
                case .photos: drawPhotos(on: canvas)
                case .budget: drawBudget(on: canvas)
                case .tripPlan: drawTripPlan(on: canvas)
                }
                context.restoreGState()
            }
            if scene == .drawing {
                drawDrawing(on: canvas, area: area)
            }
            drawMenuBar(canvas, width: area.width)
            drawDock(canvas, area: area, apps: isUpright ? 5 : 7)
        }

        func image(pixels: CGSize) -> CGImage? {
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
            draw(in: context, pixels: pixels)
            return context.makeImage()
        }
    }

    private extension SampleDesktop {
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

        func drawFrame(of window: Window, on canvas: DesktopCanvas) {
            canvas.shadowed(window.frame, radius: 14, .rgb(0xFBFBFD))
            canvas.windowButtons(at: CGPoint(x: window.frame.minX + 24, y: window.frame.minY + 23))
            canvas.text(
                window.title,
                at: CGPoint(x: window.frame.midX, y: window.frame.minY + 14),
                size: 15,
                weight: .semibold,
                .rgb(0x3A3A40),
                isCentered: true
            )
            canvas.fill(
                CGRect(x: window.frame.minX, y: window.frame.minY + 46, width: window.frame.width, height: 1),
                .rgb(0xE4E4EA)
            )
        }

        func drawTripPlan(on canvas: DesktopCanvas) {
            let picture = Self.landscape
            let left = picture.minX
            canvas.fill(Self.shareButton, .rgb(0xE9EBF1), radius: 8)
            canvas.text(
                "Share",
                at: CGPoint(x: Self.shareButton.midX, y: Self.shareButton.minY + 6),
                size: 15,
                weight: .medium,
                isCentered: true
            )
            canvas.landscape(in: picture, .sea)
            canvas.text("Four days by the sea", at: CGPoint(x: left, y: picture.maxY + 20), size: 28, weight: .bold)
            canvas.text(
                "Leave on Friday morning, back on Monday night.",
                at: CGPoint(x: left, y: picture.maxY + 60),
                size: 16,
                .rgb(0x6A6A73)
            )
            let lines = typed.isEmpty ? tasks : tasks + [typed]
            for (index, line) in lines.enumerated() {
                let place = Self.place(ofTask: index)
                canvas.checkbox(at: place, isOn: index < doneTasks)
                canvas.text(line, at: CGPoint(x: place.x + Self.taskIndent, y: place.y), size: Self.taskSize)
            }
        }

        func drawBudget(on canvas: DesktopCanvas) {
            let frame = Window.budget.frame
            let rows = [("Train", 120), ("Hotel", 380), ("Bikes", 64), ("Food", 150)]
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
            canvas.text("Total", at: CGPoint(x: frame.minX + 34, y: frame.minY + 352), size: 22, weight: .bold)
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

        func drawMenuBar(_ canvas: DesktopCanvas, width: CGFloat) {
            canvas.fill(CGRect(x: 0, y: 0, width: width, height: 30), .rgb(0x0B1230, 0.32))
            var x: CGFloat = 26
            let front = scene == .drawing ? "Drawing" : order.last?.title ?? ""
            for (index, title) in [front, "File", "Edit", "View", "Window", "Help"].enumerated() {
                x += canvas.text(
                    title,
                    at: CGPoint(x: x, y: 7),
                    size: 14,
                    weight: index == 0 ? .bold : .medium,
                    .rgb(0xFFFFFF)
                ) + 24
            }
            canvas.text("Fri 9:41", at: CGPoint(x: width - 80, y: 7), size: 14, weight: .medium, .rgb(0xFFFFFF))
        }

        func drawDock(_ canvas: DesktopCanvas, area: CGSize, apps: Int) {
            let all: [(UInt32, UInt32)] = [
                (0x4F9DF7, 0x1D5FD6), (0xFDD75B, 0xF2A516), (0x5FD37A, 0x1F9E4B), (0xF7867E, 0xD9423F),
                (0xB08BF5, 0x6C3FD1), (0x63D6D9, 0x1794A5), (0xE8EAF0, 0xA9AEBB)
            ]
            let colors = all.prefix(apps)
            let icon: CGFloat = 50
            let width = CGFloat(colors.count) * (icon + 12) + 12
            let dock = CGRect(x: (area.width - width) / 2, y: area.height - 78, width: width, height: icon + 20)
            canvas.fill(dock, .rgb(0xFFFFFF, 0.28), radius: 20)
            for (index, pair) in colors.enumerated() {
                let frame = CGRect(
                    x: dock.minX + 12 + CGFloat(index) * (icon + 12),
                    y: dock.minY + 10,
                    width: icon,
                    height: icon
                )
                canvas.icon(in: frame, from: .rgb(pair.0), to: .rgb(pair.1), glyph: index)
            }
        }
    }
#endif
