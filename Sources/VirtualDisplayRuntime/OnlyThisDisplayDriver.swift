#if os(macOS)
    import CoreProtocol
    import Foundation

    public actor OnlyThisDisplayDriver: VirtualDisplayDriver {
        private struct Hold {
            let id: UUID
            let displayID: UInt32
            let onEnd: @Sendable () async -> Void
        }

        private let base: any VirtualDisplayDriver
        private let screens: any MacScreensHolding
        private var displayIDs: [UUID: UInt32] = [:]
        private var hold: Hold?
        private var returns: [UInt32: Task<Void, Never>] = [:]
        public private(set) var isOn = false

        public init(
            base: any VirtualDisplayDriver = CoreGraphicsVirtualDisplayDriver(),
            screens: any MacScreensHolding
        ) {
            self.base = base
            self.screens = screens
        }

        public func turnOn(displayID: UInt32, onEnd: @escaping @Sendable () async -> Void) async -> Bool {
            guard displayIDs.values.contains(displayID), hold == nil else {
                return isOn && hold?.displayID == displayID
            }
            let next = Hold(id: UUID(), displayID: displayID, onEnd: onEnd)
            hold = next
            let isHeld = await screens.hold(on: displayID) { [weak self] in
                await self?.holdDidEnd(next.id)
            }
            guard hold?.id == next.id else {
                return false
            }
            isOn = isHeld
            if !isHeld {
                hold = nil
            }
            return isHeld
        }

        public func turnOff() async {
            guard let ended = hold else {
                return
            }
            forget(ended)
            let back = Task { [screens] in await screens.letGo(of: ended.displayID) }
            returns[ended.displayID] = back
            await back.value
        }

        private func holdDidEnd(_ id: UUID) {
            if let ended = hold, ended.id == id {
                forget(ended)
            }
        }

        private func forget(_ ended: Hold) {
            let wasOn = isOn
            hold = nil
            isOn = false
            if wasOn {
                Task { await ended.onEnd() }
            }
        }

        public func isAvailable() async -> Bool {
            await base.isAvailable()
        }

        public func createDisplay(
            name: String,
            mode: RetinaDisplayMode,
            serial: UInt32
        ) async -> VirtualDisplayHandleInfo? {
            await createDisplay(name: name, mode: mode, serial: serial, isAuthorized: { true })
        }

        public func createDisplay(
            name: String,
            mode: RetinaDisplayMode,
            serial: UInt32,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> VirtualDisplayHandleInfo? {
            let info = await base.createDisplay(name: name, mode: mode, serial: serial, isAuthorized: isAuthorized)
            if let info {
                displayIDs[info.leaseID] = info.displayID
            }
            return info
        }

        public func applyMode(leaseID: UUID, mode: RetinaDisplayMode) async -> Bool {
            await base.applyMode(leaseID: leaseID, mode: mode)
        }

        public func applyMode(
            leaseID: UUID,
            mode: RetinaDisplayMode,
            isAuthorized: @escaping @Sendable () -> Bool
        ) async -> Bool {
            await base.applyMode(leaseID: leaseID, mode: mode, isAuthorized: isAuthorized)
        }

        public func releaseDisplay(leaseID: UUID) async {
            if let displayID = displayIDs.removeValue(forKey: leaseID) {
                if hold?.displayID == displayID {
                    await turnOff()
                }
                await returns.removeValue(forKey: displayID)?.value
            }
            await base.releaseDisplay(leaseID: leaseID)
        }
    }

    public extension OnlyThisDisplayDriver {
        nonisolated func isDisplayOnline(_ displayID: UInt32) async -> Bool {
            await base.isDisplayOnline(displayID)
        }
    }
#endif
