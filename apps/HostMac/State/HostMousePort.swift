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
    private static let neutral = RelativeMouseReport.encode(.neutral)
    private let device = Mutex<(any MouseConnection)?>(nil)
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
        let success = device.withLock { device in
            guard let decoded = RelativeMouseReport.decode(report) else {
                Self.disconnect(&device)
                return false
            }
            if device == nil {
                guard decoded != .neutral else { return true }
                guard let created = create() else { return false }
                guard created.post(Self.neutral) else {
                    created.cancel()
                    return false
                }
                device = created
            }
            guard device?.post(report) == true else {
                Self.disconnect(&device)
                return false
            }
            return true
        }
        if !success { throw .eventCreationFailed("The virtual mouse could not deliver its report") }
    }

    func close() {
        device.withLock { Self.disconnect(&$0) }
    }

    private static func disconnect(_ device: inout (any MouseConnection)?) {
        device?.cancel()
        device = nil
    }
}

final class MacMouseConnection: MouseConnection {
    private let device: IOHIDUserDevice

    init?() {
        let properties: [String: Any] = [
            kIOHIDReportDescriptorKey: RelativeMouseReport.descriptor,
            kIOHIDVendorIDKey: 1, kIOHIDProductIDKey: 4,
            kIOHIDTransportKey: "Virtual", kIOHIDProductKey: "Vetro Pointer"
        ]
        guard let device = IOHIDUserDeviceCreateWithProperties(kCFAllocatorDefault, properties as CFDictionary, 0)
        else { return nil }
        self.device = device
        IOHIDUserDeviceSetDispatchQueue(device, DispatchQueue(label: "uk.co.comonad.vetro.pointer"))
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
