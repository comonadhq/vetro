import Foundation

extension HostSessionController {
    func setSharingBadgeObserver(_ observer: ((Bool, Bool) -> Void)?) {
        onSharingBadgeChange = observer
        observer?(isSharingBadgeVisible, isViewOnly)
    }

    func notifyBadgeObserver() {
        onSharingBadgeChange?(isSharingBadgeVisible, isViewOnly)
    }
}
