import CoreGraphics
import CoreProtocol
import Foundation
import Synchronization

struct MovedWindow {
    let element: AccessibilityElement
    let processID: Int32
    let original: CGRect
    let home: DisplayArea
    var placed: CGRect
    var wanted: CGRect?
    var visitedDisplayID: UInt32
    var isClaimed = false
    var followsDisplay = false

    var isAway: Bool {
        visitedDisplayID != home.displayID
    }

    func isInPlace(_ frame: CGRect) -> Bool {
        let known = [placed, wanted].compactMap(\.self)
        return known.contains { $0.origin.isNear(frame.origin) } && known.contains { $0.size.isNear(frame.size) }
    }
}

struct PlacedLayout {
    let arrangement: WindowArrangement
    let area: DisplayArea
    let frames: [CGRect]

    func isActive(in sightings: [WindowSighting]) -> Bool {
        let ids = arrangement.windows.map(\.windowID)
        let isInPlace = zip(ids, frames).allSatisfy { windowID, frame in
            sightings.first { $0.windowID == windowID }?.frame.isNear(frame) == true
        }
        let own = sightings.filter { ids.contains($0.windowID) }
        let onDisplay = sightings.filter { sighting in
            area.frame.contains(CGPoint(x: sighting.frame.midX, y: sighting.frame.midY))
                && (ids.contains(sighting.windowID) || !own.contains { owner in
                    owner.processID == sighting.processID && owner.frame.contains(sighting.frame)
                })
        }
        return isInPlace && Set(onDisplay.prefix(ids.count).map(\.windowID)) == Set(ids)
    }
}

final class WindowLedger: Sendable {
    private struct State {
        var moved: [UUID: [UInt32: MovedWindow]] = [:]
        var layouts: [UUID: PlacedLayout] = [:]
        var open: [UUID: (arrangement: WindowArrangement, displayID: UInt32)] = [:]
        var shapeCount: UInt64 = 0

        mutating func change(_ sessionID: UUID, on displayID: UInt32?, _ body: (UInt32, MovedWindow) -> MovedWindow?) {
            for (windowID, window) in moved[sessionID] ?? [:]
                where displayID == nil || window.visitedDisplayID == displayID {
                moved[sessionID]?[windowID] = body(windowID, window)
            }
            if moved[sessionID]?.isEmpty == true {
                moved[sessionID] = nil
            }
        }
    }

    private let state = Mutex(State())

    var shapeCount: UInt64 {
        state.withLock { $0.shapeCount }
    }

    var sessions: Set<UUID> {
        state.withLock { Set($0.moved.keys) }
    }

    subscript(sessionID: UUID, windowID: UInt32) -> MovedWindow? {
        get { state.withLock { $0.moved[sessionID]?[windowID] } }
        set {
            state.withLock { state in
                state.moved[sessionID, default: [:]][windowID] = newValue
                if state.moved[sessionID]?.isEmpty == true {
                    state.moved[sessionID] = nil
                }
            }
        }
    }

    func begin(_ arrangement: WindowArrangement, of sessionID: UUID, on displayID: UInt32) -> UInt64 {
        state.withLock { state in
            state.open[sessionID] = (arrangement, displayID)
            return state.shapeCount
        }
    }

    func end(of sessionID: UUID, layout: PlacedLayout?) {
        state.withLock { state in
            state.open[sessionID] = nil
            if let layout {
                state.layouts[sessionID] = layout
            }
        }
    }

    func activeLayout(of sessionID: UUID, on displayID: UInt32, in sightings: [WindowSighting]) -> WindowArrangement? {
        let layout = state.withLock { $0.layouts[sessionID] }
        guard let layout, layout.area.displayID == displayID, layout.isActive(in: sightings) else {
            return nil
        }
        return layout.arrangement
    }

    func keepForNewShape(
        of sessionID: UUID,
        on displayID: UInt32,
        in sightings: [WindowSighting]
    ) -> WindowArrangement? {
        let active = activeLayout(of: sessionID, on: displayID, in: sightings)
        let kept = state.withLock { state -> WindowArrangement? in
            state.shapeCount &+= 1
            state.change(sessionID, on: displayID) { windowID, window in
                var window = window
                let frame = sightings.first { $0.windowID == windowID }?.frame
                window.followsDisplay = window.followsDisplay || frame.map(window.isInPlace) == true
                return window
            }
            guard let open = state.open[sessionID], open.displayID == displayID else {
                return active
            }
            return open.arrangement
        }
        if case .bringHere = kept {
            return nil
        }
        return kept
    }

    func hasFollowers(of sessionID: UUID) -> Bool {
        state.withLock { $0.moved[sessionID]?.values.contains { $0.followsDisplay } == true }
    }

    func follow(_ sessionID: UUID, in sightings: [WindowSighting]) {
        state.withLock { state in
            state.change(sessionID, on: nil) { windowID, window in
                guard window.followsDisplay else {
                    return window
                }
                var window = window
                window.followsDisplay = false
                if let sighting = sightings.first(where: { $0.windowID == windowID }) {
                    window.placed = sighting.frame
                    window.wanted = nil
                }
                return window
            }
        }
    }

    func claim(_ sessionID: UUID, on displayID: UInt32?, in sightings: [WindowSighting]) {
        state.withLock { state in
            state.change(sessionID, on: displayID) { windowID, window in
                let frame = sightings.first { $0.windowID == windowID }?.frame
                guard window.isClaimed || window.followsDisplay || frame.map(window.isInPlace) != false else {
                    return nil
                }
                var window = window
                window.isClaimed = true
                return window
            }
            if displayID == nil || state.layouts[sessionID]?.area.displayID == displayID {
                state.layouts[sessionID] = nil
            }
        }
    }

    func claimed(of sessionID: UUID) -> [(windowID: UInt32, window: MovedWindow)] {
        state.withLock { $0.moved[sessionID] ?? [:] }
            .filter(\.value.isClaimed)
            .map { ($0.key, $0.value) }
            .sorted { $0.window.isAway && !$1.window.isAway }
    }
}
