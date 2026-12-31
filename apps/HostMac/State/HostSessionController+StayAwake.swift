import Foundation

extension HostSessionController {
    var awakeFacts: HostAwakeFacts {
        HostAwakeFacts(
            isWanted: sharing.staysAwake,
            isSharing: sharing.isManaged && sharing.wish == .on,
            hasDevice: hasLoadedDevice,
            hasPower: power.source.hasPower
        )
    }

    var offersToStayAwake: Bool {
        !sharing.setup.isOpen && !sharing.staysAwake && !sharing.hasOfferedToStayAwake && hasLoadedDevice
            && (tailscaleRoute != nil || cloudflareState.activeRoute != nil)
    }

    private var hasLoadedDevice: Bool {
        guard case let .loaded(count) = sharing.devices else {
            return false
        }
        return count > 0
    }

    func setStaysAwake(_ staysAwake: Bool) {
        sharing.staysAwake = staysAwake
        sharing.setup.hasActedOnWays = true
        sharing.settings.setStaysAwake(staysAwake)
        endOfferToStayAwake()
        updateAwakeHold()
    }

    func endOfferToStayAwake() {
        sharing.hasOfferedToStayAwake = true
        sharing.settings.setHasOfferedToStayAwake(true)
    }

    func followPowerSource() {
        power.source.startObserving { [weak self] in self?.updateAwakeHold() }
        updateAwakeHold()
    }

    func stopFollowingPowerSource() {
        power.source.stopObserving()
        power.awakeHold.set(false)
    }

    func updateAwakeHold() {
        power.awakeHold.set(holdsMacAwake(awakeFacts))
    }
}
