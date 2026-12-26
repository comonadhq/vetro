#if os(macOS)
    import CoreGraphics
    import Foundation
    import Synchronization

    public protocol BlackScreensHolding: Sendable {
        func start(leavingOut displayID: UInt32?) async -> (any BlackScreensHold)?
    }

    public protocol BlackScreensHold: Sendable {
        var processID: Int32 { get }
        func show() -> Bool
        func leaveOut(_ displayID: UInt32?)
        func end()
        func waitUntilGone() async
    }

    public struct HelperBlackScreens: BlackScreensHolding {
        private let executableURL: URL
        private let arguments: @Sendable (UInt32?) -> [String]
        private let startLimit: Duration
        private let endLimit: Duration

        public init(
            executableURL: URL,
            arguments: @escaping @Sendable (UInt32?) -> [String] = BlackScreensHelper.arguments(leavingOut:),
            startLimit: Duration = .seconds(3),
            endLimit: Duration = .seconds(1)
        ) {
            self.executableURL = executableURL
            self.arguments = arguments
            self.startLimit = startLimit
            self.endLimit = endLimit
        }

        public func start(leavingOut displayID: UInt32?) async -> (any BlackScreensHold)? {
            guard let helper = HelperProcess(executableURL, arguments: arguments(displayID)) else {
                return nil
            }
            let hold = HelperBlackScreensHold(helper, endLimit: endLimit)
            guard await helper.firstLine(within: startLimit) == BlackScreensHelper.readyLine else {
                hold.end()
                return nil
            }
            return hold
        }
    }

    final class HelperBlackScreensHold: BlackScreensHold {
        let processID: Int32
        private let exit: Task<Void, Never>
        private let endLimit: Duration
        private let input: Mutex<FileHandle?>

        init(_ helper: HelperProcess, endLimit: Duration) {
            processID = helper.processID
            exit = helper.exit
            self.endLimit = endLimit
            input = Mutex(helper.input)
        }

        func show() -> Bool {
            send(BlackScreensOrders.show)
        }

        func leaveOut(_ displayID: UInt32?) {
            _ = send(BlackScreensOrders.leaveOut(displayID))
        }

        func end() {
            let openInput = input.withLock { input in
                defer { input = nil }
                return input
            }
            guard let openInput else {
                return
            }
            try? openInput.close()
            Task { [exit, endLimit, processID] in
                if await TeardownDeadline.wait(for: exit, until: .now + endLimit) == nil {
                    kill(processID, SIGKILL)
                }
            }
        }

        func waitUntilGone() async {
            await exit.value
        }

        private func send(_ bytes: Data) -> Bool {
            input.withLock { input in
                input.map { (try? $0.write(contentsOf: bytes)) != nil } ?? false
            }
        }
    }

    public enum MacScreensOfItsOwn {
        public static func areConnected() -> Bool {
            guard let screens = SystemMacScreens().read() else {
                return true
            }
            return screens.contains { CGDisplayVendorNumber($0.id) != CoreGraphicsVirtualDisplayDriver.vendorID }
        }
    }
#endif
