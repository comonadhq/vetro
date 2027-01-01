extension WorkspaceStore {
    private var hasAnswered: Bool {
        history.entries.contains { [.approved, .denied].contains($0.event) }
    }

    var canTurnOnAlerts: Bool {
        alerts.isInThisBuild && alerts.block == nil && !alerts.isOn
    }

    var offersAlerts: Bool {
        hasAnswered && canTurnOnAlerts && !alerts.isOfferClosed && macToOfferAway == nil
    }

    func closeAlertOffer() {
        alerts.closeOffer()
    }

    func openAlertSettings() {
        shownFunction = .macAlerts
        openPage = .settings
    }
}
