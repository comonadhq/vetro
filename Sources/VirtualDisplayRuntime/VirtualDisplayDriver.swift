#if os(macOS)
    import CapturePipeline
    import CoreProtocol
    import Dispatch
    import Foundation
    import VirtualDisplaySPI

    public struct VirtualDisplayHandleInfo: Equatable, Sendable {
        public let leaseID: UUID
        public let displayID: UInt32

        public init(leaseID: UUID, displayID: UInt32) {
            self.leaseID = leaseID
            self.displayID = displayID
        }
    }

    public protocol VirtualDisplayDriver: Sendable {
        func isAvailable() async -> Bool
        func createDisplay(
            name: String,
            mode: RetinaDisplayMode,
            serial: UInt32
        ) async -> VirtualDisplayHandleInfo?
        func createDisplay(
            name: String,
            mode: RetinaDisplayMode,
            serial: UInt32,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> VirtualDisplayHandleInfo?
        func applyMode(leaseID: UUID, mode: RetinaDisplayMode) async -> Bool
        func applyMode(
            leaseID: UUID,
            mode: RetinaDisplayMode,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> Bool
        func releaseDisplay(leaseID: UUID) async
        func releaseDisplay(
            leaseID: UUID,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> Bool
        func isDisplayOnline(_ displayID: UInt32) async -> Bool
    }

    public extension VirtualDisplayDriver {
        func createDisplay(
            name: String,
            mode: RetinaDisplayMode,
            serial: UInt32,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> VirtualDisplayHandleInfo? {
            guard isAuthorized() else {
                return nil
            }
            return await createDisplay(name: name, mode: mode, serial: serial)
        }

        func applyMode(
            leaseID: UUID,
            mode: RetinaDisplayMode,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> Bool {
            guard isAuthorized() else {
                return false
            }
            return await applyMode(leaseID: leaseID, mode: mode)
        }

        func releaseDisplay(
            leaseID: UUID,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> Bool {
            guard isAuthorized() else {
                return false
            }
            await releaseDisplay(leaseID: leaseID)
            return true
        }
    }

    public actor CoreGraphicsVirtualDisplayDriver: VirtualDisplayDriver {
        public static let vendorID: UInt32 = 0x5654
        public static let productID: UInt32 = 0x0001

        private let callbackQueue = DispatchQueue(label: "uk.co.comonad.vetro.virtual-display.spi")
        private var handles: [UUID: VTVirtualDisplayHandle] = [:]

        public init() {}

        public func isAvailable() async -> Bool {
            VTVirtualDisplaySPIAvailable()
        }

        public func createDisplay(
            name: String,
            mode: RetinaDisplayMode,
            serial: UInt32
        ) async -> VirtualDisplayHandleInfo? {
            var error: NSError?
            guard let handle = VTCreateVirtualDisplay(
                name,
                mode.pointWidth,
                mode.pointHeight,
                RetinaDisplayMode.maxPixelWidth,
                RetinaDisplayMode.maxPixelHeight,
                Self.vendorID,
                Self.productID,
                serial,
                callbackQueue,
                &error
            ) else {
                return nil
            }
            let leaseID = UUID()
            handles[leaseID] = handle
            return VirtualDisplayHandleInfo(leaseID: leaseID, displayID: handle.displayID)
        }

        public func createDisplay(
            name: String,
            mode: RetinaDisplayMode,
            serial: UInt32,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> VirtualDisplayHandleInfo? {
            guard isAuthorized() else {
                return nil
            }
            return await createDisplay(name: name, mode: mode, serial: serial)
        }

        public func applyMode(leaseID: UUID, mode: RetinaDisplayMode) async -> Bool {
            guard let handle = handles[leaseID] else {
                return false
            }
            var error: NSError?
            return VTApplyVirtualDisplayMode(handle, mode.pointWidth, mode.pointHeight, &error)
        }

        public func applyMode(
            leaseID: UUID,
            mode: RetinaDisplayMode,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> Bool {
            guard isAuthorized() else {
                return false
            }
            return await applyMode(leaseID: leaseID, mode: mode)
        }

        public func releaseDisplay(leaseID: UUID) async {
            guard let handle = handles.removeValue(forKey: leaseID) else {
                return
            }
            VTReleaseVirtualDisplayHandle(handle)
        }

        public func releaseDisplay(
            leaseID: UUID,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> Bool {
            guard isAuthorized() else {
                return false
            }
            await releaseDisplay(leaseID: leaseID)
            return true
        }
    }

    public extension CoreGraphicsVirtualDisplayDriver {
        nonisolated func isDisplayOnline(_ displayID: UInt32) async -> Bool {
            VTIsDisplayOnline(displayID)
        }
    }
#endif
