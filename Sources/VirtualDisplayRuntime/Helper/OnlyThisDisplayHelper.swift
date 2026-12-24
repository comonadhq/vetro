#if os(macOS)
    import CoreGraphics
    import Dispatch
    import Foundation

    protocol MacScreens {
        func read() -> [MacScreen]?
        func mirror(_ screens: [UInt32], of displayID: UInt32) -> Bool
        func returnToOldLayout()
    }

    struct SystemMacScreens: MacScreens {
        func read() -> [MacScreen]? {
            var count: UInt32 = 0
            guard CGGetOnlineDisplayList(0, nil, &count) == .success else {
                return nil
            }
            var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
            guard CGGetOnlineDisplayList(count, &displays, &count) == .success else {
                return nil
            }
            return displays.prefix(Int(count)).map { display in
                let mirrored = CGDisplayMirrorsDisplay(display)
                return MacScreen(
                    id: display,
                    mirrors: mirrored == kCGNullDirectDisplay ? nil : mirrored,
                    width: CGDisplayPixelsWide(display),
                    height: CGDisplayPixelsHigh(display)
                )
            }
        }

        func mirror(_ screens: [UInt32], of displayID: UInt32) -> Bool {
            var change: CGDisplayConfigRef?
            guard CGBeginDisplayConfiguration(&change) == .success else {
                return false
            }
            for screen in screens where CGConfigureDisplayMirrorOfDisplay(change, screen, displayID) != .success {
                CGCancelDisplayConfiguration(change)
                return false
            }
            return CGCompleteDisplayConfiguration(change, .forAppOnly) == .success
        }

        func returnToOldLayout() {
            CGRestorePermanentDisplayConfiguration()
        }
    }

    @MainActor
    public final class OnlyThisDisplayHelper {
        private static let pause: Duration = .milliseconds(250)

        private let screens: any MacScreens
        private let sayReady: () -> Void
        private var rule: OnlyThisDisplayRule
        private var isReady = false
        private var hasEnded = false

        public convenience init?(arguments: [String]) {
            guard arguments.count == 3, arguments[1] == Self.word, let displayID = UInt32(arguments[2]) else {
                return nil
            }
            self.init(displayID: displayID, screens: SystemMacScreens()) {
                try? FileHandle.standardOutput.write(contentsOf: Data("\(Self.readyLine)\n".utf8))
            }
        }

        init(displayID: UInt32, screens: any MacScreens, sayReady: @escaping () -> Void) {
            rule = OnlyThisDisplayRule(displayID: displayID)
            self.screens = screens
            self.sayReady = sayReady
        }

        public func run() async -> Never {
            signal(SIGPIPE, SIG_IGN)
            setpgid(0, 0)
            await watch(STDIN_FILENO)
            exit(EXIT_SUCCESS)
        }

        func watch(_ pipe: Int32) async {
            let steps = Task {
                while tick() {
                    try? await Task.sleep(for: Self.pause)
                }
                end()
            }
            let host = DispatchSource.makeReadSource(fileDescriptor: pipe, queue: .main)
            host.setEventHandler {
                MainActor.assumeIsolated {
                    var byte: UInt8 = 0
                    if read(pipe, &byte, 1) <= 0 {
                        self.end()
                        steps.cancel()
                        host.cancel()
                    }
                }
            }
            host.resume()
            await steps.value
            host.cancel()
        }

        func tick() -> Bool {
            guard !hasEnded else {
                return false
            }
            guard let read = screens.read() else {
                return true
            }
            switch rule.next(read) {
            case .wait:
                return true
            case .ready:
                if !isReady {
                    isReady = true
                    sayReady()
                }
                return true
            case let .mirror(apart):
                return screens.mirror(apart, of: rule.displayID)
            case .end:
                return false
            }
        }

        func end() {
            guard !hasEnded else {
                return
            }
            hasEnded = true
            screens.returnToOldLayout()
        }
    }

    public extension OnlyThisDisplayHelper {
        nonisolated static let readyLine = "on"

        nonisolated static func arguments(for displayID: UInt32) -> [String] {
            [word, String(displayID)]
        }
    }

    private extension OnlyThisDisplayHelper {
        nonisolated static let word = "only-this-display"
    }
#endif
