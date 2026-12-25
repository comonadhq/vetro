import ApplicationServices
import CoreProtocol
import Foundation
import Synchronization
@testable import AccessibilityReader

final class FakeWindows: WindowPort {
    enum Effect: Equatable, Sendable {
        case size(UInt32, CGSize)
        case position(UInt32, CGPoint)
        case raise(UInt32)
        case enhanced(Bool)
    }

    struct Window {
        let id: UInt32
        let processID: Int32
        var title: String
        var frame: CGRect
        var minimum = CGSize(width: 100, height: 80)
        var maximum = CGSize(width: 10000, height: 10000)
        var isSilent = false
        var canMove = true
        var canResize = true
        var isFullScreen = false
        var isSheet = false
        var failure: WindowFailure?
        var answersLate = false
        var goesBackOnce: CGRect?
    }

    private struct State {
        var windows: [Window]
        var displays: [DisplayArea]
        var effects: [Effect] = []
        var enhanced: Set<Int32> = []
        var onWrite: (@Sendable (Int) -> Void)?
        var onPause: (@Sendable () async -> Void)?
        var onDisplayRead: (@Sendable () -> Void)?
        var writes = 0
    }

    private let state: Mutex<State>

    init(_ windows: [Window], displays: [DisplayArea] = []) {
        state = Mutex(State(windows: windows, displays: displays))
    }

    var displays: [DisplayArea] {
        get { state.withLock { $0.displays } }
        set { state.withLock { $0.displays = newValue } }
    }

    var now: ContinuousClock.Instant {
        .now
    }

    var effects: [Effect] {
        state.withLock { $0.effects }
    }

    func change(_ id: UInt32, _ body: (inout Window) -> Void) {
        state.withLock { state in
            if let index = state.windows.firstIndex(where: { $0.id == id }) {
                body(&state.windows[index])
            }
        }
    }

    func add(_ window: Window) {
        state.withLock { $0.windows.insert(window, at: 0) }
    }

    func bringToFront(_ id: UInt32) {
        state.withLock { state in
            if let index = state.windows.firstIndex(where: { $0.id == id }) {
                state.windows.insert(state.windows.remove(at: index), at: 0)
            }
        }
    }

    func close(_ id: UInt32) {
        state.withLock { state in state.windows.removeAll { $0.id == id } }
    }

    func enhance(_ processID: Int32) {
        state.withLock { _ = $0.enhanced.insert(processID) }
    }

    func onWrite(_ body: @escaping @Sendable (Int) -> Void) {
        state.withLock { $0.onWrite = body }
    }

    func onPause(_ body: @escaping @Sendable () async -> Void) {
        state.withLock { $0.onPause = body }
    }

    func onDisplayRead(_ body: @escaping @Sendable () -> Void) {
        state.withLock { $0.onDisplayRead = body }
    }

    func readDisplays() -> [DisplayArea] {
        state.withLock { $0.onDisplayRead }?()
        return displays
    }

    func frame(_ id: UInt32) -> CGRect? {
        state.withLock { state in state.windows.first { $0.id == id }?.frame }
    }

    func sightings() -> [WindowSighting] {
        state.withLock { state in
            state.windows.map {
                WindowSighting(windowID: $0.id, processID: $0.processID, title: $0.title, frame: $0.frame)
            }
        }
    }

    func windows(of processID: Int32) throws(WindowFailure) -> [WindowState] {
        let windows = state.withLock { state in state.windows.filter { $0.processID == processID } }
        if let failure = windows.compactMap(\.failure).first {
            throw failure
        }
        return windows.map(Self.described)
    }

    func window(at point: CGPoint, of processID: Int32) throws(WindowFailure) -> AccessibilityElement? {
        state.withLock { state in
            state.windows.first { $0.processID == processID && $0.frame.contains(point) }.map { Self.element($0.id) }
        }
    }

    func state(of element: AccessibilityElement) throws(WindowFailure) -> WindowState {
        guard let window = state.withLock({ state in state.windows.first { Self.element($0.id) == element } }) else {
            throw .gone
        }
        guard !window.isSilent else {
            throw .noAnswer
        }
        return Self.described(window)
    }

    func setSize(_ size: CGSize, of element: AccessibilityElement) throws(WindowFailure) {
        try write(to: element) { window in
            window.frame.size = CGSize(
                width: min(window.maximum.width, max(window.minimum.width, size.width)),
                height: min(window.maximum.height, max(window.minimum.height, size.height))
            )
            return .size(window.id, size)
        }
    }

    func setPosition(_ point: CGPoint, of element: AccessibilityElement) throws(WindowFailure) {
        try write(to: element) { window in
            window.frame.origin = point
            return .position(window.id, point)
        }
    }

    func isEnhanced(_ processID: Int32) throws(WindowFailure) -> Bool {
        state.withLock { $0.enhanced.contains(processID) }
    }

    func setEnhanced(_ isOn: Bool, of _: Int32) throws(WindowFailure) {
        state.withLock { $0.effects.append(.enhanced(isOn)) }
    }

    func raise(_ element: AccessibilityElement, of _: Int32) throws(WindowFailure) {
        state.withLock { state in
            guard let index = state.windows.firstIndex(where: { Self.element($0.id) == element }) else {
                return
            }
            let window = state.windows.remove(at: index)
            state.windows.insert(window, at: 0)
            state.effects.append(.raise(window.id))
        }
    }

    func pause(for _: Duration) async {
        await state.withLock { $0.onPause }?()
        state.withLock { state in
            for index in state.windows.indices {
                if let frame = state.windows[index].goesBackOnce {
                    state.windows[index].frame = frame
                    state.windows[index].goesBackOnce = nil
                }
            }
        }
    }

    private func write(
        to element: AccessibilityElement,
        _ change: (inout Window) -> Effect
    ) throws(WindowFailure) {
        let (failure, count, notify) = try state.withLock { state throws(WindowFailure) in
            guard let index = state.windows.firstIndex(where: { Self.element($0.id) == element }) else {
                throw .gone
            }
            state.effects.append(change(&state.windows[index]))
            state.writes += 1
            let isLate = state.windows[index].answersLate || state.windows[index].isSilent
            return (isLate ? WindowFailure.noAnswer : nil, state.writes, state.onWrite)
        }
        notify?(count)
        if let failure {
            throw failure
        }
    }

    private static func described(_ window: Window) -> WindowState {
        WindowState(
            element: element(window.id),
            title: window.title,
            frame: window.frame,
            canMove: window.canMove,
            canResize: window.canResize,
            isFullScreen: window.isFullScreen,
            isSheet: window.isSheet
        )
    }

    private static func element(_ id: UInt32) -> AccessibilityElement {
        AccessibilityElement(AXUIElementCreateApplication(200_000 + Int32(id)))
    }
}

extension WindowArranger {
    init(port: FakeWindows) {
        self.init(port: port) { port.readDisplays() }
    }
}
