#if DEBUG
    import Foundation

    enum PaymentFixture: Equatable {
        case freeDays
        case noFreeDays
        case ended
        case cancel
        case paymentFailed

        func adapter(at now: Date) -> StoreKitEntitlementAdapter {
            StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: FixtureStoreKitBillingClient(fixture: self, now: now),
                currentDate: { now }
            )
        }
    }

    private struct FixtureStoreKitBillingClient: StoreKitBillingClient {
        let fixture: PaymentFixture
        let now: Date

        func loadProducts(ids _: [String]) async throws -> [StoreKitProductInfo] {
            [
                StoreKitProductInfo(
                    id: StoreKitProductID.personalYearly.rawValue,
                    displayName: "Vetro Yearly",
                    displayPrice: "$24.99",
                    freeTrial: fixture == .freeDays ? DateComponents(day: 3) : nil
                ),
                StoreKitProductInfo(
                    id: StoreKitProductID.personalLifetime.rawValue,
                    displayName: "Vetro One-Time",
                    displayPrice: "$49.99"
                )
            ]
        }

        func storefrontCountryCode() async -> String? {
            "USA"
        }

        func currentVerifiedEntitlements() async -> [VerifiedEntitlement] {
            guard fixture == .cancel else {
                return []
            }
            return [VerifiedEntitlement(productID: StoreKitProductID.personalLifetime.rawValue, expirationDate: nil)]
        }

        func latestSubscription() async -> SubscriptionRecord? {
            switch fixture {
            case .freeDays, .noFreeDays:
                nil
            case .ended:
                SubscriptionRecord(endsAt: now.addingTimeInterval(-86400), isFreeTrial: true, renewal: .stops)
            case .cancel:
                SubscriptionRecord(endsAt: now.addingTimeInterval(2 * 86400), isFreeTrial: true, renewal: .renews)
            case .paymentFailed:
                SubscriptionRecord(endsAt: now.addingTimeInterval(-86400), isFreeTrial: true, renewal: .retriesPayment)
            }
        }

        func subscriptionChanges() -> AsyncStream<Void> {
            AsyncStream { $0.finish() }
        }

        func purchase(productID _: String) async throws -> StoreKitPurchaseResult {
            .userCancelled
        }

        func syncAppStore() async throws {}

        func openSubscriptionManagement() async throws {}

        func observeTransactionUpdates(
            onReady: @escaping @Sendable () -> Void,
            onVerifiedChange _: @escaping @Sendable () async -> Void
        ) -> Task<Void, Never> {
            onReady()
            return Task {}
        }
    }
#endif
