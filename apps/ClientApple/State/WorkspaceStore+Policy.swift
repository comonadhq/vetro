import CoreProtocol
import Foundation

extension WorkspaceStore {
    func loadDeviceGroups() async {
        do {
            deviceGroups = try await groupStore.loadGroups()
        } catch {
            lastErrorMessage = "\(error)"
        }
    }

    func refreshEntitlement() async {
        entitlementSnapshot = await entitlementAdapter.checkTier()
        await reconcileActiveHostAccessPolicy()
    }

    func loadStoreProducts() async {
        availableProducts = await entitlementAdapter.loadProducts()
    }

    @discardableResult
    func purchasePersonal(_ productID: StoreKitProductID) async -> PurchaseOutcome {
        let outcome = await entitlementAdapter.purchase(productID: productID)
        entitlementSnapshot = await entitlementAdapter.checkTier()
        await reconcileActiveHostAccessPolicy()
        if case .unlocked = outcome {
            upgradePromptReason = nil
        }
        return outcome
    }

    func restorePurchases() async {
        entitlementSnapshot = await entitlementAdapter.restorePurchases()
        await reconcileActiveHostAccessPolicy()
        if entitlementSnapshot.hasUnlimitedHosts {
            upgradePromptReason = nil
        }
    }

    func accessLevel(for host: PairedHostRecord) -> HostAccessLevel {
        entitlementSnapshot.accessLevel(for: host, in: pairedHosts)
    }

    func hosts(inGroupID groupID: String?) -> [PairedHostRecord] {
        guard let groupID else {
            return pairedHosts
        }
        return pairedHosts.filter { $0.groupID == groupID }
    }

    @discardableResult
    func createDeviceGroup(named name: String) async -> DeviceGroup? {
        guard entitlementSnapshot.canManageDeviceGroups else {
            upgradePromptReason = .deviceGroups
            return nil
        }
        do {
            let group = try await groupStore.createGroup(name: name, nowUnixSeconds: clock())
            deviceGroups = try await groupStore.loadGroups()
            return group
        } catch {
            lastErrorMessage = "\(error)"
            return nil
        }
    }

    func deleteDeviceGroup(_ group: DeviceGroup) async {
        guard entitlementSnapshot.canManageDeviceGroups else {
            upgradePromptReason = .deviceGroups
            return
        }
        do {
            try await groupStore.deleteGroup(id: group.id)
            let existingHosts = try await hostStore.loadHosts()
            for host in existingHosts where host.groupID == group.id {
                try await hostStore.saveHost(host.updatingGroupID(nil))
            }
            if selectedGroupID == group.id {
                selectedGroupID = nil
            }
            deviceGroups = try await groupStore.loadGroups()
            await loadPairedHosts()
        } catch {
            lastErrorMessage = "\(error)"
        }
    }

    func assignHost(_ host: PairedHostRecord, toGroupID groupID: String?) async {
        guard entitlementSnapshot.canManageDeviceGroups else {
            upgradePromptReason = .deviceGroups
            return
        }
        do {
            try await hostStore.saveHost(host.updatingGroupID(groupID))
            await loadPairedHosts()
        } catch {
            lastErrorMessage = "\(error)"
        }
    }

    @discardableResult
    func unlockWithFaceID() async -> Bool {
        let unlocked = await faceIDLockController.unlockSession()
        guard unlocked else {
            return false
        }
        privacyCoverCoordinator.removeCovers()
        if connectionState.isConnected, isSceneActive {
            videoRenderer.handleSceneDidBecomeActive()
            await reconcileWorkspaceFocus(pauseReason: .sceneInactive)
        }
        return true
    }

    func ensurePairingAllowed(forHostPublicKeyHex publicKeyHex: String) async throws(ClientPairingError) {
        let persistedHosts = await (try? hostStore.loadHosts()) ?? pairedHosts
        guard entitlementSnapshot.canPairHost(publicKeyHex: publicKeyHex, existingHosts: persistedHosts) else {
            upgradePromptReason = .additionalHost
            throw .tierLimitReached
        }
    }

    func reconcileActiveHostAccessPolicy() async {
        guard let activeHostKey = activeConnectedHostPublicKeyHex,
              let host = pairedHosts.first(where: { $0.publicKeyHex == activeHostKey })
        else {
            return
        }
        let nextLevel = accessLevel(for: host)
        activeHostAccessLevel = nextLevel
        if nextLevel == .readOnlyDueToTierLimit {
            await enqueueReleaseHeldInputsAndDrag(reason: .workspaceBlurred)?.value
        }
    }
}
