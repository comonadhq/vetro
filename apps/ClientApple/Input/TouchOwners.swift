enum TouchOwner: CaseIterable, Sendable {
    case picture
    case trackpad
    case keys
    case simulatorFingers
    case pencil
    case gamepad

    func permits(_ next: Self) -> Bool {
        switch (self, next) {
        case (.keys, _), (_, .keys), (.picture, .trackpad), (.trackpad, .picture): true
        default: self == next
        }
    }
}

enum TouchSurface: CaseIterable, Sendable {
    case picture
    case trackpad
    case keys
    case controls
    case gamepad
}

enum PictureTool: String, CaseIterable, Sendable {
    case pencil
    case simulatorFingers

    var mode: MacMode {
        switch self {
        case .pencil: .pencil
        case .simulatorFingers: .simulatorFingers
        }
    }
}

struct TouchOwners {
    private struct Touch {
        var owner: TouchOwner?
        let surface: TouchSurface
        let isPencil: Bool
    }

    private var touches: [AnyHashable: Touch] = [:]

    var isEmpty: Bool {
        touches.isEmpty
    }

    var hasPencil: Bool {
        touches.values.contains(where: \.isPencil)
    }

    func has(_ owner: TouchOwner) -> Bool {
        touches.values.contains { $0.owner == owner }
    }

    func hasOnlyPalms(on surface: TouchSurface) -> Bool {
        let there = touches.values.filter { $0.surface == surface }
        return !there.isEmpty && there.allSatisfy { $0.owner == nil }
    }

    func owner(of touch: some Hashable) -> TouchOwner? {
        touches[touch]?.owner
    }

    mutating func start(
        _ touch: some Hashable,
        isPencil: Bool,
        on surface: TouchSurface,
        with tool: PictureTool?,
        isPencilInUse: Bool
    ) -> TouchOwner? {
        touches[touch] = nil
        let wanted = isPencil || !isPencilInUse ? Self.owner(on: surface, isPencil: isPencil, with: tool) : nil
        let isFree = wanted.map { wanted in touches.values.allSatisfy { $0.owner?.permits(wanted) ?? true } }
        let owner = isFree == true ? wanted : nil
        touches[touch] = Touch(owner: owner, surface: surface, isPencil: isPencil)
        return owner
    }

    mutating func end(_ touch: some Hashable) -> (owner: TouchOwner?, isPencil: Bool) {
        let ended = touches.removeValue(forKey: touch)
        return (ended?.owner, ended?.isPencil == true)
    }

    mutating func drop(_ owners: Set<TouchOwner>) {
        touches = touches.mapValues { touch in
            var touch = touch
            if let owner = touch.owner, owners.contains(owner) {
                touch.owner = nil
            }
            return touch
        }
    }

    mutating func forget(_ surface: TouchSurface) -> Bool {
        let hadOwner = touches.values.contains { $0.surface == surface && $0.owner != nil }
        touches = touches.filter { $0.value.surface != surface }
        return hadOwner
    }

    private static func owner(on surface: TouchSurface, isPencil: Bool, with tool: PictureTool?) -> TouchOwner? {
        switch (surface, tool) {
        case (.keys, _), (.controls, _): .keys
        case (.gamepad, _): .gamepad
        case (.trackpad, .pencil): isPencil ? .trackpad : nil
        case (.trackpad, _): .trackpad
        case (.picture, nil): .picture
        case (.picture, .simulatorFingers): .simulatorFingers
        case (.picture, .pencil): isPencil ? .pencil : nil
        }
    }
}
