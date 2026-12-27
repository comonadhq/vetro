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
        case (.wide, .phone), (.wide, .duo):
            DeviceFrame(.phone, width: 452, screenAspect: screenAspect, middle: 930, top: 58)
        case (.wide, .pad):
            DeviceFrame(.pad, width: 936, screenAspect: screenAspect, middle: 640, top: 122)
        case (.narrow, _):
            DeviceFrame(.phone, width: 424, screenAspect: screenAspect, middle: 360, top: 144)
        }
    }

    func wholePhone(screenAspect: CGFloat) -> DeviceFrame {
        self == .wide
            ? DeviceFrame(.phone, width: 346, screenAspect: screenAspect, middle: 930, top: 34)
            : frame(.phone, screenAspect: screenAspect)
    }

    var widgetFrame: (middle: CGPoint, width: CGFloat) {
        self == .wide ? (CGPoint(x: 930, y: 400), 500) : (CGPoint(x: 360, y: 560), 600)
    }
}

struct ClipScreens {
    let start: Still
    let point: SessionStill
    let type: SessionStill
    let keys: SessionStill
    let request: SessionStill
    let command: SessionStill
    let widget: CGImage
    let space: Still

    init(shelf: ScreenShelf, shape: ClipShape, look: Look) throws {
        start = try shelf.still("lobby", .phone, look)
        point = try shelf.session("workspace-split-touch", .phone, look)
        type = try shelf.session("workspace-split-touch-keyboard", shape.typingDevice, look)
        keys = try shelf.session("workspace-split", .phone, look)
        request = try shelf.session("approval-command-strip", .phone, look)
        command = try shelf.session("approval-command", .phone, look)
        widget = try shelf.still("mac-status-home", .phone, look).part("status.medium")
        space = try shelf.still("free-up-space-home", .phone, look)
    }
}

struct Clip {
    static let seconds = 19.0
    static let framesPerSecond = 30
    static let task = "Buy sun cream"

    private enum Part: Int, CaseIterable {
        case control
        case type
        case ask
        case widget
        case space

        var begin: Double {
            switch self {
            case .control: Clip.backToStart - Clip.seconds
            case .type: 6
            case .ask: 9.8
            case .widget: 14
            case .space: 15.9
            }
        }

        var end: Double {
            self == .space ? Clip.backToStart : neighbour(1).begin
        }

        func neighbour(_ step: Int) -> Part {
            let count = Part.allCases.count
            return Part.allCases[(rawValue + step + count) % count]
        }
    }

    private static let backToStart = 18.4
    private static let fadeIn = 0.35
    private static let fadeOut = 0.3
    private static let open = 2.2
    private static let click = 5.2
    private static let firstKey = 6.6
    private static let keyPause = 0.21
    private static let request = 10.3
    private static let review = 11.6
    private static let approve = 13.3
    private static let clean = 15.4
    private static let captions = [
        (from: Part.control.begin, until: open),
        (from: open + 0.3, until: Part.control.end - fadeOut),
        (from: Part.type.begin, until: Part.type.end - fadeOut),
        (from: Part.ask.begin, until: Part.ask.end - fadeOut),
        (from: Part.widget.begin, until: Part.space.end - fadeOut)
    ]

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

    func draw(at clock: Double, on stage: Stage) throws {
        let time = clock < Self.backToStart ? clock : clock - Self.seconds
        stage.draw(backdrop, in: CGRect(origin: .zero, size: stage.size))
        if let part = Part.allCases.last(where: { time >= $0.begin }) {
            try draw(part, at: time, on: stage)
        }
        writeCaptions(at: time, on: stage)
    }

    private func draw(_ part: Part, at time: Double, on stage: Stage) throws {
        let begun = progress(time, from: part.begin, for: Self.fadeIn)
        let ended = progress(time, from: part.end - Self.fadeOut, for: Self.fadeOut)
        let (before, after) = (part.neighbour(-1), part.neighbour(1))
        guard let frame = frame(of: part) else {
            try faded(begun * (1 - ended), on: stage) { drawWidget(at: time, on: $0) }
            return
        }
        let continues = self.frame(of: before)?.body == frame.body
        let leaves = self.frame(of: after)?.body != frame.body
        try faded((continues ? 1 : begun) * (leaves ? 1 - ended : 1), on: stage) { stage in
            try stage.device(frame) { stage in
                if continues, begun < 1 {
                    try drawScreen(of: before, at: before.end, in: frame, on: stage)
                }
                try faded(continues ? begun : 1, on: stage) { try drawScreen(of: part, at: time, in: frame, on: $0) }
            }
        }
    }

    private func frame(of part: Part) -> DeviceFrame? {
        switch part {
        case .control, .space: shape.frame(.phone, screenAspect: screens.point.overlay.aspect)
        case .type: shape.frame(shape.typingDevice, screenAspect: screens.type.overlay.aspect)
        case .ask: shape.wholePhone(screenAspect: screens.point.overlay.aspect)
        case .widget: nil
        }
    }

