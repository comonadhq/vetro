import CoreProtocol
import Foundation
import InputEngine
import IOKit.hid
import IOKit.hidsystem
import Security
import Synchronization

protocol GamepadConnection: AnyObject {
    func post(_ report: Data) -> Bool
    func cancel()
}

final class HostGamepadPort: VirtualGamepadPort {
    private struct State {
        var device: (any GamepadConnection)?
        var isHeld = false
    }

    private static let neutral = GamepadReport.encode(.neutral)
    private let state = Mutex(State())
    private let create: @Sendable () -> (any GamepadConnection)?

    static func live() -> HostGamepadPort? {
        guard let task = SecTaskCreateFromSelf(nil),
              SecTaskCopyValueForEntitlement(
                  task, "com.apple.developer.hid.virtual.device" as CFString, nil
              ) as? Bool == true else { return nil }
        return HostGamepadPort { MacGamepadConnection() }
    }

    init(create: @escaping @Sendable () -> (any GamepadConnection)?) {
        self.create = create
    }

    deinit { close() }

    func send(_ report: Data) throws(InputEngineError) {
        let success = state.withLock { state in
            guard report.count == Self.neutral.count, report.first == Self.neutral.first else {
                Self.disconnect(&state)
                return false
            }
            if state.device == nil {
                guard report != Self.neutral else { return true }
                guard let device = create() else { return false }
                guard device.post(Self.neutral) else {
                    device.cancel()
                    return false
                }
                state.device = device
            }
            guard state.device?.post(report) == true else {
                state.device?.cancel()
                state = State()
                return false
            }
            state.isHeld = report != Self.neutral
            return true
        }
        if !success { throw .eventCreationFailed("The virtual gamepad could not deliver its report") }
    }

    func close() {
        state.withLock { Self.disconnect(&$0) }
    }

    private static func disconnect(_ state: inout State) {
        if state.isHeld { _ = state.device?.post(neutral) }
        state.device?.cancel()
        state = State()
    }
}

final class MacGamepadConnection: GamepadConnection {
    private let device: IOHIDUserDevice

    init?() {
        let properties: [String: Any] = [
            kIOHIDReportDescriptorKey: GamepadReport.descriptor,
            kIOHIDVendorIDKey: 1, kIOHIDProductIDKey: 3,
            kIOHIDTransportKey: "Virtual", kIOHIDProductKey: "Vetro Controller"
        ]
        guard let device = IOHIDUserDeviceCreateWithProperties(kCFAllocatorDefault, properties as CFDictionary, 0)
        else { return nil }
        self.device = device
        IOHIDUserDeviceSetDispatchQueue(device, DispatchQueue(label: "uk.co.comonad.vetro.gamepad"))
        IOHIDUserDeviceActivate(device)
    }

    func post(_ report: Data) -> Bool {
        report.withUnsafeBytes { bytes in
            guard let start = bytes.bindMemory(to: UInt8.self).baseAddress else { return false }
            return IOHIDUserDeviceHandleReportWithTimeStamp(
                device, mach_absolute_time(), start, bytes.count
            ) == kIOReturnSuccess
        }
    }

    func cancel() {
        IOHIDUserDeviceCancel(device)
    }
}
