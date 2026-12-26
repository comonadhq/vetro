import CapturePipeline
import Foundation
import VirtualDisplayRuntime

struct HostBlackScreensServices {
    let holding: any BlackScreensHolding
    let monitor: any LocalEventMonitoring
    var hiddenProcess = HiddenProcess()
    var hasScreen: @MainActor () -> Bool = { MacScreensOfItsOwn.areConnected() }
}

enum BlackScreensStart: Equatable, Sendable {
    case black
    case stopped
    case failed
}

@MainActor
final class HostBlackScreens {
    private static let hideLimit = Duration.seconds(3)

    let answers = NewestWork()
    private let services: HostBlackScreensServices
    private let capture: CaptureSessionCoordinator
    private var current: UUID?
    private var hold: (any BlackScreensHold)?
    private var leftOut: UInt32?
    private var rule = PersonAtTheMacRule()
    private var lastStart: Task<BlackScreensStart, Never>?
    private var lastEnd: Task<Void, Never>?

    init(services: HostBlackScreensServices, capture: CaptureSessionCoordinator) {
        self.services = services
        self.capture = capture
    }

    var isOn: Bool {
        hold != nil
    }

    var isOnOrStarting: Bool {
        current != nil
    }

    var hasScreen: Bool {
        services.hasScreen()
    }

    var areShown: Bool {
        isOn && hasScreen
    }

    func turnOn(leavingOut displayID: UInt32?, onEnd: @escaping @MainActor () -> Void) async -> BlackScreensStart {
        if current != nil, let lastStart {
            return await lastStart.value
        }
        let id = UUID()
        current = id
        leftOut = displayID
        let previousStart = lastStart
        let start = Task {
            _ = await previousStart?.value
            await lastEnd?.value
            return await self.start(id, onEnd: onEnd)
        }
        lastStart = start
        return await start.value
    }

    @discardableResult
    func turnOff() -> Bool {
        current = nil
        services.monitor.stop()
        guard let hold else {
            return false
        }
        self.hold = nil
        giveBack(hold)
        return true
    }

    func leaveOut(_ displayID: UInt32?) {
        guard displayID != leftOut else {
            return
        }
        leftOut = displayID
        hold?.leaveOut(displayID)
    }

    func waitUntilThePictureIsBack() async {
        _ = await lastStart?.value
        await lastEnd?.value
    }

    private func start(_ id: UUID, onEnd: @escaping @MainActor () -> Void) async -> BlackScreensStart {
        guard current == id else {
            return .stopped
        }
        let leftOutAtTheStart = leftOut
        let next = await services.holding.start(leavingOut: leftOutAtTheStart)
        guard let next else {
            return end(id, as: .failed)
        }
        let isHidden = await hide(next.processID)
        if leftOut != leftOutAtTheStart {
            next.leaveOut(leftOut)
        }
        guard current == id, isHidden, watchThePerson(onEnd: onEnd), next.show() else {
            giveBack(next)
            return end(id, as: .failed)
        }
        hold = next
        Task {
            await next.waitUntilGone()
            if current == id, turnOff() {
                onEnd()
            }
        }
        return .black
    }

    private func end(_ id: UUID, as result: BlackScreensStart) -> BlackScreensStart {
        guard current == id else {
            return .stopped
        }
        turnOff()
        return result
    }

    private func hide(_ processID: Int32) async -> Bool {
        let change = Task { [capture] in
            do throws(CaptureError) {
                try await capture.hide(processID)
                return true
            } catch {
                return false
            }
        }
        return await TeardownDeadline.wait(for: change, until: .now + Self.hideLimit) ?? false
    }

    private func watchThePerson(onEnd: @escaping @MainActor () -> Void) -> Bool {
        rule = PersonAtTheMacRule()
        return services.monitor.start { [weak self] event in
            if let self, rule.isPerson(event), turnOff() {
                onEnd()
            }
        }
    }

    private func giveBack(_ hold: any BlackScreensHold) {
        hold.end()
        lastEnd = Task { [capture, hiddenProcess = services.hiddenProcess] in
            await hold.waitUntilGone()
            if hiddenProcess.contains(hold.processID) {
                await capture.hideNothing()
            }
        }
    }
}
