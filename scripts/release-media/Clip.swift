import CoreGraphics
import Foundation

enum ClipShape: String, CaseIterable {
    case wide
    case narrow

    var size: CGSize {
        self == .wide ? CGSize(width: 1280, height: 800) : CGSize(width: 720, height: 1080)
    }

    var typingDevice: Device {
        self == .wide ? .pad : .phone
    }

    func frame(_ device: Device, screenAspect: CGFloat) -> DeviceFrame {
        switch (self, device) {
        case (.wide, .phone):
            DeviceFrame(.phone, width: 452, screenAspect: screenAspect, middle: 930, top: 58)
        case (.wide, .pad):
            DeviceFrame(.pad, width: 936, screenAspect: screenAspect, middle: 640, top: 122)
        case (.narrow, _):
            DeviceFrame(.phone, width: 424, screenAspect: screenAspect, middle: 360, top: 144)
        }
    }
}

struct ClipScreens {
    let start: Still
    let point: SessionStill
    let type: SessionStill
    let full: SessionStill

    init(shelf: ScreenShelf, shape: ClipShape, look: Look) throws {
        start = try shelf.still("lobby", .phone, look)
        point = try shelf.session("workspace-split-touch", .phone, look)
        type = try shelf.session("workspace-split-touch-keyboard", shape.typingDevice, look)
        full = try shelf.session("workspace-full-touch", shape.typingDevice, look)
    }
}

struct Clip {
    static let seconds = 18.0
    static let framesPerSecond = 30
    static let task = "Buy sun cream"

    private static let open = 2.6
    private static let click = 6.7
    private static let turn = 8.4
    private static let firstKey = 9.5
    private static let keyPause = 0.21
    private static let window = 13.3
    private static let end = 17.4

    let shape: ClipShape
    let look: Look
    let screens: ClipScreens
    let backdrop: CGImage
    let painter = SessionPainter()

    init(shape: ClipShape, look: Look, screens: ClipScreens) throws {
        self.shape = shape
        self.look = look
        self.screens = screens
        let phone = shape.frame(.phone, screenAspect: screens.point.overlay.aspect)
        backdrop = try Stage.image(size: shape.size, look: look) { stage in
            stage.backdrop(glowAt: CGPoint(x: phone.body.midX, y: stage.size.height * 0.45))
        }
    }

    func draw(at time: Double, on stage: Stage) throws {
        let phone = shape.frame(.phone, screenAspect: screens.point.overlay.aspect)
        let pad = shape.frame(shape.typingDevice, screenAspect: screens.type.overlay.aspect)
        stage.draw(backdrop, in: CGRect(origin: .zero, size: stage.size))
        let isTyping = time >= Self.turn && time < Self.end
        let shown = isTyping
            ? progress(time, from: Self.turn, for: 0.35) * (1 - progress(time, from: Self.end - 0.3, for: 0.3))
            : max(1 - progress(time, from: Self.turn - 0.3, for: 0.3), progress(time, from: Self.end, for: 0.35))
        if shape.typingDevice == .phone {
            try stage.device(phone) { stage in
                stage.canvas.fill(phone.screen, .rgb(0))
                try faded(shown, on: stage) { stage in
                    try drawScreen(at: time, isTyping: isTyping, in: phone, on: stage)
                }
            }
        } else {
            try faded(shown, on: stage) { stage in
                let frame = isTyping ? pad : phone
                try stage.device(frame) { try drawScreen(at: time, isTyping: isTyping, in: frame, on: $0) }
            }
        }
        writeCaption(at: time, on: stage)
    }

    private func drawScreen(at time: Double, isTyping: Bool, in frame: DeviceFrame, on stage: Stage) throws {
        if isTyping {
            try drawTyping(at: time, in: frame, on: stage)
        } else {
            try drawPhone(at: time, in: frame, on: stage)
        }
    }

    private func drawPhone(at time: Double, in frame: DeviceFrame, on stage: Stage) throws {
        let opened = time < Self.end ? progress(time, from: Self.open, for: 0.4) : 0
        if opened < 1 {
            stage.draw(screens.start.image, in: frame.screen)
            let mac = try frame.point(screens.start.place("lobby.mac"), x: 0.4, y: 0.4)
            let strength = pulse(time, around: Self.open - 0.1, for: 0.7)
            stage.touch(at: mac, radius: frame.screen.width * 0.06, strength: strength)
        }
        if opened > 0 {
            try faded(opened, on: stage) { try drawPointing(at: time, in: frame, on: $0) }
        }
    }

    private func drawPointing(at time: Double, in frame: DeviceFrame, on stage: Stage) throws {
        let moved = progress(time, from: 4.2, for: 2.1)
        var view = MacView()
        view.desktop.order = time < Self.click ? [.photos, .tripPlan, .budget] : [.photos, .budget, .tripPlan]
        view.arrow = CGPoint(x: 930 - 540 * moved, y: 590 - 250 * moved)
        try painter.draw(screens.point, named: "point", showing: view, in: frame, on: stage)
        let below = screens.point.picture.maxY + (1 - screens.point.picture.maxY) * 0.5
        let finger = CGPoint(
            x: frame.screen.minX + frame.screen.width * (0.72 - 0.36 * moved),
            y: frame.screen.minY + frame.screen.height * (below + 0.05 - 0.08 * moved)
        )
        let isDown = progress(time, from: 3.8, for: 0.3) * (1 - progress(time, from: Self.click + 0.25, for: 0.3))
        let press = pulse(time, around: Self.click, for: 0.3)
        stage.trackpad(
            under: finger,
            in: frame.rect(screens.point.trackpad),
            pointSize: frame.pointSize,
            strength: isDown * (1 - 0.3 * press)
        )
    }

