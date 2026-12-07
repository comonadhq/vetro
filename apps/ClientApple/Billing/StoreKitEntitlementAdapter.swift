import CoreProtocol
import Foundation
import StoreKit
import TransportCore
#if canImport(UIKit)
    import UIKit
#endif

enum ClientSubscriptionTier: String, Codable, Equatable, Sendable {
    case free
    case personalYearly
    case personalLifetime
    case selfBuilt

    var displayName: String {
        switch self {
        case .free:
            "Free"
        case .personalYearly:
            "Personal Yearly"
        case .personalLifetime:
            "Personal Lifetime"
        case .selfBuilt:
            "Self-Built"
        }
    }
}

enum StoreKitProductID: String, CaseIterable, Sendable {
    case personalYearly = "uk.co.comonad.vetro.personal.yearly"
    case personalLifetime = "uk.co.comonad.vetro.personal.lifetime"

    var planSubtitle: String {
        switch self {
        case .personalYearly:
            "Yearly subscription for unlimited Macs, Device Groups and your own Cloudflare Tunnel"
        case .personalLifetime:
            "One-time purchase for unlimited Macs, Device Groups and your own Cloudflare Tunnel"
        }
    }
}

enum HostAccessLevel: Equatable, Sendable {
    case fullControl
    case readOnlyDueToTierLimit
}

enum UpgradePromptReason: Equatable, Sendable {
    case additionalHost(includedHostName: String?)
    case deviceGroups
    case cloudflareTunnel
    case readOnlyHost(hostName: String)
    case manual

    init(_ denial: RouteDenial, includedHostName: String?) {
        switch denial {
        case .extraHost:
            self = .additionalHost(includedHostName: includedHostName)
        case .cloudflareTunnel:
            self = .cloudflareTunnel
        }
    }

    var headline: String {
        switch self {
        case let .additionalHost(includedHostName?):
            "\(Self.freeLimit) Your included Mac is \(includedHostName). Vetro Personal adds unlimited Macs."
        case .additionalHost(nil):
            "\(Self.freeLimit) Vetro Personal adds unlimited Macs."
        case .deviceGroups:
            "Organize Macs with Device Groups in Vetro Personal."
        case .cloudflareTunnel:
            "Your own Cloudflare Tunnel needs Vetro Personal. "
                + "Free still reaches 1 Mac on the local network or Tailscale."
        case let .readOnlyHost(hostName):
            "\(hostName) is read-only. \(Self.freeLimit)"
        case .manual:
            "Unlock unlimited Macs, Device Groups and your own Cloudflare Tunnel."
        }
    }

    private static let freeLimit = "Free includes 1 Mac on the local network or Tailscale."
}

enum PurchaseOutcome: Equatable, Sendable {
    case unlocked(ClientSubscriptionTier)
    case pending
    case userCancelled
    case failed(String)
}

enum PersonalUpgradeCopy {
    static let title = "Vetro Personal"
    static let subtitle = "Control unlimited Macs, organize them into Device Groups and use your own Cloudflare Tunnel."
    static let readOnlyNote = "Your existing paired Macs are never deleted if a subscription ends."
    static let restoreLabel = "Restore Purchases"
    static let pendingLabel = "Purchase is pending approval. Your tier will update once approved."
    static let pricesUnavailable = "Prices are not available right now."
    static let noPlansForSale = "The App Store has no Vetro Personal plans for this country or region."
    static let retryLabel = "Try Again"

    static func appStoreCountryLine(countryCode: String?) -> String? {
        guard let countryCode, let country = Locale(identifier: "en").localizedString(forRegionCode: countryCode) else {
            return nil
        }
        return "App Store country or region: \(country)"
    }

    static var appStoreVisibleStrings: [String] {
        [title, subtitle, readOnlyNote, restoreLabel, pendingLabel, pricesUnavailable, noPlansForSale, retryLabel]
            + StoreKitProductID.allCases.map(\.planSubtitle)
            + [UpgradePromptReason.additionalHost(includedHostName: nil), .deviceGroups, .cloudflareTunnel, .manual]
            .map(\.headline)
    }
}

struct ClientEntitlementSnapshot: Equatable, Sendable {
    let mode: EntitlementMode
    let tier: ClientSubscriptionTier
    let hasPendingPurchase: Bool
    let expiresAt: Date?

    init(
        mode: EntitlementMode,
        tier: ClientSubscriptionTier,
        hasPendingPurchase: Bool,
        expiresAt: Date? = nil
    ) {
        self.mode = mode
        self.tier = tier
        self.hasPendingPurchase = hasPendingPurchase
        self.expiresAt = expiresAt
    }

    static func initial(for mode: EntitlementMode = EntitlementMode.buildDefault) -> Self {
        switch mode {
        case .selfBuilt:
            Self(mode: .selfBuilt, tier: .selfBuilt, hasPendingPurchase: false)
        case .storeKitManaged:
            Self(mode: .storeKitManaged, tier: .free, hasPendingPurchase: false)
        }
    }

    func isExpired(at now: Date) -> Bool {
        guard tier == .personalYearly, let expiresAt else {
            return false
        }
        return expiresAt <= now
    }

