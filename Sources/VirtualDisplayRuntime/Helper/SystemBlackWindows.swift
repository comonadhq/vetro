#if os(macOS)
    import AppKit

    @MainActor
    final class SystemBlackWindows: BlackWindows {
        private static let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.assistiveTechHighWindow)) + 1)

        private lazy var windowForTheAppList = Self.blackWindow(CGRect(x: 0, y: 0, width: 1, height: 1))
        private var windows: [UInt32: NSWindow] = [:]
        private var observer: (any NSObjectProtocol)?

        func screens() -> [MacScreenArea] {
            let mirrored = Set((SystemMacScreens().read() ?? []).compactMap(\.mirrors))
            return NSScreen.screens.compactMap { screen in
                let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
                return number.map { number in
                    MacScreenArea(
                        displayID: number.uint32Value,
                        frame: screen.frame,
                        isMirrored: mirrored.contains(number.uint32Value)
                    )
                }
            }
        }

        func cover(_ screens: [MacScreenArea], isVisible: Bool) {
            windowForTheAppList.orderFrontRegardless()
            let covered = Set(screens.map(\.displayID))
            for (displayID, window) in windows where !covered.contains(displayID) {
                window.orderOut(nil)
                windows[displayID] = nil
            }
            for screen in screens {
                let window = windows[screen.displayID] ?? Self.blackWindow(screen.frame)
                windows[screen.displayID] = window
                window.setFrame(screen.frame, display: true)
                window.alphaValue = isVisible ? 1 : 0
                window.orderFrontRegardless()
            }
        }

        func followScreens(_ onChange: @escaping @MainActor () -> Void) {
            observer = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: nil
            ) { _ in
                MainActor.assumeIsolated { onChange() }
            }
        }

        private static func blackWindow(_ frame: CGRect) -> NSWindow {
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.backgroundColor = .black
            window.isOpaque = true
            window.hasShadow = false
            window.canHide = false
            window.animationBehavior = .none
            window.ignoresMouseEvents = true
            window.level = level
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.alphaValue = 0
            return window
        }
    }
#endif
