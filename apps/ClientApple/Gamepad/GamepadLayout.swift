import CoreGraphics

enum GamepadControl: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case leftStick
    case rightStick
    case directions
    case a
    case b
    case x
    case y
    case leftShoulder
    case rightShoulder
    case leftTrigger
    case rightTrigger
    case options
    case menu
}

struct GamepadLayout: Equatable, Sendable {
    enum Shape: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
        case wide
        case tall
    }

    typealias Moves = [Shape: [GamepadControl: CGSize]]

    static let gap: CGFloat = 8
    static let sideHeight: CGFloat = 350
    static let uprightHeight: CGFloat = 480
    static let smallest: CGFloat = 44
    static let sideMargin: CGFloat = 16
    static let topBar = CGSize(width: 96, height: 44)
    private static let phoneHeight: CGFloat = 381

    let area: CGRect
    let shape: Shape
    let reserved: [CGRect]
    private let scale: CGFloat
    private(set) var frames: [GamepadControl: CGRect]

    init(area: CGRect, reserved: [CGRect] = [], moves: Moves = [:]) {
        self.area = area
        self.reserved = reserved
        shape = Self.shape(for: area.size)
        scale = Self.scale(for: area.size, shape: shape)
        let standard = Self.standardFrames(in: area, shape: shape, scale: scale)
        frames = standard
        let moved = moves[shape] ?? [:]
        for (control, move) in moved {
            frames[control] = frames[control]?.offsetBy(dx: move.width, dy: move.height).moved(inside: area)
        }
        if !moved.keys.allSatisfy({ isFree(frame(of: $0), for: $0) }) {
            frames = standard
        }
    }

    var topBarFrame: CGRect {
        CGRect(
            x: area.midX - Self.topBar.width / 2,
            y: area.minY + Self.gap,
            width: Self.topBar.width,
            height: Self.topBar.height
        )
    }

    var movingBarFrame: CGRect {
        let height = topBarFrame.height + 2 * Self.gap
        let above = area.minY - Self.gap - height
        let isAbove = shape == .tall && above >= 0
        let width = min(isAbove ? area.width : widthBetweenShoulders, 340)
        return CGRect(
            x: area.midX - width / 2,
            y: isAbove ? above : topBarFrame.maxY + Self.gap,
            width: width,
            height: height
        )
    }

    private var widthBetweenShoulders: CGFloat {
        let standard = Self.standardFrames(in: area, shape: shape, scale: scale)
        let left = standard[.leftShoulder]?.maxX ?? area.minX
        let right = standard[.rightShoulder]?.minX ?? area.maxX
        return right - left - 2 * Self.gap
    }

    var closest: CGFloat {
        Self.gap * scale
    }

    var leftZone: CGRect {
        CGRect(x: area.minX, y: zoneTop, width: area.width * 0.42, height: area.maxY - zoneTop)
    }

    var rightZone: CGRect {
        CGRect(x: area.midX, y: zoneTop, width: area.width / 2, height: area.maxY - zoneTop)
    }

    private var zoneTop: CGFloat {
        topBarFrame.maxY + Self.gap
    }

    func frame(of control: GamepadControl) -> CGRect {
        frames[control] ?? .zero
    }

    func control(at point: CGPoint) -> GamepadControl? {
        frames
            .filter { $0.value.insetBy(dx: -Self.gap / 2, dy: -Self.gap / 2).contains(point) }
            .min { first, second in first.value.distance(to: point) < second.value.distance(to: point) }?
            .key
    }

    mutating func move(_ control: GamepadControl, by step: CGSize) {
        place(control, at: frame(of: control).offsetBy(dx: step.width, dy: step.height))
    }

    var moves: [GamepadControl: CGSize] {
        let standard = Self.standardFrames(in: area, shape: shape, scale: scale)
        return frames.reduce(into: [:]) { moves, item in
            let start = standard[item.key] ?? item.value
            if start != item.value {
                moves[item.key] = CGSize(width: item.value.minX - start.minX, height: item.value.minY - start.minY)
            }
        }
    }

    private mutating func place(_ control: GamepadControl, at wanted: CGRect) {
        let frame = wanted.moved(inside: area)
        if isFree(frame, for: control) {
            frames[control] = frame
        }
    }

    private func isFree(_ frame: CGRect, for control: GamepadControl) -> Bool {
        (frames.filter { $0.key != control }.values + reserved + [topBarFrame, movingBarFrame])
            .allSatisfy { $0.gap(to: frame) >= closest }
    }

    private static func shape(for size: CGSize) -> Shape {
        let (wide, tall) = (scale(for: size, shape: .wide), scale(for: size, shape: .tall))
        guard wide != tall else {
            return size.width > size.height ? .wide : .tall
        }
        return wide > tall ? .wide : .tall
    }

    private static func scale(for size: CGSize, shape: Shape) -> CGFloat {
        let needed = shape == .wide
            ? CGSize(width: 690, height: sideHeight)
            : CGSize(width: 372, height: uprightHeight)
        return min(1, size.width / needed.width, size.height / needed.height)
    }

    private static func standardFrames(
        in area: CGRect,
        shape: Shape,
        scale: CGFloat
    ) -> [GamepadControl: CGRect] {
        let lift = shape == .wide ? max(0, area.height - phoneHeight) * 0.4 : 0
        return places(for: shape).reduce(into: [:]) { frames, item in
            let place = item.value
            let size = CGSize(
                width: max(place.size.width * scale, smallest),
                height: max(place.size.height * scale, smallest)
            )
            let across = place.across * scale
            let center = switch place.edge {
            case .left: CGPoint(x: area.minX + across, y: area.maxY - lift - place.up * scale)
            case .right: CGPoint(x: area.maxX - across, y: area.maxY - lift - place.up * scale)
            case .top: CGPoint(x: area.midX + place.across, y: area.minY + gap + smallest / 2)
            }
            frames[item.key] = CGRect(
                x: center.x - size.width / 2,
                y: center.y - size.height / 2,
                width: size.width,
                height: size.height
            )
        }
    }

    private static func places(for shape: Shape) -> [GamepadControl: Place] {
        shared.merging(shape == .wide ? wide : tall) { $1 }
    }

    private static let shared: [GamepadControl: Place] = [
        .options: Place(.top, -(topBar.width / 2 + gap + smallest / 2), 0, smallest),
        .menu: Place(.top, topBar.width / 2 + gap + smallest / 2, 0, smallest),
        .a: Place(.right, 92, 62, 60),
        .b: Place(.right, 34, 120, 56),
        .x: Place(.right, 150, 120, 56),
        .y: Place(.right, 92, 178, 56)
    ]

    private static let wide: [GamepadControl: Place] = [
        .leftStick: Place(.left, 100, 112, 128),
        .directions: Place(.left, 250, 64, 116),
        .rightStick: Place(.right, 250, 66, 112),
        .leftTrigger: Place(.left, 42, 252, 80, 60),
        .leftShoulder: Place(.left, 128, 252, 68, 48),
        .rightTrigger: Place(.right, 42, 252, 80, 60),
        .rightShoulder: Place(.right, 128, 252, 68, 48)
    ]

    private static let tall: [GamepadControl: Place] = [
        .leftStick: Place(.left, 74, 118, 128),
        .directions: Place(.left, 68, 270, 116),
        .rightStick: Place(.right, 68, 276, 112),
        .leftTrigger: Place(.left, 42, 384, 80, 60),
        .leftShoulder: Place(.left, 122, 384, 62, 48),
        .rightTrigger: Place(.right, 42, 384, 80, 60),
        .rightShoulder: Place(.right, 122, 384, 62, 48)
    ]
}

private enum PlaceEdge {
    case left
    case right
    case top
}

private struct Place {
    let edge: PlaceEdge
    let across: CGFloat
    let up: CGFloat
    let size: CGSize

    init(_ edge: PlaceEdge, _ across: CGFloat, _ up: CGFloat, _ width: CGFloat, _ height: CGFloat? = nil) {
        self.edge = edge
        self.across = across
        self.up = up
        size = CGSize(width: width, height: height ?? width)
    }
}

extension CGRect {
    func distance(to point: CGPoint) -> CGFloat {
        hypot(midX - point.x, midY - point.y)
    }

    func gap(to other: CGRect) -> CGFloat {
        let across = abs(midX - other.midX) - max(0, width - height) / 2 - max(0, other.width - other.height) / 2
        return hypot(max(0, across), midY - other.midY) - (min(width, height) + min(other.width, other.height)) / 2
    }

    func moved(inside area: CGRect) -> CGRect {
        CGRect(
            x: min(max(minX, area.minX), max(area.minX, area.maxX - width)),
            y: min(max(minY, area.minY), max(area.minY, area.maxY - height)),
            width: width,
            height: height
        )
    }
}
