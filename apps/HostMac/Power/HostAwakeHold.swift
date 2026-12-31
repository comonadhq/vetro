import Foundation
import IOKit.ps
import Synchronization

struct HostAwakeFacts: Equatable, Sendable {
    var isWanted = false
    var isSharing = false
    var hasDevice = false
    var hasPower = false
}

func holdsMacAwake(_ facts: HostAwakeFacts) -> Bool {
    facts.isWanted && facts.isSharing && facts.hasDevice && facts.hasPower
}

@MainActor
protocol HostPowerSourceObserving: AnyObject {
    var hasPower: Bool { get }
    func startObserving(onChange: @escaping @MainActor () -> Void)
    func stopObserving()
}

@MainActor
final class SystemPowerSourceObserver: HostPowerSourceObserving {
    private final class Listener {
        let onChange: @MainActor () -> Void

        init(onChange: @escaping @MainActor () -> Void) {
            self.onChange = onChange
        }
    }

    private var source: CFRunLoopSource?
    private var listener: Listener?

    nonisolated init() {}

    var hasPower: Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let kind = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() as String?
        else {
            return false
        }
        return Self.isMains(kind)
    }

    nonisolated static func isMains(_ kind: String) -> Bool {
        kind == kIOPMACPowerKey
    }

    func startObserving(onChange: @escaping @MainActor () -> Void) {
        stopObserving()
        let listener = Listener(onChange: onChange)
        let context = Unmanaged.passUnretained(listener).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else {
                return
            }
            let listener = Unmanaged<Listener>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { listener.onChange() }
        }, context)?.takeRetainedValue() else {
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        (self.listener, self.source) = (listener, source)
    }

    func stopObserving() {
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        (source, listener) = (nil, nil)
    }
}

@MainActor
final class InertPowerSourceObserver: HostPowerSourceObserving {
    var hasPower: Bool {
        didSet { onChange?() }
    }

    private var onChange: (@MainActor () -> Void)?

    nonisolated init(hasPower: Bool = false) {
        self.hasPower = hasPower
    }

    func startObserving(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
    }

    func stopObserving() {
        onChange = nil
    }
}

final class HostAwakeHold: Sendable {
    static let assertionName = "Vetro stays awake for your phone"

    private let port: any PowerAssertionPort
    private let assertion = Mutex<UInt32?>(nil)

    init(port: any PowerAssertionPort) {
        self.port = port
    }

    deinit {
        set(false)
    }

    var isHeld: Bool {
        assertion.withLock { $0 != nil }
    }

    func set(_ isHeld: Bool) {
        assertion.withLock { current in
            if isHeld, current == nil {
                current = port.createAssertion(kind: .systemIdleSleep, name: Self.assertionName)
            } else if !isHeld, let id = current {
                port.releaseAssertion(id: id)
                current = nil
            }
        }
    }
}
