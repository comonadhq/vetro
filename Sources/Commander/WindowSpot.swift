import Foundation

public struct WindowSpot: Equatable, Sendable {
    public enum Shape: Equatable, Sendable {
        case left, right, fill, center, unchanged
    }

    public let shape: Shape
    public let display: Int?

    public init(_ shape: Shape, display: Int? = nil) {
        self.shape = shape
        self.display = display
    }

    public var words: String {
        let target = display.map { " on display \($0)" } ?? ""
        return switch shape {
        case .left: "Tile window left" + target
        case .right: "Tile window right" + target
        case .fill: "Fill window"
        case .center: "Center window"
        case .unchanged: "Move window to display \(display ?? 1)"
        }
    }

    public var title: String {
        let target = display.map { " of display \($0)" } ?? ""
        return switch shape {
        case .left: "Window on the left half" + target
        case .right: "Window on the right half" + target
        case .fill: "Window fills the display"
        case .center: "Window in the center"
        case .unchanged: "Window on display \(display ?? 1)"
        }
    }

    var opposite: Self? {
        switch shape {
        case .left: Self(.right, display: display)
        case .right: Self(.left, display: display)
        case .fill, .center, .unchanged: nil
        }
    }

    init?(place: String) {
        let text = place.folded().trimmingCharacters(in: CharacterSet(charactersIn: " .!,"))
            .replacing(/^(?:over )?(?:(?:on|to|at|in|into) )?(?:the )?/, with: "")
            .replacing(/[ ]instead$/, with: "")
        let number = /(one|two|three|four|[1-9])/
        if let match = text.wholeMatch(of: /(.+?) (?:on|of) (?:the )?(?:display|screen|monitor) (.+)/),
           let target = match.2.wholeMatch(of: number).flatMap({ Self.count($0.1) }),
           let half = Self(place: String(match.1)), half.shape == .left || half.shape == .right {
            self.init(half.shape, display: target)
            return
        }
        if let match = text.wholeMatch(of: /(?:display|screen|monitor) (.+)/),
           let target = match.1.wholeMatch(of: number).flatMap({ Self.count($0.1) }) {
            self.init(.unchanged, display: target)
            return
        }
        switch text.replacing(/[ ](?:half|side|edge)(?: of (?:the |my )?(?:screen|display))?$/, with: "") {
        case "left": self.init(.left)
        case "right": self.init(.right)
        case "center", "centre", "middle", "center of screen", "middle of the screen", "center of the screen":
            self.init(.center)
        case "full screen", "fullscreen", "fill", "fill the screen", "whole screen", "full size", "maximum":
            self.init(.fill)
        default: return nil
        }
    }

    public init?(command: String) {
        let text = command.folded().trimmingCharacters(in: CharacterSet(charactersIn: " .!"))
        let window = /(?:(?:this|the|the current|the front|my) )?window/
        if let match = text.wholeMatch(of: /(?:center|centre) (.+)/), match.1.wholeMatch(of: window) != nil {
            self.init(.center)
        } else if let match = text.wholeMatch(of: /(?:fill|maximize|maximise) (.+)/),
                  match.1.wholeMatch(of: window) != nil {
            self.init(.fill)
        } else if let verb = text.prefixMatch(of: /(?:put|move|tile|snap|place)[ ]/),
                  let target = text[verb.range.upperBound...].prefixMatch(of: window) {
            self.init(place: String(text[target.range.upperBound...]))
        } else {
            return nil
        }
    }

    private static func count(_ text: Substring) -> Int? {
        Int(text) ?? ["one", "two", "three", "four"].firstIndex(of: String(text)).map { $0 + 1 }
    }
}
