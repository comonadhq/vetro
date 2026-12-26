import CoreProtocol

extension InputEngine {
    func injectPencil(_ input: PencilInput, geometry: InputSurfaceGeometry) throws(InputEngineError) {
        let places = input.samples.map { geometry.point(of: $0.point) }
        if case let .window(window) = geometry, let checker = liveWindowChecker, !input.isLift {
            let place = input.isOnePlace ? places.first.flatMap(\.self) : nil
            try validateLiveWindow(checker.validateWindow(
                window,
                target: place.map(WindowValidationTarget.pointer) ?? .frontmostApplication
            ))
        }
        if case .down = input, places.contains(where: { $0 == nil }) {
            throw .pointerOutsideSurface
        }
        let inside = zip(input.samples, places).compactMap { sample, place in place.map { (sample, $0) } }
        let actions = tracker.translatePencil(input.replacingSamples(inside.map(\.0)), at: inside.map(\.1))
        guard input.isLift else {
            try inject(actions)
            return
        }
        pendingReleaseActions += actions.map { clickCounter.counted($0, timing: clickTiming) }
        try deliverPendingReleasesOrThrow()
    }
}

private extension PencilInput {
    var isOnePlace: Bool {
        switch self {
        case .hover, .down: true
        case .move, .up, .cancel, .leave: false
        }
    }

    var isLift: Bool {
        switch self {
        case .up, .cancel, .leave: true
        case .hover, .down, .move: false
        }
    }

    func replacingSamples(_ samples: [PencilSample]) -> Self {
        switch self {
        case .hover: samples.last.map(Self.hover) ?? .leave
        case .down: .down(samples)
        case .move: .move(samples)
        case .up: samples.isEmpty ? .cancel : .up(samples)
        case .cancel, .leave: self
        }
    }
}
