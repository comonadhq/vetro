import CoreProtocol
import Foundation

struct ClientWindowsState: Equatable {
    enum Work: Equatable {
        case one
        case two
        case row(UInt32)
        case half(Int)
        case fit
    }

    enum Problem: Equatable {
        case noAnswer
        case noWindow
        case arrangementNoAnswer
        case displayGone
        case windowGone
        case blocked(InputBlockReason)
        case refused(WindowRefusal, app: String)
    }

    enum Stage: Equatable {
        case waitsForDisplay
        case waitsForList
        case goesOut
    }

    struct Arranging: Equatable {
        let id: UUID
        let arrangement: WindowArrangement
        let displayID: UInt32
        let work: Work
        var stage: Stage

        func goingOut(with newest: WindowArrangement) -> Self {
            Self(id: id, arrangement: newest, displayID: displayID, work: work, stage: .goesOut)
        }
    }

    var board: WindowBoard?
    var blocked: InputBlockReason?
    var listID: UUID?
    var arranging: Arranging?
    var problem: Problem?
    var doneCount = 0

    var isBusy: Bool {
        listID != nil || arranging != nil
    }
}

struct ShownWindow: Identifiable, Equatable {
    let window: WindowDescriptor
    let isHere: Bool

    var id: UInt32 {
        window.identity.windowID
    }

    var title: String {
        window.title.isEmpty ? window.applicationName : window.title
    }

    var app: String? {
        title == window.applicationName ? nil : window.applicationName
    }
}

extension WindowBoard {
    var pair: [WindowDescriptor] {
        if case let .two(first, second) = layout {
            let active = [first, second].compactMap { id in windows.first { $0.window.identity.windowID == id } }
            if active.count == 2 {
                return active.map(\.window)
            }
        }
        return windows.prefix(2).map(\.window)
    }

    var isTwoActive: Bool {
        if case .two = layout { pair.count == 2 } else { false }
    }

    var isOneActive: Bool {
        if case .one = layout { true } else { false }
    }

    func shown(on displayID: UInt32?) -> [ShownWindow] {
        let rows = windows.map { ShownWindow(window: $0.window, isHere: $0.displayID == displayID) }
        return rows.filter(\.isHere) + rows.filter { !$0.isHere }
    }

    func pair(replacing half: Int, with window: WindowIdentity) -> WindowArrangement? {
        let present = pair.map(\.identity)
        guard present.count == 2, present.indices.contains(half), present[half] != window else {
            return nil
        }
        let other = present[1 - half]
        let next = other == window ? present[half] : other
        return half == 0 ? .two(window, next) : .two(next, window)
    }

    func window(_ key: WindowKey) -> WindowDescriptor? {
        windows.first { $0.window.identity.key == key }?.window
    }

    func withNewNames(_ arrangement: WindowArrangement) -> WindowArrangement? {
        switch arrangement {
        case let .one(old):
            return window(old.key).map { .one($0.identity) }
        case let .bringHere(old):
            return window(old.key).map { .bringHere($0.identity) }
        case let .two(oldFirst, oldSecond):
            guard let first = window(oldFirst.key), let second = window(oldSecond.key) else {
                return nil
            }
            return .two(first.identity, second.identity)
        }
    }

    func app(of windowID: UInt32) -> String {
        windows.first { $0.window.identity.windowID == windowID }?.window.applicationName ?? ""
    }
}

enum WindowNames {
    static func text(for windows: [WindowDescriptor], locale: Locale = .autoupdatingCurrent) -> String {
        let apps = windows.map(\.applicationName)
        let names = Set(apps).count == apps.count ? apps : windows.map { ShownWindow(window: $0, isHere: true).title }
        return names.formatted(.list(type: .and).locale(locale))
    }
}
