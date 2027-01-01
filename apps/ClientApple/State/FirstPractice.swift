import CoreProtocol
import Foundation

enum PracticeStep: String, CaseIterable, Sendable {
    case move
    case click
    case bigger
    case scroll
    case type
}

extension ScreenModel {
    var practiceSteps: [PracticeStep] {
        switch self {
        case .pointer: [.move, .click, .bigger, .scroll, .type]
        case .touch: [.click, .bigger, .scroll, .type]
        }
    }
}

struct FirstPractice: Equatable, Sendable {
    enum Card: Equatable, Sendable {
        case step(PracticeStep, number: Int, count: Int)
        case finished
    }

    private(set) var done: Set<PracticeStep> = []

    func card(for model: ScreenModel) -> Card {
        let steps = model.practiceSteps
        guard let index = steps.firstIndex(where: { !done.contains($0) }) else {
            return .finished
        }
        return .step(steps[index], number: index + 1, count: steps.count)
    }

    func finishing(_ step: PracticeStep) -> Self {
        var next = self
        next.done.insert(step)
        return next
    }
}

struct PracticeReader: Sendable {
    static let moveShare: Float = 0.15
    static let clickShare: Float = 0.005
    static let scrollPoints: Float = 40
    static let biggerScale: CGFloat = 1.2

    private struct Point {
        let x: Float
        let y: Float

        func distance(to other: Self) -> Float {
            hypotf(x - other.x, y - other.y)
        }
    }

    private var restingPoint: Point?
    private var pressPoint: Point?
    private var pressTravel: Float = 0
    private var scrolled: Float = 0

    mutating func read(_ event: InputEvent) -> PracticeStep? {
        switch event {
        case let .pointerMove(x, y):
            return readMove(to: Point(x: x, y: y))
        case let .pointerButton(button: .left, isDown: isDown, normalizedX: x, normalizedY: y):
            return readPress(isDown: isDown, at: Point(x: x, y: y))
        case let .scroll(deltaX, deltaY, _, _):
            scrolled += abs(deltaX) + abs(deltaY)
            return scrolled >= Self.scrollPoints ? .scroll : nil
        case let .key(scancode, isDown: true, modifiers, _):
            return typesCharacter(scancode, modifiers) ? .type : nil
        case .dictatedText:
            return .type
        case let .typedText(text, _):
            return text.isEmpty ? nil : .type
        case .pointerButton, .key, .systemAction, .contentZoom, .device:
            return nil
        }
    }

    private mutating func readMove(to point: Point) -> PracticeStep? {
        if let pressPoint {
            pressTravel = max(pressTravel, pressPoint.distance(to: point))
            return nil
        }
        guard let restingPoint else {
            restingPoint = point
            return nil
        }
        return restingPoint.distance(to: point) >= Self.moveShare ? .move : nil
    }

    private mutating func readPress(isDown: Bool, at point: Point) -> PracticeStep? {
        restingPoint = point
        if isDown {
            pressPoint = point
            pressTravel = 0
            return nil
        }
        guard let start = pressPoint else {
            return nil
        }
        pressPoint = nil
        let travel = max(pressTravel, start.distance(to: point))
        return travel < Self.clickShare ? .click : nil
    }

    private func typesCharacter(_ scancode: UInt16, _ modifiers: KeyModifiers) -> Bool {
        let isInLetterBlock = scancode < MacKeycodeMap.deleteBackward
        let isLayoutKey = [MacKeycodeMap.returnKey, MacKeycodeMap.tab, MacKeycodeMap.space].contains(scancode)
        return isInLetterBlock && !isLayoutKey && modifiers.isDisjoint(with: [.command, .control])
    }
}
