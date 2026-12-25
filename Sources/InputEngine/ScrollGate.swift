import CoreProtocol

struct ScrollGate: Equatable, Sendable {
    private enum Way: Equatable {
        case plain
        case phases
        case undecided
    }

    private(set) var number = 0
    private var way = Way.plain
    private var held: [ScrollInjection] = []

    var isUndecided: Bool {
        way == .undecided
    }

    mutating func take(_ scroll: ScrollInjection, asks: Bool) -> [ScrollInjection] {
        var ready: [ScrollInjection] = []
        if scroll.phase == .active(.began) {
            ready = passHeldSteps()
            number += 1
            way = asks ? .undecided : .plain
        }
        switch way {
        case .undecided:
            held.append(scroll)
        case .phases where scroll.phase != .none:
            ready.append(scroll)
        case .phases, .plain:
            ready += [scroll].compactMap(\.withNoPhase)
        }
        return ready
    }

    mutating func decide(_ question: Int, isMap: Bool) -> [ScrollInjection] {
        guard isUndecided, question == number else {
            return []
        }
        way = isMap ? .phases : .plain
        defer { held = [] }
        return isMap ? held : held.compactMap(\.withNoPhase)
    }

    mutating func passHeldSteps() -> [ScrollInjection] {
        decide(number, isMap: false)
    }

    mutating func dropHeldSteps() {
        _ = passHeldSteps()
    }
}

private extension ScrollInjection {
    var withNoPhase: Self? {
        deltaX == 0 && deltaY == 0
            ? nil
            : Self(deltaX: deltaX, deltaY: deltaY, isPrecise: isPrecise, location: location)
    }
}
