#if DEBUG
    import CoreGraphics

    extension SampleDesktop {
        enum Scene {
            case windows
            case walk
            case drawing
        }

        func image(of scene: Scene, pixels: CGSize) -> CGImage? {
            switch scene {
            case .windows: image(pixels: pixels)
            case .walk: Self.image(pixels: pixels) { drawWalk(on: $0, area: $1) }
            case .drawing: Self.image(pixels: pixels) { drawDrawingApp(on: $0, area: $1) }
            }
        }

        private func drawDrawingApp(on canvas: DesktopCanvas, area: CGSize) {
            drawWallpaper(canvas, area: area)
            drawDrawing(on: canvas, area: area)
            drawMenuBar(canvas, width: area.width, front: "Drawing")
            drawDock(canvas, area: area, apps: area.height > area.width ? 5 : 7)
        }

        func drawWalk(on canvas: DesktopCanvas, area: CGSize) {
            let (width, height) = (area.width, area.height)
            canvas.fill(CGRect(origin: .zero, size: area), from: .rgb(0x5FAEE6), to: .rgb(0xFFE9CC), endY: 0.62)
            canvas.circle(center: CGPoint(x: width * 0.24, y: height * 0.22), radius: 44, .rgb(0xFFFFFF, 0.9))
            canvas.hill(at: height * 0.5, height: 62, shift: 0.4, area: area, .rgb(0x9DB4D3))
            canvas.hill(at: height * 0.56, height: 44, shift: 2.2, area: area, .rgb(0x7594B4))
            canvas.fill(
                CGRect(x: 0, y: height * 0.6, width: width, height: height * 0.4),
                from: .rgb(0x4E9CC4),
                to: .rgb(0x2B6F9C)
            )
            let ground = height * 0.7
            canvas.hill(at: ground, height: 30, shift: 3.4, area: area, .rgb(0x6FAE62))
            canvas.lighthouse(at: CGPoint(x: width * 0.57, y: ground + 8), height: height * 0.24)
            canvas.hill(at: height * 0.8, height: 24, shift: 5, area: area, .rgb(0x4F9150))
            canvas.path(
                from: CGPoint(x: width * 0.42, y: height),
                to: CGPoint(x: width * 0.57, y: ground + 14),
                width: 260
            )
            for (x, y, size) in [
                (0.1, 0.9, 190.0),
                (0.19, 0.84, 130),
                (0.86, 0.92, 210),
                (0.76, 0.83, 120),
                (0.94, 0.82, 110)
            ] {
                canvas.pine(at: CGPoint(x: width * x, y: height * y), height: size)
            }
            let sign = CGRect(x: width / 2 - 130, y: 30, width: 260, height: 42)
            canvas.fill(sign, .rgb(0x10243A, 0.5), radius: 21)
            canvas.text(
                "Lighthouse, 240 m",
                at: CGPoint(x: sign.midX, y: sign.minY + 11),
                size: 17,
                weight: .semibold,
                .rgb(0xFFFFFF),
                isCentered: true
            )
        }

        func drawDrawing(on canvas: DesktopCanvas, area: CGSize) {
            let paper = CGRect(x: 40, y: 54, width: area.width - 80, height: area.height - 150)
            canvas.shadowed(paper, radius: 14, .rgb(0xFFFFFF))
            canvas.fill(
                CGRect(x: paper.minX, y: paper.minY, width: 74, height: paper.height),
                .rgb(0xF1F2F6),
                radius: 14
            )
            for (index, color) in [UInt32(0x1C1C21), 0x1D6FA8, 0x4FA6CF, 0xF59E0B, 0xDD8A4C, 0x4E8F68].enumerated() {
                let center = CGPoint(x: paper.minX + 37, y: paper.minY + 84 + CGFloat(index) * 54)
                canvas.circle(center: center, radius: index == 1 ? 19 : 15, .rgb(color))
            }
            canvas.windowButtons(at: CGPoint(x: paper.minX + 16, y: paper.minY + 23))
            let sea = CGRect(
                x: paper.minX + 120,
                y: paper.minY + 40,
                width: paper.width - 170,
                height: paper.height - 80
            )
            canvas.circle(
                center: CGPoint(x: sea.minX + sea.width * 0.72, y: sea.minY + 90),
                radius: 52,
                .rgb(0xF59E0B, 0.9)
            )
            let waves = [
                Wave(level: 0.42, height: 46, width: 9, color: 0x4E8F68),
                Wave(level: 0.6, height: 26, width: 13, color: 0x4FA6CF),
                Wave(level: 0.76, height: 22, width: 16, color: 0x1D6FA8),
                Wave(level: 0.92, height: 18, width: 12, color: 0x1C1C21)
            ]
            for (index, wave) in waves.enumerated() {
                canvas
                    .brush(
                        from: sea.minX,
                        to: sea.maxX - CGFloat(index) * 60,
                        widest: wave.width,
                        .rgb(wave.color)
                    ) { x in
                        sea.minY + sea.height * wave.level - sin(x / 92 + CGFloat(index) * 1.4) * wave.height
                    }
            }
        }
    }

    private struct Wave {
        let level: CGFloat
        let height: CGFloat
        let width: CGFloat
        let color: UInt32
    }

    private extension DesktopCanvas {
        func shape(_ points: [CGPoint], _ color: CGColor) {
            context.beginPath()
            context.addLines(between: points)
            context.closePath()
            context.setFillColor(color)
            context.fillPath()
        }

        func lighthouse(at foot: CGPoint, height: CGFloat) {
            let half = height * 0.13
            let level = { (share: CGFloat, width: CGFloat) in
                [
                    CGPoint(x: foot.x - width, y: foot.y - height * share),
                    CGPoint(x: foot.x + width, y: foot.y - height * share)
                ]
            }
            for step in 0 ..< 4 {
                let (low, high) = (CGFloat(step) * 0.2, CGFloat(step + 1) * 0.2)
                let edges = level(low, half * (1 - low * 0.4)) + level(high, half * (1 - high * 0.4)).reversed()
                shape(edges, step.isMultiple(of: 2) ? .rgb(0xFFFFFF) : .rgb(0xD75A4A))
            }
            fill(
                CGRect(x: foot.x - half * 0.5, y: foot.y - height * 0.91, width: half, height: height * 0.11),
                .rgb(0xFFE08A)
            )
            shape(level(0.91, half * 0.75) + [CGPoint(x: foot.x, y: foot.y - height)], .rgb(0x3A4660))
        }

        func path(from near: CGPoint, to far: CGPoint, width: CGFloat) {
            context.beginPath()
            context.move(to: CGPoint(x: near.x - width / 2, y: near.y))
            let middle = CGPoint(x: far.x + 70, y: (near.y + far.y) / 2)
            context.addQuadCurve(to: far, control: CGPoint(x: middle.x - width * 0.2, y: middle.y))
            context.addQuadCurve(
                to: CGPoint(x: near.x + width / 2, y: near.y),
                control: CGPoint(x: middle.x + width * 0.2, y: middle.y)
            )
            context.closePath()
            context.setFillColor(.rgb(0xE2C894))
            context.fillPath()
        }

        func pine(at foot: CGPoint, height: CGFloat) {
            fill(
                CGRect(
                    x: foot.x - height * 0.03,
                    y: foot.y - height * 0.12,
                    width: height * 0.06,
                    height: height * 0.12
                ),
                .rgb(0x6B4A2F)
            )
            for step in 0 ..< 3 {
                let (low, wide) = (0.1 + CGFloat(step) * 0.24, 0.27 - CGFloat(step) * 0.06)
                shape(
                    [
                        CGPoint(x: foot.x - height * wide, y: foot.y - height * low),
                        CGPoint(x: foot.x + height * wide, y: foot.y - height * low),
                        CGPoint(x: foot.x, y: foot.y - height * (low + 0.42))
                    ],
                    .rgb([UInt32(0x24543A), 0x2C6445, 0x357550][step])
                )
            }
        }

        func brush(from start: CGFloat, to end: CGFloat, widest: CGFloat, _ color: CGColor, y: (CGFloat) -> CGFloat) {
            for x in stride(from: start, through: end, by: 1.5) {
                let share = (x - start) / (end - start)
                let pressure = sin(share * .pi) * (0.65 + 0.35 * sin(x / 41))
                circle(center: CGPoint(x: x, y: y(x)), radius: max(1, widest * pressure), color)
            }
        }
    }
#endif
