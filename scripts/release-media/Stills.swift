import CoreGraphics
import Foundation

struct DevicePair {
    let padWidth: CGFloat
    let padMiddle: CGFloat
    let phoneWidth: CGFloat
    let phoneMiddle: CGFloat
    let top: CGFloat
}

struct Stills {
    static let gallerySize = CGSize(width: 1270, height: 760)
    static let socialSize = CGSize(width: 1200, height: 630)

    let shelf: ScreenShelf
    let painter = SessionPainter()

    func gallery() throws -> [CGImage] {
        try [
            page(.dark) { try hand(on: $0) },
            page(.light) { try phone(Story.start, showing: "lobby", on: $0) },
            page(.dark) { try pointing(on: $0) },
            page(.light) { try splitView(on: $0) },
            page(.dark) { try phone(Story.commands, showing: "workspace-commands", on: $0) },
            page(.light) { try phone(Story.privacy, showing: "privacy-lock", on: $0) }
        ]
    }

    func social() throws -> CGImage {
        try Stage.image(size: Self.socialSize, look: .dark) { stage in
            stage.backdrop(glowAt: CGPoint(x: 940, y: 300))
            try pair(
                DevicePair(padWidth: 720, padMiddle: 1044, phoneWidth: 226, phoneMiddle: 716, top: 70),
                on: stage
            )
        }
    }

    private func page(_ look: Look, draw: (Stage) throws -> Void) throws -> CGImage {
        try Stage.image(size: Self.gallerySize, look: look) { stage in
            stage.backdrop(glowAt: CGPoint(x: 910, y: 360))
            try draw(stage)
        }
    }

    private func hand(on stage: Stage) throws {
        try pair(
            DevicePair(padWidth: 860, padMiddle: 1010, phoneWidth: 268, phoneMiddle: 600, top: 74),
            on: stage
        )
        write(Story.hand, on: stage)
    }

    private func pair(_ pair: DevicePair, on stage: Stage) throws {
        let pad = try shelf.session("workspace-full-touch", .pad, stage.look)
        let start = try shelf.still("lobby", .phone, stage.look)
        let padFrame = DeviceFrame(
            .pad,
            width: pair.padWidth,
            screenAspect: pad.overlay.aspect,
            middle: pair.padMiddle,
            top: pair.top
        )
        let phoneFrame = DeviceFrame(
            .phone,
            width: pair.phoneWidth,
            screenAspect: start.aspect,
            middle: pair.phoneMiddle,
            top: pair.top + pair.phoneWidth * 0.6
        )
        try draw(pad, named: "pad \(pair.padWidth)", in: padFrame, on: stage)
        stage.device(phoneFrame) { $0.draw(start.image, in: phoneFrame.screen) }
    }

    private func phone(_ text: GalleryText, showing name: String, on stage: Stage) throws {
        let still = try shelf.still(name, .phone, stage.look)
        let frame = phoneFrame(aspect: still.aspect)
        stage.device(frame) { $0.draw(still.image, in: frame.screen) }
        write(text, on: stage)
    }

    private func pointing(on stage: Stage) throws {
        let screen = try shelf.session("workspace-split-touch", .phone, stage.look)
        let frame = phoneFrame(aspect: screen.overlay.aspect)
        try draw(screen, named: "point", in: frame, on: stage, arrow: CGPoint(x: 640, y: 470))
        let below = screen.picture.maxY + (1 - screen.picture.maxY) * 0.42
        let finger = CGPoint(
            x: frame.screen.minX + frame.screen.width * 0.52,
            y: frame.screen.minY + frame.screen.height * below
        )
        stage.trackpad(under: finger, in: frame.rect(screen.trackpad), pointSize: frame.pointSize, strength: 1)
        write(Story.point, on: stage)
    }

    private func splitView(on stage: Stage) throws {
        let screen = try shelf.session("workspace-split-touch-keyboard", .pad, stage.look)
        let frame = DeviceFrame(.pad, width: 890, screenAspect: screen.overlay.aspect, middle: 635, top: 124)
        try draw(screen, named: "split", in: frame, on: stage)
        stage.write(Story.split.title, at: CGPoint(x: 635, y: 44), style: TextStyle(size: 42, isCentered: true))
    }

    private func phoneFrame(aspect: CGFloat) -> DeviceFrame {
        DeviceFrame(.phone, width: 430, screenAspect: aspect, middle: 910, top: 56)
    }

    private func draw(
        _ screen: SessionStill,
        named name: String,
        in frame: DeviceFrame,
        on stage: Stage,
        arrow: CGPoint? = nil
    ) throws {
        var view = MacView()
        view.arrow = arrow
        view.desktop.order = [.photos, .budget, .tripPlan]
        view.desktop.typed = Clip.task
        try stage.device(frame) { stage in
            try painter.draw(screen, named: name, showing: view, in: frame, on: stage)
        }
    }

    private func write(_ text: GalleryText, on stage: Stage) {
        stage.write(text.title, at: CGPoint(x: 84, y: 226), style: TextStyle(size: 60, spacing: 1.12))
        stage.write(
            text.text,
            at: CGPoint(x: 86, y: 392),
            style: TextStyle(size: 25, weight: .medium, spacing: 1.48, isQuiet: true)
        )
    }
}
