#if os(macOS)
    import AppKit

    struct MacScreenArea: Equatable, Sendable {
        let displayID: UInt32
        let frame: CGRect
        let isMirrored: Bool
    }

    @MainActor
    protocol BlackWindows: AnyObject {
        func screens() -> [MacScreenArea]
        func cover(_ screens: [MacScreenArea], isVisible: Bool)
        func followScreens(_ onChange: @escaping @MainActor () -> Void)
    }

    @MainActor
    public final class BlackScreensHelper {
        private let windows: any BlackWindows
        private let sayReady: () -> Void
        private var leftOut: UInt32?
        private var isVisible = false
        private var orders = BlackScreensOrders()
        private var macApp: (any DispatchSourceProcess)?

        public convenience init?(arguments: [String]) {
            guard arguments.count == 3, arguments[1] == Self.word, let displayID = UInt32(arguments[2]) else {
                return nil
            }
            self.init(leavingOut: displayID == 0 ? nil : displayID, windows: SystemBlackWindows()) {
                try? FileHandle.standardOutput.write(contentsOf: Data("\(Self.readyLine)\n".utf8))
            }
        }

        init(leavingOut displayID: UInt32?, windows: any BlackWindows, sayReady: @escaping () -> Void) {
            leftOut = displayID
            self.windows = windows
            self.sayReady = sayReady
        }

        public func run() async -> Never {
            let macAppID = getppid()
            guard macAppID != Self.launchdID else {
                _exit(EXIT_SUCCESS)
            }
            Self.follow(.standardInput, onEnd: { _exit(EXIT_SUCCESS) }, onOrders: { [self] bytes in
                Self.onTheRunLoop { self.take(bytes) }
            })
            macApp = Self.followEnd(of: macAppID) { _exit(EXIT_SUCCESS) }
            Self.onTheRunLoop { [self] in runApp() }
            await withUnsafeContinuation { (_: UnsafeContinuation<Never, Never>) in }
        }

        nonisolated static func onTheRunLoop(_ step: @escaping @MainActor @Sendable () -> Void) {
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
                MainActor.assumeIsolated { step() }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }

        private func runApp() -> Never {
            let app = NSApplication.shared
            guard app.setActivationPolicy(.accessory) else {
                exit(EXIT_FAILURE)
            }
            start()
            app.run()
            exit(EXIT_SUCCESS)
        }

        nonisolated static func follow(
            _ pipe: FileHandle,
            onEnd: @escaping @Sendable () -> Void,
            onOrders: @escaping @Sendable (Data) -> Void
        ) {
            pipe.readabilityHandler = { pipe in
                let bytes = pipe.availableData
                guard !bytes.isEmpty else {
                    pipe.readabilityHandler = nil
                    onEnd()
                    return
                }
                onOrders(bytes)
            }
        }

        nonisolated static func followEnd(
            of processID: pid_t,
            onEnd: @escaping @Sendable () -> Void
        ) -> any DispatchSourceProcess {
            let source = DispatchSource.makeProcessSource(
                identifier: processID,
                eventMask: .exit,
                queue: .global(qos: .userInitiated)
            )
            source.setEventHandler(handler: onEnd)
            source.activate()
            if kill(processID, 0) == -1, errno == ESRCH {
                onEnd()
            }
            return source
        }

        func start() {
            windows.followScreens { [weak self] in self?.coverScreens() }
            coverScreens()
            sayReady()
        }

        func take(_ bytes: Data) {
            for order in orders.take(bytes) {
                switch order {
                case .show: isVisible = true
                case let .leaveOut(displayID): leftOut = displayID
                }
                coverScreens()
            }
        }

        private func coverScreens() {
            let covered = windows.screens().filter { $0.displayID != leftOut || $0.isMirrored }
            windows.cover(covered, isVisible: isVisible)
        }
    }

    public extension BlackScreensHelper {
        nonisolated static let readyLine = "ready"

        nonisolated static func arguments(leavingOut displayID: UInt32?) -> [String] {
            [word, String(displayID ?? 0)]
        }
    }

    private extension BlackScreensHelper {
        nonisolated static let word = "black-screens"
        nonisolated static let launchdID: pid_t = 1
    }
#endif
