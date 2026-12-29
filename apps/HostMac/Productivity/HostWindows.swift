import AccessibilityReader
import AppKit
import ColorSync
import CoreProtocol

@MainActor
protocol DisplayAreaReading: Sendable {
    func areas() -> [DisplayArea]
}

struct SystemDisplayAreas: DisplayAreaReading {
    func areas() -> [DisplayArea] {
        guard let primary = NSScreen.screens.first else {
            return []
        }
        return NSScreen.screens.compactMap { screen in
            guard let displayID = screen.cgDirectDisplayID,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
                  let text = CFUUIDCreateString(nil, uuid) as String?,
                  let identity = UUID(uuidString: text)
            else {
                return nil
            }
            return DisplayArea(
                displayID: displayID,
                uuid: identity,
                frame: Self.flipped(screen.frame, top: primary.frame.maxY),
                visible: Self.flipped(screen.visibleFrame, top: primary.frame.maxY)
            )
        }
    }

    static func flipped(_ frame: CGRect, top: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
    }
}

struct HostWindowServices {
    var port: any WindowPort = SystemWindowPort()
    var displays: any DisplayAreaReading = SystemDisplayAreas()
    var activate: @MainActor (Int32) -> Void = { NSRunningApplication(processIdentifier: $0)?.activate() }
}

@MainActor
struct HostWindows {
    let arranger: WindowArranger
    let port: any WindowPort
    let displays: any DisplayAreaReading
    let activate: @MainActor (Int32) -> Void
    let lists = NewestWork()
    let arrangements = NewestWork()
    var epochsOfLockedReturns: [UUID: UInt64] = [:]
    private var lastWork: Task<Void, Never>?

    init(services: HostWindowServices) {
        let displays = services.displays
        port = services.port
        arranger = WindowArranger(port: services.port) { await displays.areas() }
        self.displays = displays
        activate = services.activate
    }

    @discardableResult
    mutating func enqueue(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let next = Task { [lastWork] in
            await lastWork?.value
            await work()
        }
        lastWork = next
        return next
    }
}
