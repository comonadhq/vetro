import CoreProtocol
import Foundation
import InputEngine
import IOKit.hid
import IOKit.hidsystem
import Security
import Synchronization

protocol KeyboardConnection: AnyObject {
    func post(_ report: Data) -> Bool
    func cancel()
}

final class HostKeyboardPort: VirtualKeyboardPort {
    private struct State {
        var device: (any KeyboardConnection)?
        var isHeld = false
    }

    private static let neutral = KeyboardReport.encode(.neutral)
    private let state = Mutex(State())
    private let create: @Sendable () -> (any KeyboardConnection)?

    static func live() -> HostKeyboardPort? {
        guard let task = SecTaskCreateFromSelf(nil),
              SecTaskCopyValueForEntitlement(
                  task, "com.apple.developer.hid.virtual.device" as CFString, nil
              ) as? Bool == true else { return nil }
        return HostKeyboardPort { MacKeyboardConnection() }
    }

    init(create: @escaping @Sendable () -> (any KeyboardConnection)?) {
        self.create = create
    }

    deinit { close() }

    func send(_ report: Data) throws(InputEngineError) {
        try sendVirtualReport(report)
    }

    func sendVirtualReport(_ report: Data) throws(InputEngineError) {
        let success = state.withLock { state in
            guard let decoded = KeyboardReport.decode(report) else {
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
            state.isHeld = decoded != .neutral
            return true
        }
        if !success { throw .eventCreationFailed("The virtual keyboard could not deliver its report") }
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

final class MacKeyboardConnection: KeyboardConnection {
    private let device: IOHIDUserDevice

    init?() {
        let properties: [String: Any] = [
            kIOHIDReportDescriptorKey: KeyboardReport.descriptor,
            kIOHIDVendorIDKey: 1,
            kIOHIDProductIDKey: 5,
            kIOHIDTransportKey: "Virtual",
            kIOHIDProductKey: "Vetro Keyboard",
            kIOHIDCountryCodeKey: 0,
            "AppleVendorSupported": kCFBooleanTrue as Any
        ]
        guard let device = IOHIDUserDeviceCreateWithProperties(kCFAllocatorDefault, properties as CFDictionary, 0)
        else { return nil }
        self.device = device
        IOHIDUserDeviceSetDispatchQueue(device, DispatchQueue(label: "uk.co.comonad.vetro.keyboard"))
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
