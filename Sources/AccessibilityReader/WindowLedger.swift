import CoreGraphics
import CoreProtocol
import Foundation
import Synchronization

struct MovedWindow {
    let element: AccessibilityElement
    let processID: Int32
    private(set) var original: CGRect
    private(set) var home: DisplayArea
    var placed: CGRect
    var wanted: CGRect?
    var visited: DisplayArea
    var seenDisplays: [DisplayArea] = []
    var lostDisplayID: UInt32?
    var isClaimed = false
    var followsDisplay = false

    var isAway: Bool {
        visited.displayID != home.displayID
    }

    func isInPlace(_ frame: CGRect) -> Bool {
        let known = [placed, wanted].compactMap(\.self)
        return known.contains { $0.origin.isNear(frame.origin) } && known.contains { $0.size.isNear(frame.size) }
    }

    mutating func staysClaimed(at frame: CGRect, in areas: [DisplayArea]) -> Bool {
        let earlier = seenDisplays
        seenDisplays = areas
        guard !isInPlace(frame) else {
            return true
        }
        let present = WindowPlacement.display(of: frame, in: areas)
        guard !stays(visited, in: areas) || present.map({ stays($0, in: earlier) }) == false else {
            return false
        }
        adopt(frame, in: areas)
        return true
    }

    mutating func adopt(_ frame: CGRect, in areas: [DisplayArea]) {
        guard !isInPlace(frame) else {
            return
        }
        placed = frame
        wanted = nil
        visited = WindowPlacement.display(of: frame, in: areas) ?? visited
    }

    mutating func takeFirstPlace(of older: MovedWindow) {
        original = older.original
        home = older.home
    }

    func keepingAnEarlierPlace(than frame: CGRect, on display: DisplayArea) -> MovedWindow? {
        guard !original.isNear(frame) else {
            return nil
        }
        var window = self
        window.visited = display
        return window
    }

    func claimed(after lostDisplayID: UInt32?) -> MovedWindow {
        guard lostDisplayID == visited.displayID else {
            return self
        }
        var window = self
        window.isClaimed = true
        window.lostDisplayID = lostDisplayID
        return window
    }

    private func stays(_ display: DisplayArea, in areas: [DisplayArea]) -> Bool {
        display.displayID != lostDisplayID
            && areas.contains { $0.uuid == display.uuid && $0.frame == display.frame }
    }
}

public enum WindowReturnCause: Equatable, Sendable {
    case displayOff(UInt32)
    case sessionEnd(vetroDisplayID: UInt32?)

    var lostDisplayID: UInt32? {
        switch self {
        case let .displayOff(displayID): displayID
        case let .sessionEnd(vetroDisplayID): vetroDisplayID
        }
    }

    func reaches(_ displayID: UInt32) -> Bool {
        switch self {
        case .displayOff: displayID == lostDisplayID
        case .sessionEnd: true
        }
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

        mutating func set(_ window: MovedWindow?, _ windowID: UInt32, of sessionID: UUID) {
            moved[sessionID, default: [:]][windowID] = window
            if moved[sessionID]?.isEmpty == true {
                moved[sessionID] = nil
            }
        }

        mutating func takeClaim(on windowID: UInt32, from sessionID: UUID, processID: Int32) -> MovedWindow? {
            for (older, windows) in moved where older != sessionID {
                guard let window = windows[windowID], window.isClaimed, window.processID == processID else {
                    continue
                }
                set(nil, windowID, of: older)
                return window
            }
            return nil
        }

        mutating func change(_ sessionID: UUID, _ body: (UInt32, MovedWindow) -> MovedWindow?) {
            for (windowID, window) in moved[sessionID] ?? [:] {
                set(body(windowID, window), windowID, of: sessionID)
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
            var window = state.moved[sessionID]?[windowID]
            body(&window)
            state.set(window, windowID, of: sessionID)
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
            window.lostDisplayID = nil
            state.set(window, windowID, of: sessionID)
            return true
        }
    }

    func land(_ windowID: UInt32, of sessionID: UUID, at frame: CGRect, on area: DisplayArea) {
        state.withLock { state in
            guard var window = state.moved[sessionID]?[windowID] else {
                return
            }
            window.placed = frame
            window.wanted = nil
            if let older = state.takeClaim(on: windowID, from: sessionID, processID: window.processID) {
                window.takeFirstPlace(of: older)
            }
            if state.open[sessionID]?.isEnding != true {
                window.visited = area
                window.isClaimed = false
            }
            state.set(window, windowID, of: sessionID)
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
            state.change(sessionID) { windowID, window in
                guard window.visited.displayID == displayID else {
                    return window
                }
                var window = window
                if let frame = sightings.first(where: { $0.windowID == windowID })?.frame,
                   window.isInPlace(frame) || window.visited.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                    window.followsDisplay = true
                }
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
            state.change(sessionID) { windowID, window in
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

    func claim(
        _ sessionID: UUID,
        after end: WindowReturnCause,
        in sightings: [WindowSighting],
        areas: [DisplayArea]
    ) {
        state.withLock { state in
            state.change(sessionID) { windowID, window in
                let frame = sightings.first { $0.windowID == windowID }?.frame
                let present = frame.flatMap { WindowPlacement.display(of: $0, in: areas) }
                let isOnLostDisplay = present.map { $0.displayID == end.lostDisplayID } == true
                guard end.reaches(window.visited.displayID) || isOnLostDisplay else {
                    return window
                }
                guard window.isClaimed || window.followsDisplay || isOnLostDisplay
                    || frame.map(window.isInPlace) != false
                else {
                    return nil
                }
                var window = window
                if !window.isClaimed {
                    window.seenDisplays = areas
                }
                window.isClaimed = true
                window.lostDisplayID = end.lostDisplayID ?? window.lostDisplayID
                if isOnLostDisplay, let frame, let present {
                    window.placed = frame
                    window.visited = present
                }
                return window
            }
            if let layout = state.layouts[sessionID], end.reaches(layout.area.displayID) {
                state.layouts[sessionID] = nil
            }
            if let open = state.open[sessionID], end.reaches(open.displayID) {
                state.open[sessionID]?.isEnding = true
            }
        }
    }

    func adoptMoves(of sessionID: UUID, in sightings: [WindowSighting], areas: [DisplayArea]) {
        state.withLock { state in
            state.change(sessionID) { windowID, window in
                guard window.isClaimed, let frame = sightings.first(where: { $0.windowID == windowID })?.frame else {
                    return window
                }
                var window = window
                window.adopt(frame, in: areas)
                return window
            }
        }
    }

    func claimed(_ windowID: UInt32, of sessionID: UUID, at frame: CGRect?, in areas: [DisplayArea]) -> MovedWindow? {
        state.withLock { state in
            guard var window = state.moved[sessionID]?[windowID], window.isClaimed else {
                return nil
            }
            let kept = frame.map { window.staysClaimed(at: $0, in: areas) } == false ? nil : window
            state.set(kept, windowID, of: sessionID)
            return kept
        }
    }

    func claimed(of sessionID: UUID) -> [UInt32] {
        state.withLock { $0.moved[sessionID] ?? [:] }
            .filter(\.value.isClaimed)
            .sorted { $0.value.isAway && !$1.value.isAway }
            .map(\.key)
    }
}
