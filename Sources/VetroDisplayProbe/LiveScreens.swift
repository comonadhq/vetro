#if os(macOS)
    import AppKit
    import ColorSync
    import CoreGraphics
    import Foundation
    import VirtualDisplayRuntime

    enum LiveScreens {
        static func read() -> ScreenLayout? {
            var count: UInt32 = 0
            guard CGGetOnlineDisplayList(0, nil, &count) == .success else {
                return nil
            }
            var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
            guard CGGetOnlineDisplayList(count, &displays, &count) == .success else {
                return nil
            }
            return ScreenLayout(screens: displays.prefix(Int(count)).map(place))
        }

        private static func place(_ display: CGDirectDisplayID) -> ScreenPlace {
            let mode = CGDisplayCopyDisplayMode(display)
            let bounds = CGDisplayBounds(display)
            let mirrored = CGDisplayMirrorsDisplay(display)
            return ScreenPlace(
                id: name(of: display),
                isVetro: CGDisplayVendorNumber(display) == CoreGraphicsVirtualDisplayDriver.vendorID,
                isMain: CGMainDisplayID() == display,
                mirrors: mirrored == kCGNullDirectDisplay ? nil : name(of: mirrored),
                x: Int(bounds.minX),
                y: Int(bounds.minY),
                width: mode?.width ?? Int(bounds.width),
                height: mode?.height ?? Int(bounds.height),
                pixelWidth: mode?.pixelWidth ?? 0,
                refreshRate: Int((mode?.refreshRate ?? 0).rounded())
            )
        }

        private static func name(of display: CGDirectDisplayID) -> String {
            guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
                  let text = CFUUIDCreateString(nil, uuid)
            else {
                return "display \(display)"
            }
            return text as String
        }

        static var isHostRunning: Bool {
            !NSRunningApplication.runningApplications(withBundleIdentifier: "uk.co.comonad.vetro.host").isEmpty
        }
    }
#endif
