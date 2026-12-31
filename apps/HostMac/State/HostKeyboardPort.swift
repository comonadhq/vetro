import CoreProtocol
import Foundation
import InputEngine
import IOKit
import IOKit.hid
import IOKit.hidsystem
import Security
import Synchronization

protocol KeyboardConnection: AnyObject, Sendable {
    func waitUntilReady() -> Bool
    func post(_ report: Data) -> Bool
    func cancel()
}

extension KeyboardConnection {
    func waitUntilReady() -> Bool { true }
}

final class HostKeyboardPort: VirtualKeyboardPort {
    private struct State {
        var device: (any KeyboardConnection)?
        var isHeld = false
        var closeEpoch: UInt64 = 0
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

    func prepare() {
        let startEpoch: UInt64? = state.withLock { state in
            state.device == nil ? state.closeEpoch : nil
        }
        guard let startEpoch, let created = create() else { return }
        guard created.waitUntilReady() else {
            created.cancel()
            return
        }
        let shouldCancel = state.withLock { state -> Bool in
            guard state.closeEpoch == startEpoch, state.device == nil, created.post(Self.neutral) else {
                return true
            }
            state.device = created
            return false
        }
        if shouldCancel {
            created.cancel()
        }
    }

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
                guard created.waitUntilReady(), created.post(Self.neutral) else {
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
        let nextEpoch = state.closeEpoch &+ 1
        state = State(closeEpoch: nextEpoch)
    }
}

private final class RetainedHIDUserDevice: @unchecked Sendable {
    var device: IOHIDUserDevice?

    init(_ device: IOHIDUserDevice) {
        self.device = device
    }
}

final class MacKeyboardConnection: KeyboardConnection, @unchecked Sendable {
    private static let readyTimeoutNanoseconds: UInt64 = 250_000_000
    private static let readyPollSeconds: TimeInterval = 0.002
    private static let postAttachSettleSeconds: TimeInterval = 0.010

    private let device: IOHIDUserDevice
    private let serialNumber: String
    private let isCancelled = Mutex(false)

    init?() {
        let serial = "vetro-kbd-\(UUID().uuidString)"
        let properties: [String: Any] = [
            kIOHIDReportDescriptorKey: KeyboardReport.descriptor,
            kIOHIDVendorIDKey: 1,
            kIOHIDProductIDKey: 5,
            kIOHIDTransportKey: "Virtual",
            kIOHIDProductKey: "Vetro Keyboard",
            kIOHIDSerialNumberKey: serial,
            kIOHIDCountryCodeKey: 0,
            "AppleVendorSupported": kCFBooleanTrue as Any
        ]
        guard let device = IOHIDUserDeviceCreateWithProperties(kCFAllocatorDefault, properties as CFDictionary, 0)
        else { return nil }
        self.device = device
        serialNumber = serial
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.keyboard")
        let retained = RetainedHIDUserDevice(device)
        IOHIDUserDeviceSetCancelHandler(device) {
            retained.device = nil
        }
        IOHIDUserDeviceSetDispatchQueue(device, queue)
        IOHIDUserDeviceActivate(device)
    }

    func waitUntilReady() -> Bool {
        let deadline = DispatchTime.now().uptimeNanoseconds &+ Self.readyTimeoutNanoseconds
        while true {
            if isCancelled.withLock(\.self) {
                return false
            }
            if Self.isDeviceOpenedByEventSystem(serialNumber: serialNumber) {
                Thread.sleep(forTimeInterval: Self.postAttachSettleSeconds)
                return !isCancelled.withLock(\.self)
            }
            if DispatchTime.now().uptimeNanoseconds >= deadline {
                return false
            }
            Thread.sleep(forTimeInterval: Self.readyPollSeconds)
        }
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

    private static func isDeviceOpenedByEventSystem(serialNumber: String) -> Bool {
        guard let matching = IOServiceMatching("IOHIDUserDevice") else { return false }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return false
        }
        defer { IOObjectRelease(iterator) }
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard let serialRef = IORegistryEntryCreateCFProperty(
                      service, kIOHIDSerialNumberKey as CFString, kCFAllocatorDefault, 0
                  )?.takeRetainedValue() as? String,
                  serialRef == serialNumber
            else { continue }
            if let opened = IORegistryEntrySearchCFProperty(
                service,
                kIOServicePlane,
                "DeviceOpenedByEventSystem" as CFString,
                kCFAllocatorDefault,
                IOOptionBits(kIORegistryIterateRecursively)
            ) as? Bool, opened {
                return true
            }
        }
        return false
    }
}
