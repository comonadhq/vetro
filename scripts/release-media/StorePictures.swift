import CoreGraphics
import Foundation

enum StoreSize: String, CaseIterable {
    case largePhone = "iphone-large"
    case mediumPhone = "iphone-medium"
    case pad = "ipad"
    case duo = "iphone-duo"

    var pixels: CGSize {
        switch self {
        case .largePhone: CGSize(width: 1320, height: 2868)
        case .mediumPhone: CGSize(width: 1206, height: 2622)
        case .pad: CGSize(width: 2752, height: 2064)
        case .duo: CGSize(width: 2007, height: 2853)
        }
    }

    var device: Device {
        switch self {
        case .largePhone, .mediumPhone: .phone
        case .pad: .pad
        case .duo: .duo
        }
    }

    var pictures: [StorePicture] {
        switch self {
        case .largePhone, .mediumPhone:
            [
                StorePicture("hand", showing: "workspace-full-display", .hand),
                StorePicture("keys", showing: "workspace-split", .keys),
                StorePicture("asks", showing: "approval-command", .asks),
                StorePicture("windows", showing: "display-focus-two", .windows),
                StorePicture("game", showing: "workspace-gamepad", .game),
                StorePicture("space", showing: "free-up-space-home", .space),
                StorePicture("widget", showing: "mac-status-home", .widget, form: .widgets),
                StorePicture("privacy", showing: "settings-privacy", .privacy, form: .closeUp)
            ]
        case .pad:
            [
                StorePicture("desk", showing: "workspace-split-touch-keyboard", .desk),
                StorePicture("touch", showing: "workspace-full-touch", .touch),
                StorePicture("macs", showing: "lobby-home", .macs, form: .corner),
                StorePicture("windows", showing: "display-focus-two", .sideBySide),
                StorePicture("asks", showing: "approval-command", .asks),
                StorePicture("draw", showing: "workspace-pencil", .draw),
                StorePicture("space", showing: "free-up-space-home", .space)
            ]
        case .duo:
            [
                StorePicture("fold", showing: "workspace-tabletop", .fold),
                StorePicture("windows", showing: "display-focus-two", .sideBySide),
                StorePicture("asks", showing: "approval-command", .asks)
            ]
        }
    }
}

struct StorePicture {
    enum Form {
        case device
        case closeUp
        case corner
        case widgets
    }

    let name: String
    let screen: String
    let sentence: StoreSentence
    let form: Form

    init(_ name: String, showing screen: String, _ sentence: StoreSentence, form: Form = .device) {
        self.name = name
        self.screen = screen
        self.sentence = sentence
        self.form = form
    }
}

struct StorePictures {
    let shelf: ScreenShelf
    let words: StoreWords

    func draw(_ picture: StorePicture, in size: StoreSize) throws -> CGImage {
        let still = try shelf.still(picture.screen, size.device, .light)
        guard size != .duo || abs(still.aspect - size.pixels.width / size.pixels.height) < 0.02 else {
            throw MediaError(description: "open the iPhone Duo before you save \(picture.screen)")
        }
        let page = StorePage(size: size.pixels)
        return try Stage.image(size: size.pixels, look: .light) { stage in
            stage.backdrop(glowAt: CGPoint(x: page.size.width / 2, y: page.size.height * 0.6))
            try write(words.text(of: picture.sentence), on: page, stage: stage)
            switch picture.form {
            case .device: draw(still, in: page.whole(size.device, aspect: still.aspect), on: stage)
            case .closeUp: draw(still, in: page.closeUp(size.device, aspect: still.aspect), on: stage)
            case .corner: draw(still, in: page.corner(size.device, aspect: still.aspect), on: stage)
            case .widgets: try drawWidgets(from: still, on: page, stage: stage)
            }
        }
    }

    private func write(_ text: String, on page: StorePage, stage: Stage) throws {
        let fitted = try FittedText(text, width: page.size.width - page.edge * 2, size: page.textSize)
        let style = TextStyle(size: fitted.size, isCentered: true)
        let height = fitted.size * style.spacing * CGFloat(fitted.lines.count)
        stage.write(fitted.lines, at: CGPoint(x: page.size.width / 2, y: (page.top - height) / 2), style: style)
    }

    private func draw(_ still: Still, in frame: DeviceFrame, on stage: Stage) {
        stage.device(frame) { $0.draw(still.image, in: frame.screen) }
    }

    private func drawWidgets(from still: Still, on page: StorePage, stage: Stage) throws {
        let parts = try ["status.medium", "status.small"].map(still.part)
        let scale = (page.size.width - page.edge * 2) / CGFloat(parts[0].width)
        let sizes = parts.map { CGSize(width: CGFloat($0.width) * scale, height: CGFloat($0.height) * scale) }
        let height = sizes.map(\.height).reduce(page.edge * CGFloat(sizes.count - 1), +)
        var y = page.top + (page.size.height - page.top - height) * 0.42
        for (part, size) in zip(parts, sizes) {
            let place = CGRect(x: (page.size.width - size.width) / 2, y: y, width: size.width, height: size.height)
            stage.widget(part, in: place, radius: sizes[0].width * Stage.widgetRadiusShare)
            y += size.height + page.edge
        }
    }
}

private struct StorePage {
    let size: CGSize

    private var isWide: Bool {
        size.width > size.height
    }

    var edge: CGFloat {
        min(size.width, size.height) * 0.065
    }

    var top: CGFloat {
        isWide ? size.height * 0.165 : size.width * 0.38
    }

    var textSize: CGFloat {
        isWide ? size.height * 0.07 : size.width * 0.086
    }

    func whole(_ device: Device, aspect: CGFloat) -> DeviceFrame {
        let highest = size.height - top - edge
        let share = DeviceFrame.edgeShare(device) * 2
        let width = min(highest / ((1 - share) / aspect + share), size.width - edge * 2)
        return DeviceFrame(device, width: width, screenAspect: aspect, middle: size.width / 2, top: top)
    }

    func corner(_ device: Device, aspect: CGFloat) -> DeviceFrame {
        let width = size.width * 1.34
        return DeviceFrame(device, width: width, screenAspect: aspect, middle: edge + width / 2, top: top)
    }

    func closeUp(_ device: Device, aspect: CGFloat) -> DeviceFrame {
        DeviceFrame(device, width: size.width - edge, screenAspect: aspect, middle: size.width / 2, top: top)
    }
}