    private func drawTyping(at time: Double, in frame: DeviceFrame, on stage: Stage) throws {
        let opened = progress(time, from: Self.window, for: 0.9)
        var view = MacView()
        view.desktop.order = [.photos, .budget, .tripPlan]
        let count = Int(((time - Self.firstKey) / Self.keyPause).rounded(.down)) + 1
        view.desktop.typed = String(Self.task.prefix(max(0, count)))
        view.windowShare = opened
        guard opened > 0 else {
            try painter.draw(screens.type, named: "type", showing: view, in: frame, on: stage)
            try drawKey(at: time, in: frame, on: stage)
            return
        }
        stage.canvas.fill(frame.screen, .rgb(0))
        try faded(1 - min(1, opened * 2), on: stage) { stage in
            try painter.draw(screens.type, named: "type", showing: view, in: frame, on: stage)
        }
        let (small, large) = (frame.rect(screens.type.picture), frame.screen)
        let place = CGRect(
            x: small.minX + (large.minX - small.minX) * opened,
            y: small.minY + (large.minY - small.minY) * opened,
            width: small.width + (large.width - small.width) * opened,
            height: small.height + (large.height - small.height) * opened
        )
        try painter.draw(view, in: place, on: stage)
        let button = try frame.rect(screens.full.overlay.place("workspace.toolButton"))
        try faded(opened, on: stage) { stage in
            stage.context.saveGState()
            stage.context.addEllipse(in: button)
            stage.context.clip()
            try painter.drawOverlay(of: screens.full, named: "full", in: frame, on: stage)
            stage.context.restoreGState()
        }
    }

    private func drawKey(at time: Double, in frame: DeviceFrame, on stage: Stage) throws {
        let position = (time - Self.firstKey) / Self.keyPause
        let index = Int(position.rounded(.down))
        guard position >= 0, index < Self.task.count else {
            return
        }
        let letter = Self.task[Self.task.index(Self.task.startIndex, offsetBy: index)]
        let name = letter == " " ? "space" : letter.lowercased()
        let key = try frame.rect(screens.type.overlay.place("workspace.key.\(name)"))
        let strength = 1 - CGFloat(position - position.rounded(.down)) * 0.6
        stage.canvas.fill(key, .rgb(0x3B82F6, 0.55 * strength), radius: min(key.width, key.height) * 0.16)
    }

    private func writeCaption(at time: Double, on stage: Stage) {
        for (index, caption) in Story.clip.enumerated() {
            let start = [0, Self.open + 0.3, Self.turn, Self.window + 0.2][index]
            let stop = [Self.open, Self.turn - 0.3, Self.window - 0.1, Self.end - 0.3][index]
            let shown = index == 0
                ? max(1 - progress(time, from: stop, for: 0.3), progress(time, from: Self.end, for: 0.35))
                : progress(time, from: start, for: 0.35) * (1 - progress(time, from: stop, for: 0.3))
            guard shown > 0 else {
                continue
            }
            let lines = shape == .narrow || index < 2 ? caption : [caption.joined(separator: " ")]
            stage.write(lines, at: captionPlace(index), style: captionStyle(index), alpha: shown)
        }
    }

    private func captionPlace(_ index: Int) -> CGPoint {
        switch shape {
        case .narrow: CGPoint(x: 360, y: 34)
        case .wide where index < 2: CGPoint(x: 92, y: 318)
        case .wide: CGPoint(x: 640, y: 42)
        }
    }

    private func captionStyle(_ index: Int) -> TextStyle {
        switch shape {
        case .narrow: TextStyle(size: 38, isCentered: true)
        case .wide where index < 2: TextStyle(size: 58)
        case .wide: TextStyle(size: 40, isCentered: true)
        }
    }

    private func faded(_ alpha: CGFloat, on stage: Stage, draw: (Stage) throws -> Void) throws {
        guard alpha > 0 else {
            return
        }
        guard alpha < 1 else {
            try draw(stage)
            return
        }
        stage.context.saveGState()
        stage.context.setAlpha(alpha)
        stage.context.beginTransparencyLayer(auxiliaryInfo: nil)
        try draw(stage)
        stage.context.endTransparencyLayer()
        stage.context.restoreGState()
    }

    private func progress(_ time: Double, from start: Double, for length: Double) -> CGFloat {
        let share = min(1, max(0, (time - start) / length))
        return CGFloat(share * share * (3 - 2 * share))
    }

    private func pulse(_ time: Double, around middle: Double, for length: Double) -> CGFloat {
        let away = abs(time - middle) / (length / 2)
        return away >= 1 ? 0 : CGFloat(1 - away * away)
    }
}
