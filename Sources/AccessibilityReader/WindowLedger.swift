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
    var visited: DisplayArea
    var isClaimed = false
    var followsDisplay = false

    var isAway: Bool {
        visited.displayID != home.displayID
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
    private struct OpenArrangement {
        let arrangement: WindowArrangement
        let displayID: UInt32
        var hasNewShape = false
        var isEnding = false
    }

    private struct State {
        var moved: [UUID: [UInt32: MovedWindow]] = [:]
        var layouts: [UUID: PlacedLayout] = [:]
        var open: [UUID: OpenArrangement] = [:]

        mutating func change(_ sessionID: UUID, on displayID: UInt32?, _ body: (UInt32, MovedWindow) -> MovedWindow?) {
            for (windowID, window) in moved[sessionID] ?? [:]
                where displayID == nil || window.visited.displayID == displayID {
                moved[sessionID]?[windowID] = body(windowID, window)
            }
            if moved[sessionID]?.isEmpty == true {
                moved[sessionID] = nil
            }
        }
    }

    private let state = Mutex(State())

    var sessions: Set<UUID> {
        state.withLock { Set($0.moved.keys) }
    }

    subscript(sessionID: UUID, windowID: UInt32) -> MovedWindow? {
        state.withLock { $0.moved[sessionID]?[windowID] }
    }

    func change(_ windowID: UInt32, of sessionID: UUID, _ body: (inout MovedWindow?) -> Void) {
        state.withLock { state in
            body(&state.moved[sessionID, default: [:]][windowID])
            if state.moved[sessionID]?.isEmpty == true {
                state.moved[sessionID] = nil
            }
        }
    }

    func remember(
        _ windowID: UInt32,
        of sessionID: UUID,
        wanted: CGRect,
        on area: DisplayArea,
        first: MovedWindow
    ) -> Bool {
        state.withLock { state in
            guard state.open[sessionID]?.isEnding != true else {
                return false
            }
            var window = state.moved[sessionID]?[windowID] ?? first
            window.wanted = wanted
            window.visited = area
            window.followsDisplay = false
            window.isClaimed = false
            state.moved[sessionID, default: [:]][windowID] = window
            return true
        }
    }

    func hasNewShape(_ sessionID: UUID) -> Bool {
        state.withLock { $0.open[sessionID]?.hasNewShape == true }
    }

    func isEnding(_ sessionID: UUID) -> Bool {
        state.withLock { $0.open[sessionID]?.isEnding == true }
    }

    func begin(_ arrangement: WindowArrangement, of sessionID: UUID, on displayID: UInt32) {
        state.withLock { $0.open[sessionID] = OpenArrangement(arrangement: arrangement, displayID: displayID) }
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
        return state.withLock { state in
            state.change(sessionID, on: displayID) { windowID, window in
                var window = window
                let frame = sightings.first { $0.windowID == windowID }?.frame
                window.followsDisplay = window.followsDisplay || frame.map(window.isInPlace) == true
                return window
            }
            if let open = state.open[sessionID], open.displayID == displayID {
                state.open[sessionID]?.hasNewShape = true
                return open.arrangement
            }
            if case .bringHere = active {
                return nil
            }
            return active
        }
    }

    func followers(of sessionID: UUID) -> [UInt32] {
        state.withLock { $0.moved[sessionID] ?? [:] }.filter(\.value.followsDisplay).map(\.key)
    }

    func follow(_ sessionID: UUID, in sightings: [WindowSighting], areas: [DisplayArea]) {
        state.withLock { state in
            state.change(sessionID, on: nil) { windowID, window in
                guard window.followsDisplay else {
                    return window
                }
                var window = window
                window.followsDisplay = false
                window.visited = areas.first { $0.displayID == window.visited.displayID } ?? window.visited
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
            if displayID == nil || state.open[sessionID]?.displayID == displayID {
                state.open[sessionID]?.isEnding = true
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
