import CoreProtocol
import Foundation
import InputEngine
import IOKit.hid
import IOKit.hidsystem
import Security
import Synchronization

protocol MouseConnection: AnyObject {
    func post(_ report: Data) -> Bool
    func cancel()
}

final class HostMousePort: VirtualMousePort {
    private struct State {
        var device: (any MouseConnection)?
        var isHeld = false
    }

    private static let neutral = RelativeMouseReport.encode(.neutral)
    private let state = Mutex(State())
    private let create: @Sendable () -> (any MouseConnection)?

    static func live() -> HostMousePort? {
        guard let task = SecTaskCreateFromSelf(nil),
              SecTaskCopyValueForEntitlement(
                  task, "com.apple.developer.hid.virtual.device" as CFString, nil
              ) as? Bool == true else { return nil }
        return HostMousePort { MacMouseConnection() }
    }

    init(create: @escaping @Sendable () -> (any MouseConnection)?) {
        self.create = create
    }

    deinit { close() }

    func send(_ report: Data) throws(InputEngineError) {
        let success = state.withLock { state in
            guard let decoded = RelativeMouseReport.decode(report) else {
                Self.disconnect(&state)
                return false
            }
            if state.device == nil {
                guard decoded != .neutral else { return true }
                guard let created = create() else { return false }
                guard created.post(Self.neutral) else {
                    created.cancel()
                    return false
                }
                state.device = created
            }
            guard state.device?.post(report) == true else {
                Self.disconnect(&state)
                return false
            }
            state.isHeld = decoded.buttons != 0
            return true
        }
        if !success { throw .eventCreationFailed("The virtual mouse could not deliver its report") }
    }

    func close() {
        state.withLock { Self.disconnect(&$0) }
    }

    private static func disconnect(_ state: inout State) {
        if state.isHeld {
            _ = state.device?.post(neutral)
        }
        state.device?.cancel()
        state = State()
    }
}

private final class RetainedMouseHIDUserDevice: @unchecked Sendable {
    var device: IOHIDUserDevice?

    init(_ device: IOHIDUserDevice) {
        self.device = device
    }
}

final class MacMouseConnection: MouseConnection {
    private let device: IOHIDUserDevice
    private let isCancelled = Mutex(false)

    init?() {
        let properties: [String: Any] = [
            kIOHIDReportDescriptorKey: RelativeMouseReport.descriptor,
            kIOHIDVendorIDKey: 1, kIOHIDProductIDKey: 4,
            kIOHIDTransportKey: "Virtual", kIOHIDProductKey: "Vetro Pointer"
        ]
        guard let device = IOHIDUserDeviceCreateWithProperties(kCFAllocatorDefault, properties as CFDictionary, 0)
        else { return nil }
        self.device = device
        let retained = RetainedMouseHIDUserDevice(device)
        IOHIDUserDeviceSetCancelHandler(device) {
            retained.device = nil
        }
        IOHIDUserDeviceSetDispatchQueue(device, DispatchQueue(label: "uk.co.comonad.vetro.pointer"))
        IOHIDUserDeviceActivate(device)
    }

    func post(_ report: Data) -> Bool {
        guard !isCancelled.withLock(\.self) else { return false }
        return report.withUnsafeBytes { bytes in
            guard let start = bytes.bindMemory(to: UInt8.self).baseAddress else { return false }
            return IOHIDUserDeviceHandleReportWithTimeStamp(
                device, mach_absolute_time(), start, bytes.count
            ) == kIOReturnSuccess
        }
    }

    func cancel() {
        let shouldCancel = isCancelled.withLock { cancelled -> Bool in
            guard !cancelled else { return false }
            cancelled = true
            return true
        }
        if shouldCancel {
            IOHIDUserDeviceCancel(device)
        }
    }
}
