import Dispatch
import IOKit
import IOKit.pwr_mgt
import Synchronization
import VirtualDisplayRuntime

typealias BeforeSystemSleep = @Sendable (_ deadline: ContinuousClock.Instant) async -> Void
typealias AfterSystemWake = @Sendable () async -> Void

protocol HostSystemSleepObserving: Sendable {
    func startObserving(beforeSleep: @escaping BeforeSystemSleep, afterWake: @escaping AfterSystemWake)
    func stopObserving()
}

struct InertSystemSleepObserver: HostSystemSleepObserving {
    func startObserving(beforeSleep _: @escaping BeforeSystemSleep, afterWake _: @escaping AfterSystemWake) {}
    func stopObserving() {}
}

enum SystemSleepNotice: UInt32 {
    case mayMacSleep = 0xE000_0270
    case macWillSleep = 0xE000_0280
    case macStaysAwake = 0xE000_0290
    case macIsAwake = 0xE000_0300
}

final class SystemSleepRelay: Sendable {
    typealias Permission = @Sendable (Int) -> Void

    private let limit: Duration
    private let beforeSleep: BeforeSystemSleep
    private let afterWake: AfterSystemWake
    private let permission = Mutex<Permission?>(nil)

    init(
        limit: Duration,
        beforeSleep: @escaping BeforeSystemSleep,
        afterWake: @escaping AfterSystemWake = {}
    ) {
        self.limit = limit
        self.beforeSleep = beforeSleep
        self.afterWake = afterWake
    }

    func setPermission(_ allow: @escaping Permission) {
        permission.withLock { $0 = allow }
    }

    @discardableResult
    func receive(messageType: UInt32, noticeID: Int) -> Task<Void, Never>? {
        switch SystemSleepNotice(rawValue: messageType) {
        case .mayMacSleep:
            allowSleep(noticeID)
            return nil
        case .macWillSleep:
            let deadline = ContinuousClock.now + limit
            let ending = Task { await beforeSleep(deadline) }
            return Task {
                _ = await TeardownDeadline.wait(for: ending, until: deadline)
                allowSleep(noticeID)
            }
        case .macStaysAwake, .macIsAwake:
            return Task { await afterWake() }
        case nil:
            return nil
        }
    }

    private func allowSleep(_ noticeID: Int) {
        permission.withLock(\.self)?(noticeID)
    }
}

final class SystemSleepObserver: HostSystemSleepObserving {
    static let messageLimit: Duration = .seconds(2)

    private let registration = Mutex<SystemSleepRegistration?>(nil)

    func startObserving(beforeSleep: @escaping BeforeSystemSleep, afterWake: @escaping AfterSystemWake) {
        let next = SystemSleepRegistration(relay: SystemSleepRelay(
            limit: Self.messageLimit,
            beforeSleep: beforeSleep,
            afterWake: afterWake
        ))
        registration.withLock { $0 = next }
    }

    func stopObserving() {
        registration.withLock { $0 = nil }
    }
}

private final class SystemPowerConnection: Sendable {
    private let connection: io_connect_t

    init(_ connection: io_connect_t) {
        self.connection = connection
    }

    deinit {
        IOServiceClose(connection)
    }

    func allowSleep(_ noticeID: Int) {
        IOAllowPowerChange(connection, noticeID)
    }
}

private final class SystemSleepRegistration: @unchecked Sendable {
    private let queue = DispatchQueue(label: "uk.co.comonad.vetro.host.system-sleep")
    private let retainedRelay: Unmanaged<SystemSleepRelay>
    private let port: IONotificationPortRef
    private var notifier: io_object_t

    init?(relay: SystemSleepRelay) {
        let retainedRelay = Unmanaged.passRetained(relay)
        var port: IONotificationPortRef?
        var notifier: io_object_t = 0
        let connection = IORegisterForSystemPower(
            retainedRelay.toOpaque(),
            &port,
            { context, _, messageType, argument in
                guard let context else {
                    return
                }
                Unmanaged<SystemSleepRelay>.fromOpaque(context).takeUnretainedValue()
                    .receive(messageType: messageType, noticeID: Int(bitPattern: argument))
            },
            &notifier
        )
        guard connection != 0, let port else {
            retainedRelay.release()
            return nil
        }
        let power = SystemPowerConnection(connection)
        relay.setPermission { power.allowSleep($0) }
        self.retainedRelay = retainedRelay
        self.port = port
        self.notifier = notifier
        IONotificationPortSetDispatchQueue(port, queue)
    }

    deinit {
        queue.sync {
            IODeregisterForSystemPower(&notifier)
            IONotificationPortDestroy(port)
        }
        retainedRelay.release()
    }
}
