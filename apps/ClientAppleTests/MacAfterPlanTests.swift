import Foundation
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
@testable import VetroClient

private let onceID = StoreKitProductID.personalLifetime.rawValue
private let boughtOnce = VerifiedEntitlement(productID: onceID, expirationDate: nil)

enum PlanOpening: CaseIterable, Sendable {
    case purchase
    case restore
    case approvalLater
    case approvalAfterTheClose
}

enum PlanLoss: CaseIterable, Sendable {
    case dial
    case session
    case reconnection
}

enum PlanWishEnd: CaseIterable, Sendable {
    case close
    case lock
    case removal
    case otherPage
    case otherSheet
    case otherSheetWhileAParentDecides
}

struct PlanIntroCase: Sendable {
    let details: PlanDetails
    let hadSession: Bool?
    let intro: PlanPageIntro
}

@MainActor
@Suite("The Mac opens after the plan", .serialized, .timeLimit(.minutes(1)))
struct MacAfterPlanTests {
    @Test(
        "Each way to a plan opens the Mac that waited for it [control:plan-opens-mac]",
        arguments: PlanOpening.allCases
    )
    func eachWayToAPlanOpensTheMac(opening: PlanOpening) async throws {
        let billing = CountingStoreKitClient()
        let phone = try await SessionPhone.start(hasPlan: false, doubles: SessionPhoneDoubles(billing: billing))
        let store = phone.store
        try await Self.tapStudio(on: phone)

        switch opening {
        case .purchase:
            billing.setNextPurchaseResult(.verified(boughtOnce))
            #expect(await store.purchasePersonal(.personalLifetime) == .unlocked)
        case .restore:
            billing.setVerifiedEntitlements([boughtOnce])
            #expect(await store.restorePurchases() == .restored)
        case .approvalLater, .approvalAfterTheClose:
            billing.setNextPurchaseResult(.pending)
            #expect(await store.purchasePersonal(.personalLifetime) == .pending)
            if opening == .approvalAfterTheClose { store.closePlanPage() }
            #expect(phone.shelf.last == nil)
            billing.setVerifiedEntitlements([boughtOnce])
            await store.refreshEntitlement()
        }

        try await phone.wait("the Mac") { store.connectionState.isConnected }
        #expect(store.activeConnectedHostPublicKeyHex == phone.studio.publicKeyHex)
        #expect(!store.isPlanPagePresented)
        #expect(store.payment.macAfterPlan == nil)
        #expect(phone.shelf.count == 1)
        await phone.stop()
    }

    @Test(
        "A Mac that lost its plan opens again after a payment [control:plan-renewed-mac]",
        arguments: PlanLoss.allCases
    )
    func renewedPlanOpensTheMacAgain(loss: PlanLoss) async throws {
        let billing = CountingStoreKitClient()
        billing.setVerifiedEntitlements([boughtOnce])
        let phone = try await SessionPhone.start(
            hasPlan: false,
            reconnects: loss == .reconnection,
            doubles: SessionPhoneDoubles(billing: billing)
        )
        let store = phone.store
        if loss == .dial { phone.shelf.holdNext() }
        store.openMac(phone.studio)
        if loss != .dial { try await phone.wait("the Session") { store.connectionState.isConnected } }
        if loss == .reconnection {
            phone.shelf.holdNext()
            await phone.shelf.last?.simulateDrop()
            try await phone.wait("the next dial") { phone.shelf.count == 2 }
        }
        if loss != .session {
            try await phone.wait("the open dial") { await phone.shelf.last?.hasVisitorAtGate == true }
        }

        billing.setVerifiedEntitlements([])
        await store.refreshEntitlement()
        #expect(store.isPlanPagePresented && !store.connectionState.isConnected)
        #expect(store.macAfterPlan?.publicKeyHex == phone.studio.publicKeyHex)
        await phone.shelf.last?.openGate()
        try await phone.wait("the end of the dial") { store.operationState == .idle }

        let dials = phone.shelf.count
        billing.setNextPurchaseResult(.verified(boughtOnce))
        #expect(await store.purchasePersonal(.personalLifetime) == .unlocked)
        try await phone.wait("the Mac") { store.connectionState.isConnected }
        #expect(store.activeConnectedHostPublicKeyHex == phone.studio.publicKeyHex)
        #expect(phone.shelf.count == dials + 1)
        #expect(store.payment.macAfterPlan == nil)
        await phone.stop()
    }