    func effectiveSnapshot(at now: Date) -> Self {
        guard isExpired(at: now) else {
            return self
        }
        return Self(
            mode: mode,
            tier: .free,
            hasPendingPurchase: hasPendingPurchase,
            expiresAt: nil
        )
    }

    var hasUnlimitedHosts: Bool {
        tier != .free
    }

    var canManageDeviceGroups: Bool {
        tier != .free
    }

    var canUseManagedRelay: Bool {
        false
    }

    func hostAllowance(forHostPublicKeyHex publicKeyHex: String, in hosts: [PairedHostRecord]) -> HostAllowance {
        switch tier {
        case .personalYearly, .personalLifetime:
            return .personal
        case .selfBuilt:
            return .selfBuilt
        case .free:
            guard let included = includedHost(in: hosts), included.publicKeyHex != publicKeyHex else {
                return .free(.included)
            }
            return .free(.extra)
        }
    }

    func accessLevel(for host: PairedHostRecord, in hosts: [PairedHostRecord]) -> HostAccessLevel {
        switch hostAllowance(forHostPublicKeyHex: host.publicKeyHex, in: hosts) {
        case .free(.extra):
            .readOnlyDueToTierLimit
        case .free(.included), .personal, .selfBuilt:
            .fullControl
        }
    }

    func canPairHost(publicKeyHex: String, existingHosts: [PairedHostRecord]) -> Bool {
        if hasUnlimitedHosts || existingHosts.isEmpty {
            return true
        }
        return existingHosts.contains { $0.publicKeyHex == publicKeyHex }
    }

    func includedHost(in hosts: [PairedHostRecord]) -> PairedHostRecord? {
        guard tier == .free else {
            return nil
        }
        return hosts.min { lhs, rhs in
            if lhs.pairedAtUnixSeconds != rhs.pairedAtUnixSeconds {
                return lhs.pairedAtUnixSeconds < rhs.pairedAtUnixSeconds
            }
            return lhs.publicKeyHex < rhs.publicKeyHex
        }
    }
}

struct LiveStoreKitBillingClient: StoreKitBillingClient {
    private let currentDate: @Sendable () -> Date

    init(currentDate: @escaping @Sendable () -> Date = { Date() }) {
        self.currentDate = currentDate
    }

    func loadProducts(ids: [String]) async throws -> [StoreKitProductInfo] {
        let products = try await Product.products(for: ids)
        return products.map { product in
            StoreKitProductInfo(
                id: product.id,
                displayName: product.displayName,
                displayPrice: product.displayPrice
            )
        }
    }

    func storefrontCountryCode() async -> String? {
        await Storefront.current?.countryCode
    }

    func currentVerifiedEntitlements() async -> [VerifiedEntitlement] {
        var entitlements: [VerifiedEntitlement] = []
        let now = currentDate()
        for await result in Transaction.currentEntitlements {
            guard case let .verified(transaction) = result else {
                continue
            }
            if transaction.revocationDate != nil {
                continue
            }
            if let expirationDate = transaction.expirationDate, expirationDate <= now {
                continue
            }
            entitlements.append(
                VerifiedEntitlement(
                    productID: transaction.productID,
                    expirationDate: transaction.expirationDate
                )
            )
        }
        return entitlements
    }

    func purchase(productID: String) async throws -> StoreKitPurchaseResult {
        let products = try await Product.products(for: [productID])
        guard let product = products.first else {
            return .unverified("Product \(productID) is unavailable.")
        }
        #if canImport(UIKit)
            guard let result = try await purchaseInActiveScene(product) else {
                return .unverified("App must be active to complete purchases.")
            }
        #else
            let result = try await product.purchase()
        #endif
        switch result {
        case let .success(verification):
            switch verification {
            case let .verified(transaction):
                await transaction.finish()
                return .verified(productID: transaction.productID)
            case let .unverified(_, verificationError):
                return .unverified(verificationError.localizedDescription)
            }
        case .pending:
            return .pending
        case .userCancelled:
            return .userCancelled
        @unknown default:
            return .unverified("Unknown StoreKit purchase outcome.")
        }
    }

    func syncAppStore() async throws {
        try await AppStore.sync()
    }

