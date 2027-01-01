import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@MainActor
@Suite("Vetro offers alerts at the moment that proves them", .serialized)
struct AlertOfferTests {
    private static func phone(route: Bool = true) async throws -> SessionPhone {
        let phone = try await SessionPhone.start()
        phone.store.alerts = ClientAlerts(
            receiver: route ? FixtureAlertReceiver() : NoAlertReceiver(),
            preferences: InMemoryClientPreferenceBackend()
        )
        phone.store.closeAwayOffer()
        return phone
    }

    @Test("The offer comes after the first answer and not before [control:alert-offer-moment]")
    func offerComesAfterAnAnswer() async throws {
        let phone = try await Self.phone()
        #expect(!phone.store.offersAlerts)
        for event in [SessionEvent.connected, .requested, .expired, .withdrawn] {
            phone.store.history.record(event, of: nil)
            #expect(!phone.store.offersAlerts, "\(event)")
        }
        phone.store.history.record(.denied, of: nil)
        #expect(phone.store.offersAlerts)
        phone.store.alerts.turn(true)
        #expect(!phone.store.offersAlerts)
        await phone.stop()
    }

    @Test("Not Now closes the offer for good, and the switch stays in Settings [control:alert-offer-closed]")
    func notNowClosesTheOffer() async throws {
        let phone = try await Self.phone()
        let preferences = InMemoryClientPreferenceBackend()
        phone.store.alerts = ClientAlerts(receiver: FixtureAlertReceiver(), preferences: preferences)
        phone.store.history.record(.approved, of: nil)
        #expect(phone.store.offersAlerts)
        phone.store.closeAlertOffer()
        #expect(!phone.store.offersAlerts)
        #expect(ClientAlerts(receiver: FixtureAlertReceiver(), preferences: preferences).isOfferClosed)
        #expect(phone.store.canTurnOnAlerts)
        phone.store.openAlertSettings()
        #expect(phone.store.openPage == .settings)
        #expect(phone.store.shownFunction == .macAlerts)
        await phone.stop()
    }

    @Test("The page names the step on the Mac until an alert arrives [control:alert-page-step]")
    func pageNamesTheStepOnTheMac() async throws {
        let phone = try await Self.phone()
        func page() async throws -> String {
            try await recognizeRenderedLines(
                in: AlertsSettingsView(store: phone.store),
                size: CGSize(width: 402, height: 600),
                style: .light
            ).map(\.text).joined(separator: " ")
        }
        #expect(try await !page().contains("Alert My Phone"))
        phone.store.alerts.turn(true)
        #expect(try await page().contains("Alert My Phone"))
        #expect(try await page().contains("One more step"))
        phone.store.alerts.noteArrival()
        let ready = try await page()
        #expect(ready.contains("arrived here") && ready.contains("Alert My Phone"), "\(ready)")
        await phone.stop()
    }

    @Test("A build with no alerts offers nothing [control:alert-offer-no-build]")
    func buildWithNoAlertsOffersNothing() async throws {
        let phone = try await Self.phone(route: false)
        phone.store.history.record(.approved, of: nil)
        #expect(!phone.store.offersAlerts && !phone.store.canTurnOnAlerts)
        await phone.stop()
    }

    @Test("An iPad shows the offer on the page of the Mac [control:alert-offer-ipad]")
    func iPadShowsTheOffer() async throws {
        let phone = try await Self.phone()
        let page = MacPageView(
            store: phone.store,
            host: phone.studio,
            isTyping: false,
            onOpen: { _ in },
            onOpenTailnetSignIn: { _ in }
        )
        func words() async throws -> String {
            try await recognizeRenderedLines(in: page, size: CGSize(width: 740, height: 1000), style: .light)
                .map(\.text).joined(separator: " ")
        }
        #expect(try await !words().contains("Turn On Alerts"))
        phone.store.history.record(.approved, of: nil)
        #expect(try await words().contains("Turn On Alerts"))
        await phone.stop()
    }
}
