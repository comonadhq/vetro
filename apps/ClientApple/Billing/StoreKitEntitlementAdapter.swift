import CoreProtocol
import Foundation
import StoreKit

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

    var fallbackPrice: String {
        switch self {
        case .personalYearly:
            "$24.99 / year"
        case .personalLifetime:
            "$49.99 once"
        }
    }

    var fallbackTitle: String {
        switch self {
        case .personalYearly:
            "Vetro Personal Yearly"
        case .personalLifetime:
            "Vetro Personal Lifetime"
        }
    }
}

enum HostAccessLevel: Equatable, Sendable {
    case fullControl
    case readOnlyDueToTierLimit
}

enum UpgradePromptReason: Equatable, Sendable {
    case additionalHost
    case deviceGroups
    case readOnlyHost(hostName: String)
    case manual

    var headline: String {
        switch self {
        case .additionalHost:
            "Free includes 1 paired Mac on local network."
        case .deviceGroups:
            "Organize Macs with Device Groups in Vetro Personal."
        case let .readOnlyHost(hostName):
            "\(hostName) is currently in read-only mode."
        case .manual:
            "Unlock unlimited Macs and Device Groups."
        }
    }
}

enum PurchaseOutcome: Equatable, Sendable {
    case unlocked(ClientSubscriptionTier)
    case pending
    case userCancelled
    case failed(String)
}

struct StoreKitProductInfo: Equatable, Identifiable, Sendable {
    let id: String
    let displayName: String
    let displayPrice: String
}

enum StoreKitPurchaseResult: Equatable, Sendable {
    case verified(productID: String)
    case pending
    case userCancelled
    case unverified(String)
}

enum PersonalUpgradeCopy {
    static let title = "Vetro Personal"
    static let subtitle = "Control unlimited Macs on your network, organize Device Groups, and use remote tunnels."
    static let readOnlyNote = "Your existing paired Macs are never deleted if a subscription ends."
    static let restoreLabel = "Restore Purchases"
    static let pendingLabel = "Purchase is pending approval. Your tier will update once approved."

    static var appStoreVisibleStrings: [String] {
        [
            title,
            subtitle,
            readOnlyNote,
            restoreLabel,
            pendingLabel,
            StoreKitProductID.personalYearly.fallbackTitle,
            StoreKitProductID.personalYearly.fallbackPrice,
            StoreKitProductID.personalLifetime.fallbackTitle,
            StoreKitProductID.personalLifetime.fallbackPrice
        ]
    }
}

struct VerifiedEntitlement: Equatable, Sendable {
    let productID: String
    let expirationDate: Date?
}

struct ClientEntitlementSnapshot: Equatable, Sendable {
    let mode: EntitlementMode
    let tier: ClientSubscriptionTier
    let hasPendingPurchase: Bool
    let isOfflineFallback: Bool
    let expiresAt: Date?

    init(
        mode: EntitlementMode,
        tier: ClientSubscriptionTier,
        hasPendingPurchase: Bool,
        isOfflineFallback: Bool,
        expiresAt: Date? = nil
    ) {
        self.mode = mode
        self.tier = tier
        self.hasPendingPurchase = hasPendingPurchase
        self.isOfflineFallback = isOfflineFallback
        self.expiresAt = expiresAt
    }

    static func initial(for mode: EntitlementMode = EntitlementMode.buildDefault) -> Self {
        switch mode {
        case .selfBuilt:
            Self(mode: .selfBuilt, tier: .selfBuilt, hasPendingPurchase: false, isOfflineFallback: false)
        case .storeKitManaged:
            Self(mode: .storeKitManaged, tier: .free, hasPendingPurchase: false, isOfflineFallback: false)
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
            isOfflineFallback: isOfflineFallback,
            expiresAt: nil
        )
    }

    var hasUnlimitedHosts: Bool {
        tier != .free
    }

    var canManageDeviceGroups: Bool {
        tier != .free
    }

    var canUseBYORemote: Bool {
        tier != .free
    }

    var canUseManagedRelay: Bool {
        false
    }

    func accessLevel(for host: PairedHostRecord, in hosts: [PairedHostRecord]) -> HostAccessLevel {
        if hasUnlimitedHosts {
            return .fullControl
        }
        guard let primary = primaryLANHost(in: hosts) else {
            return .fullControl
        }
        return host.publicKeyHex == primary.publicKeyHex ? .fullControl : .readOnlyDueToTierLimit
    }

    func canPairHost(publicKeyHex: String, existingHosts: [PairedHostRecord]) -> Bool {
        if hasUnlimitedHosts || existingHosts.isEmpty {
            return true
        }
        return existingHosts.contains { $0.publicKeyHex == publicKeyHex }
    }

    private func primaryLANHost(in hosts: [PairedHostRecord]) -> PairedHostRecord? {
        hosts.min { lhs, rhs in
            if lhs.pairedAtUnixSeconds != rhs.pairedAtUnixSeconds {
                return lhs.pairedAtUnixSeconds < rhs.pairedAtUnixSeconds
            }
            return lhs.publicKeyHex < rhs.publicKeyHex
        }
    }
}