    func observeTransactionUpdates(
        onReady: @escaping @Sendable () -> Void,
        onVerifiedChange: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never> {
        Task.detached {
            var iterator = Transaction.updates.makeAsyncIterator()
            onReady()
            while !Task.isCancelled, let result = await iterator.next() {
                if Task.isCancelled {
                    break
                }
                if case let .verified(transaction) = result {
                    await transaction.finish()
                    if Task.isCancelled {
                        break
                    }
                    await onVerifiedChange()
                }
            }
        }
    }

    #if canImport(UIKit)
        @MainActor
        private func purchaseInActiveScene(_ product: Product) async throws -> Product.PurchaseResult? {
            guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
            else {
                return nil
            }
            return try await product.purchase(confirmIn: scene)
        }
    #endif
}

actor StoreKitEntitlementAdapter {
    let entitlementMode: EntitlementMode
    nonisolated let currentDate: @Sendable () -> Date
    private let billingClient: any StoreKitBillingClient
    private(set) var storeKitCallCount = 0
    private var hasPendingPurchase = false
    private var updatesTask: Task<Void, Never>?

    init(
        entitlementMode: EntitlementMode = EntitlementMode.buildDefault,
        billingClient: any StoreKitBillingClient = LiveStoreKitBillingClient(),
        currentDate: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.entitlementMode = entitlementMode
        self.billingClient = billingClient
        self.currentDate = currentDate
    }

    func startObservingUpdates(onChange: @escaping @Sendable (ClientEntitlementSnapshot) async -> Void) async {
        guard entitlementMode.requiresSubscriptionCheck, updatesTask == nil else {
            return
        }
        await withCheckedContinuation { continuation in
            updatesTask = billingClient.observeTransactionUpdates(
                onReady: { continuation.resume() },
                onVerifiedChange: { [weak self] in
                    guard let self else {
                        return
                    }
                    let updated = await self.verifyEntitlement()
                    await onChange(updated)
                }
            )
        }
    }

    var isObservingUpdates: Bool {
        updatesTask != nil
    }

    func stopObservingUpdates() async {
        guard let task = updatesTask else {
            return
        }
        task.cancel()
        await task.value
        if updatesTask == task {
            updatesTask = nil
        }
    }

    func checkTier() async -> ClientEntitlementSnapshot {
        await verifyEntitlement()
    }

    func verifyEntitlement() async -> ClientEntitlementSnapshot {
        guard entitlementMode.requiresSubscriptionCheck else {
            return ClientEntitlementSnapshot.initial(for: .selfBuilt)
        }
        storeKitCallCount += 1
        let entitlements = await billingClient.currentVerifiedEntitlements()
        let (resolvedTier, expiresAt) = Self.resolveEntitlement(from: entitlements, now: currentDate())
        if resolvedTier != .free {
            hasPendingPurchase = false
        }
        return ClientEntitlementSnapshot(
            mode: .storeKitManaged,
            tier: resolvedTier,
            hasPendingPurchase: hasPendingPurchase,
            expiresAt: expiresAt
        )
    }

    func loadProducts() async -> StoreProductLoad {
        guard entitlementMode.requiresSubscriptionCheck else {
            return .loaded([], storefrontCountryCode: nil)
        }
        storeKitCallCount += 1
        let loaded: [StoreKitProductInfo]
        do {
            loaded = try await billingClient.loadProducts(ids: StoreKitProductID.allCases.map(\.rawValue))
        } catch {
            return .failed(reason: error.localizedDescription)
        }
        guard !loaded.isEmpty else {
            return .failed(reason: PersonalUpgradeCopy.noPlansForSale)
        }
        return await .loaded(
            loaded.sorted { $0.id < $1.id },
            storefrontCountryCode: billingClient.storefrontCountryCode()
        )
    }

    func purchase(productID: StoreKitProductID) async -> PurchaseOutcome {
        guard entitlementMode.requiresSubscriptionCheck else {
            return .unlocked(.selfBuilt)
        }
        storeKitCallCount += 1
        do {
            let result = try await billingClient.purchase(productID: productID.rawValue)
            switch result {
            case let .verified(verifiedProductID):
                hasPendingPurchase = false
                let unlockedTier = Self.resolveTier(from: [verifiedProductID])
                return .unlocked(unlockedTier)
            case .pending:
                hasPendingPurchase = true
                return .pending
            case .userCancelled:
                return .userCancelled
            case let .unverified(reason):
                return .failed(reason)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    func restorePurchases() async -> ClientEntitlementSnapshot {
        guard entitlementMode.requiresSubscriptionCheck else {
            return ClientEntitlementSnapshot.initial(for: .selfBuilt)
        }
        storeKitCallCount += 1
        try? await billingClient.syncAppStore()
        return await verifyEntitlement()
    }

    private static func resolveEntitlement(
        from entitlements: [VerifiedEntitlement],
        now: Date
    ) -> (tier: ClientSubscriptionTier, expiresAt: Date?) {
        let active = entitlements.filter { entitlement in
            guard let expirationDate = entitlement.expirationDate else {
                return true
            }
            return expirationDate > now
        }
        if active.contains(where: { $0.productID == StoreKitProductID.personalLifetime.rawValue }) {
            return (.personalLifetime, nil)
        }
        let yearlyEntries = active.filter { $0.productID == StoreKitProductID.personalYearly.rawValue }
        if !yearlyEntries.isEmpty {
            let latestExpiry = yearlyEntries.compactMap(\.expirationDate).max()
            return (.personalYearly, latestExpiry)
        }
        return (.free, nil)
    }

    private static func resolveTier(from verifiedProductIDs: Set<String>) -> ClientSubscriptionTier {
        if verifiedProductIDs.contains(StoreKitProductID.personalLifetime.rawValue) {
            return .personalLifetime
        }
        if verifiedProductIDs.contains(StoreKitProductID.personalYearly.rawValue) {
            return .personalYearly
        }
        return .free
    }
}