    @Test("Use This Way Now keeps its way through the payment [control:plan-keeps-way]")
    func chosenWayStaysAfterThePayment() async throws {
        let billing = CountingStoreKitClient()
        let phone = try await SessionPhone.start(
            hasPlan: false,
            reconnects: true,
            doubles: SessionPhoneDoubles(billing: billing)
        )
        let store = phone.store
        let second = "lan://127.0.0.2:9443"
        let studio = PairedHostRecord(
            hostName: phone.studio.hostName,
            publicKeyHex: phone.studio.publicKeyHex,
            endpoints: phone.studio.endpoints + [second],
            pairedAtUnixSeconds: phone.studio.pairedAtUnixSeconds,
            lastConnectedAtUnixSeconds: nil
        )
        try await phone.save(studio)
        await store.loadPairedHosts()
        let route = try TransportRoute.parse(second)

        store.openMac(studio, over: route)
        try await phone.wait("the payment page") { store.isPlanPagePresented && store.operationState == .idle }
        billing.setNextPurchaseResult(.verified(boughtOnce))
        #expect(await store.purchasePersonal(.personalLifetime) == .unlocked)
        try await phone.wait("the Mac") { store.connectionState.isConnected }

        #expect(store.activeTransportRoute == route)
        #expect(phone.shelf.count == 1)
        await phone.stop()
    }

    @Test("A wish that ended opens no Mac later [control:plan-wish-ends]", arguments: PlanWishEnd.allCases)
    func endedWishOpensNoMac(end: PlanWishEnd) async throws {
        let billing = CountingStoreKitClient()
        let phone = try await SessionPhone.start(
            isLocked: end == .lock,
            hasPlan: false,
            doubles: SessionPhoneDoubles(billing: billing)
        )
        let store = phone.store
        if end == .lock { #expect(await store.unlockWithFaceID()) }
        try await Self.tapStudio(on: phone)

        switch end {
        case .close:
            store.closePlanPage()
        case .lock:
            await store.handleScenePhaseChange(.background)
            await store.handleScenePhaseChange(.active)
            #expect(await store.unlockWithFaceID())
            #expect(store.macAfterPlan == nil)
            store.isPlanPagePresented = false
        case .removal:
            await store.removeHost(phone.studio)
        case .otherPage:
            store.openPage = .settings
        case .otherSheet, .otherSheetWhileAParentDecides:
            if end == .otherSheetWhileAParentDecides {
                billing.setNextPurchaseResult(.pending)
                #expect(await store.purchasePersonal(.personalLifetime) == .pending)
            }
            store.replacePlanPage()
            #expect(store.payment.macAfterPlan == nil)
        }
        billing.setVerifiedEntitlements([boughtOnce])
        await store.refreshEntitlement()
        store.openPage = nil
        await store.refreshEntitlement()
        try await Task.sleep(for: .milliseconds(100))

        #expect(store.planAccess == .open)
        #expect(phone.shelf.last == nil)
        #expect(store.pendingConnectAttempt == nil)
    }

    @Test("The Mac waits until the person closes the page about an old subscription [control:plan-mac-after-page]")
    func macWaitsForThePageOfTheSubscription() async throws {
        let billing = CountingStoreKitClient()
        billing.setSubscription(SubscriptionRecord(endsAt: .distantFuture, isFreeTrial: true, renewal: .renews))
        billing.setNextPurchaseResult(.verified(boughtOnce))
        let phone = try await SessionPhone.start(hasPlan: false, doubles: SessionPhoneDoubles(billing: billing))
        let store = phone.store
        try await Self.tapStudio(on: phone)

        await store.purchasePersonal(.personalLifetime)
        #expect(store.isPlanPagePresented)
        #expect(phone.shelf.last == nil)

        store.closePlanPage()
        try await phone.wait("the Mac") { store.connectionState.isConnected }
        await phone.stop()
    }

    @Test("The page says first that the pairing worked [control:plan-page-intro]", arguments: [
        PlanIntroCase(details: .none, hadSession: nil, intro: .facts),
        PlanIntroCase(details: .none, hadSession: false, intro: .paired(macName: "Studio Mac")),
        PlanIntroCase(details: .unanswered, hadSession: false, intro: .paired(macName: "Studio Mac")),
        PlanIntroCase(details: .none, hadSession: true, intro: .oneStepLeft(macName: "Studio Mac")),
        PlanIntroCase(details: .ended(.distantPast), hadSession: false, intro: .paired(macName: "Studio Mac")),
        PlanIntroCase(details: .ended(.distantPast), hadSession: true, intro: .facts),
        PlanIntroCase(details: .paymentFailed(openUntil: nil), hadSession: false, intro: .facts),
        PlanIntroCase(details: .once(subscriptionRenewsAt: .distantFuture), hadSession: false, intro: .facts)
    ])
    func pageStartsWithThePairing(row: PlanIntroCase) {
        let mac = row.hadSession.map { hadSession in
            PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: "aa",
                endpoints: [],
                pairedAtUnixSeconds: 100,
                lastConnectedAtUnixSeconds: hadSession ? 101 : 100
            )
        }
        #expect(PlanPageIntro(mac: mac, details: row.details) == row.intro)
    }