protocol StoreKitBillingClient: Sendable {
    func loadProducts(ids: [String]) async throws -> [StoreKitProductInfo]
    func currentVerifiedEntitlements() async throws -> [VerifiedEntitlement]
    func purchase(productID: String) async throws -> StoreKitPurchaseResult
    func syncAppStore() async throws
    func observeTransactionUpdates(
        onVerifiedChange: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never>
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

    func currentVerifiedEntitlements() async throws -> [VerifiedEntitlement] {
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
        let result = try await product.purchase()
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
        onVerifiedChange: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never> {
        Task.detached {
            for await result in Transaction.updates {
                if case let .verified(transaction) = result {
                    await transaction.finish()
                    await onVerifiedChange()
                }
            }
        }
    }
}

private struct CachedEntitlementRecord: Codable, Sendable {
    let tier: ClientSubscriptionTier
}

actor StoreKitEntitlementAdapter {
    static let cacheService = "uk.co.comonad.vetro.client.entitlement"
    static let cacheAccount = "verified-tier-v1"

    let entitlementMode: EntitlementMode
    nonisolated let currentDate: @Sendable () -> Date
    private let billingClient: any StoreKitBillingClient
    private let cacheBackend: any ClientKeychainBackend
    private(set) var storeKitCallCount = 0
    private var hasPendingPurchase = false
    private var updatesTask: Task<Void, Never>?

    init(
        entitlementMode: EntitlementMode = EntitlementMode.buildDefault,
        billingClient: any StoreKitBillingClient = LiveStoreKitBillingClient(),
        cacheBackend: any ClientKeychainBackend = SystemClientKeychainBackend(),
        currentDate: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.entitlementMode = entitlementMode
        self.billingClient = billingClient
        self.cacheBackend = cacheBackend
        self.currentDate = currentDate
    }

    func startObservingUpdates(onChange: @escaping @Sendable (ClientEntitlementSnapshot) async -> Void) {
        guard entitlementMode.requiresSubscriptionCheck, updatesTask == nil else {
            return
        }
        updatesTask = billingClient.observeTransactionUpdates { [weak self] in
            guard let self else {
                return
            }
            let updated = await self.verifyEntitlement()
            await onChange(updated)
        }
    }

    func stopObservingUpdates() {
        updatesTask?.cancel()
        updatesTask = nil
    }

    func checkTier() async -> ClientEntitlementSnapshot {
        await verifyEntitlement()
    }

    func verifyEntitlement() async -> ClientEntitlementSnapshot {
        guard entitlementMode.requiresSubscriptionCheck else {
            return ClientEntitlementSnapshot.initial(for: .selfBuilt)
        }
        storeKitCallCount += 1
        do {
            let entitlements = try await billingClient.currentVerifiedEntitlements()
            let (resolvedTier, expiresAt) = Self.resolveEntitlement(from: entitlements, now: currentDate())
            if resolvedTier != .free {
                hasPendingPurchase = false
            }
            saveCachedTier(resolvedTier)
            return ClientEntitlementSnapshot(
                mode: .storeKitManaged,
                tier: resolvedTier,
                hasPendingPurchase: hasPendingPurchase,
                isOfflineFallback: false,
                expiresAt: expiresAt
            )
        } catch {
            let cachedTier = loadCachedTier() ?? .free
            return ClientEntitlementSnapshot(
                mode: .storeKitManaged,
                tier: cachedTier,
                hasPendingPurchase: hasPendingPurchase,
                isOfflineFallback: true
            )
        }
    }

    func loadProducts() async -> [StoreKitProductInfo] {
        guard entitlementMode.requiresSubscriptionCheck else {
            return []
        }
        storeKitCallCount += 1
        let ids = StoreKitProductID.allCases.map(\.rawValue)
        if let loaded = try? await billingClient.loadProducts(ids: ids), !loaded.isEmpty {
            return loaded.sorted { $0.id < $1.id }
        }
        return StoreKitProductID.allCases.map { product in
            StoreKitProductInfo(
                id: product.rawValue,
                displayName: product.fallbackTitle,
                displayPrice: product.fallbackPrice
            )
        }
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
                saveCachedTier(unlockedTier)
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

    private func loadCachedTier() -> ClientSubscriptionTier? {
        guard let data = try? cacheBackend.readData(service: Self.cacheService, account: Self.cacheAccount),
              let record = try? JSONDecoder().decode(CachedEntitlementRecord.self, from: data)
        else {
            return nil
        }
        return record.tier
    }

    private func saveCachedTier(_ tier: ClientSubscriptionTier) {
        guard let encoded = try? JSONEncoder().encode(CachedEntitlementRecord(tier: tier)) else {
            return
        }
        try? cacheBackend.writeData(encoded, service: Self.cacheService, account: Self.cacheAccount)
    }
}
