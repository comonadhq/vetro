struct MacScreen: Equatable, Sendable {
    let id: UInt32
    let mirrors: UInt32?
    let width: Int
    let height: Int
}

enum OnlyThisDisplayStep: Equatable, Sendable {
    case wait
    case ready
    case mirror([UInt32])
    case end
}

struct OnlyThisDisplayRule: Equatable, Sendable {
    let displayID: UInt32
    private var lastRead: [MacScreen]?
    private var lastDisplay: MacScreen?
    private var asked: Set<UInt32> = []

    init(displayID: UInt32) {
        self.displayID = displayID
    }

    mutating func next(_ screens: [MacScreen]) -> OnlyThisDisplayStep {
        let read = screens.sorted { $0.id < $1.id }
        guard read == lastRead else {
            lastRead = read
            return .wait
        }
        guard let display = read.first(where: { $0.id == displayID }), display.mirrors == nil else {
            return .end
        }
        let others = read.filter { $0.id != displayID }
        asked = display == lastDisplay ? asked.intersection(others.map(\.id)) : []
        lastDisplay = display
        let apart = others.filter { $0.mirrors != displayID }.map(\.id)
        guard !apart.isEmpty else {
            asked.formUnion(others.map(\.id))
            return .ready
        }
        guard asked.isDisjoint(with: apart) else {
            return .end
        }
        asked.formUnion(apart)
        lastRead = nil
        return .mirror(apart)
    }
}