    @Test("The page names the paired Mac, its answer and the free days [control:plan-page-paired]")
    func pageNamesThePairedMac() async throws {
        let phone = try await SessionPhone.start(hasPlan: false, reconnects: true)
        try await Self.tapStudio(on: phone)
        #expect(await phone.store.proof(of: phone.studio)?.latencyMs == 5)
        phone.store.payment.proof = MacProof(route: .cloudflareNamedTunnel(hostname: "mac.example.com"), latencyMs: 9)
        #expect(phone.store.wayAfterPairing == nil)

        let rows = try await recognizeRenderedLines(
            in: PersonalUpgradeSheetView(store: phone.store),
            size: CGSize(width: 402, height: 874),
            style: .light,
            waitUntil: { phone.store.productLoad != nil && phone.store.payment.proof != nil }
        )
        let lines = rows.map(\.text).joined(separator: " ")
        let title = try #require(rows.first { $0.text.contains("Studio Mac is paired") })
        for price in ["$24.99 a year", "$49.99 once"] {
            #expect(try #require(rows.first { $0.text.contains(price) }).height > title.height, "\(price)")
        }
        for words in [
            "Studio Mac is paired",
            "Start your 3 free days",
            "Answers in 5 ms",
            "$24.99 a year",
            "$49.99 once"
        ] {
            #expect(lines.contains(words), "\(lines)")
        }
        #expect(!lines.contains("You need the Vetro plan"), "\(lines)")
    }

    @Test("Only a Mac that answers shows a working way [control:plan-page-silent]", arguments: [true, false])
    func onlyAnAnswerShowsAWorkingWay(answers: Bool) async throws {
        let phone = try await SessionPhone.start(hasPlan: false, reconnects: answers)
        try await Self.tapStudio(on: phone)
        #expect(phone.store.wayAfterPairing == nil)

        await phone.store.proveMacAfterPlan()
        let way: MacWay? = answers ? .wifi : nil
        #expect(phone.store.wayAfterPairing == way)
        #expect(phone.store.macAfterPlan?.publicKeyHex == phone.studio.publicKeyHex)
    }

    @Test("While a purchase waits for approval, the page does not say right away [control:plan-page-pending]")
    func pageWaitsForTheApproval() async throws {
        let billing = CountingStoreKitClient()
        billing.setNextPurchaseResult(.pending)
        let phone = try await SessionPhone.start(hasPlan: false, doubles: SessionPhoneDoubles(billing: billing))
        try await Self.tapStudio(on: phone)
        #expect(await phone.store.purchasePersonal(.personalYearly) == .pending)

        let rows = try await recognizeRenderedLines(
            in: PersonalUpgradeSheetView(store: phone.store),
            size: CGSize(width: 402, height: 874),
            style: .light,
            waitUntil: { phone.store.productLoad != nil }
        )
        let lines = rows.map(\.text).joined(separator: " ")
        #expect(lines.contains("Studio Mac is paired"), "\(lines)")
        #expect(lines.contains("once your purchase is approved"), "\(lines)")
        #expect(!lines.contains("right away"), "\(lines)")
    }

    private static func tapStudio(on phone: SessionPhone) async throws {
        phone.store.openMac(phone.studio)
        try await phone.wait("the payment page") {
            phone.store.isPlanPagePresented && phone.store.operationState == .idle
        }
        #expect(phone.shelf.last == nil)
    }
}