    private func drawScreen(of part: Part, at time: Double, in frame: DeviceFrame, on stage: Stage) throws {
        switch part {
        case .control: try drawControl(at: time, in: frame, on: stage)
        case .type: try drawTyping(at: time, in: frame, on: stage)
        case .ask: try drawRequest(at: time, in: frame, on: stage)
        case .space: stage.draw(screens.space.image, in: frame.screen)
        case .widget: break
        }
    }

    private func drawControl(at time: Double, in frame: DeviceFrame, on stage: Stage) throws {
        let opened = progress(time, from: Self.open, for: 0.4)
        if opened < 1 {
            stage.draw(screens.start.image, in: frame.screen)
            let mac = try frame.point(screens.start.place("lobby.mac"), x: 0.4, y: 0.4)
            stage.touch(at: mac, radius: frame.fingerRadius, strength: pulse(time, around: Self.open - 0.1, for: 0.7))
        }
        if opened > 0 {
            try faded(opened, on: stage) { try drawPointing(at: time, in: frame, on: $0) }
        }
    }

    private func drawPointing(at time: Double, in frame: DeviceFrame, on stage: Stage) throws {
        let moved = progress(time, from: 3, for: 1.9)
        var view = MacView()
        view.desktop.order = time < Self.click ? [.photos, .tripPlan, .budget] : [.photos, .budget, .tripPlan]
        view.arrow = CGPoint(x: 930 - 540 * moved, y: 590 - 250 * moved)
        try painter.draw(screens.point, named: "point", showing: view, in: frame, on: stage)
        let below = screens.point.picture.maxY + (1 - screens.point.picture.maxY) * 0.5
        let finger = CGPoint(
            x: frame.screen.minX + frame.screen.width * (0.72 - 0.36 * moved),
            y: frame.screen.minY + frame.screen.height * (below + 0.05 - 0.08 * moved)
        )
        let isDown = progress(time, from: 2.7, for: 0.3) * (1 - progress(time, from: Self.click + 0.2, for: 0.25))
        stage.trackpad(
            under: finger,
            in: frame.rect(screens.point.trackpad),
            pointSize: frame.pointSize,
            strength: isDown * (1 - 0.3 * pulse(time, around: Self.click, for: 0.3))
        )
    }

    private func drawTyping(at time: Double, in frame: DeviceFrame, on stage: Stage) throws {
        let count = Int(((time - Self.firstKey) / Self.keyPause).rounded(.down)) + 1
        let view = desktop(typed: String(Self.task.prefix(max(0, count))))
        try painter.draw(screens.type, named: "type", showing: view, in: frame, on: stage)
        try drawKey(at: time, in: frame, on: stage)
    }

    private func drawRequest(at time: Double, in frame: DeviceFrame, on stage: Stage) throws {
        let opened = progress(time, from: Self.review + 0.15, for: 0.4)
        let asked = progress(time, from: Self.request, for: 0.4) * (1 - opened)
        try painter.draw(screens.keys, named: "keys", showing: desktop(typed: Self.task), in: frame, on: stage)
        try faded(asked, on: stage) { try painter.drawOverlay(of: screens.request, named: "ask", in: frame, on: $0) }
        try faded(opened, on: stage) {
            try painter.drawOverlay(of: screens.command, named: "command", in: frame, on: $0)
        }
        for (place, still, moment) in [
            ("approval.review", screens.request, Self.review),
            ("approval.approve", screens.command, Self.approve)
        ] {
            try stage.touch(
                at: frame.point(still.overlay.place(place)),
                radius: frame.fingerRadius,
                strength: pulse(time, around: moment, for: 0.6)
            )
        }
    }

    private func drawWidget(at time: Double, on stage: Stage) {
        let (middle, width) = shape.widgetFrame
        let height = width * CGFloat(screens.widget.height) / CGFloat(screens.widget.width)
        let place = CGRect(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height)
        stage.widget(screens.widget, in: place, radius: width * Stage.widgetRadiusShare)
        stage.touch(
            at: CGPoint(x: place.minX + width * 0.78, y: place.minY + height * 0.82),
            radius: width * 0.045,
            strength: pulse(time, around: Self.clean, for: 0.6)
        )
    }

    private func desktop(typed: String) -> MacView {
        var view = MacView()
        view.desktop.order = [.photos, .budget, .tripPlan]
        view.desktop.typed = typed
        return view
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

    private func writeCaptions(at time: Double, on stage: Stage) {
        for (index, (words, times)) in zip(Story.clip, Self.captions).enumerated() {
            let shown = progress(time, from: times.from, for: Self.fadeIn)
                * (1 - progress(time, from: times.until, for: Self.fadeOut))
            guard shown > 0 else {
                continue
            }
            let isOnTop = shape == .wide && index == 2
            stage.write(
                isOnTop ? [words.joined(separator: " ")] : words,
                at: isOnTop ? CGPoint(x: 640, y: 42) : shape == .wide ? CGPoint(x: 92, y: 318) : CGPoint(x: 360, y: 34),
                style: isOnTop
                    ? TextStyle(size: 40, isCentered: true)
                    : shape == .wide ? TextStyle(size: 58) : TextStyle(size: 38, isCentered: true),
                alpha: shown
            )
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
