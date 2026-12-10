import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

extension WorkspaceStore {
    func loadDeviceGroups() async {
        do {
            deviceGroups = try await groupStore.loadGroups()
        } catch {
            lastErrorMessage = "Could not load Device Groups: \(String(describing: error))"
        }
    }

    func refreshEntitlement() async {
        let updated = await entitlementAdapter.checkTier()
        await applyEntitlementSnapshot(updated)
    }

    func applyEntitlementSnapshot(_ snapshot: ClientEntitlementSnapshot) async {
        let effective = snapshot.effectiveSnapshot(at: entitlementAdapter.currentDate())
        entitlementSnapshot = effective
        scheduleEntitlementExpiryCheck(for: effective)
        await reconcileActiveHostAccessPolicy()
        await enqueueTailnetPolicy().value
    }

    private func scheduleEntitlementExpiryCheck(for snapshot: ClientEntitlementSnapshot) {
        entitlementExpiryTask?.cancel()
        entitlementExpiryTask = nil
        guard entitlementAdapter.entitlementMode.requiresSubscriptionCheck,
              let expiresAt = snapshot.expiresAt
        else {
            return
        }
        let currentDate = entitlementAdapter.currentDate
        entitlementExpiryTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let remaining = expiresAt.timeIntervalSince(currentDate())
                if remaining <= 0 {
                    await self?.refreshEntitlement()
                    return
                }
                let waitSeconds = min(remaining, 3600)
                try? await Task.sleep(for: .seconds(waitSeconds))
            }
        }
    }

    func loadStoreProducts() async {
        productLoad = nil
        productLoad = await entitlementAdapter.loadProducts()
    }

    @discardableResult
    func purchasePersonal(_ productID: StoreKitProductID) async -> PurchaseOutcome {
        let outcome = await entitlementAdapter.purchase(productID: productID)
        await applyEntitlementSnapshot(entitlementAdapter.checkTier())
        if case .unlocked = outcome {
            upgradePromptReason = nil
        }
        return outcome
    }

    func restorePurchases() async {
        await applyEntitlementSnapshot(entitlementAdapter.restorePurchases())
        if entitlementSnapshot.hasUnlimitedHosts {
            upgradePromptReason = nil
        }
    }

    func effectiveEntitlement() -> ClientEntitlementSnapshot {
        let effective = entitlementSnapshot.effectiveSnapshot(at: entitlementAdapter.currentDate())
        if effective != entitlementSnapshot {
            entitlementSnapshot = effective
        }
        return effective
    }

    func accessLevel(for host: PairedHostRecord) -> HostAccessLevel {
        effectiveEntitlement().accessLevel(for: host, in: pairedHosts)
    }

    func freeIncludedHostName() -> String? {
        effectiveEntitlement().includedHost(in: pairedHosts)?.hostName
    }

    func hostAllowance(forHostPublicKeyHex publicKeyHex: String) -> HostAllowance {
        effectiveEntitlement().hostAllowance(forHostPublicKeyHex: publicKeyHex, in: pairedHosts)
    }

    func access(toHostPublicKeyHex publicKeyHex: String, over route: TransportRoute) -> RouteAccess {
        routeAccess(route, for: hostAllowance(forHostPublicKeyHex: publicKeyHex))
    }

    func access(to host: PairedHostRecord, over route: TransportRoute) -> RouteAccess {
        access(toHostPublicKeyHex: host.publicKeyHex, over: route)
    }

    func upgradeReason(for denial: RouteDenial) -> UpgradePromptReason {
        UpgradePromptReason(denial, includedHostName: freeIncludedHostName())
    }

    func presentRouteDenial(_ denial: RouteDenial) {
        upgradePromptReason = upgradeReason(for: denial)
        lastErrorMessage = ClientPairingError.routeNeedsPersonal(denial).userMessage
    }

    func liveHostAllowance(forHostPublicKeyHex publicKeyHex: String) -> @Sendable () async -> HostAllowance {
        { [weak self] in
            await MainActor.run {
                self?.hostAllowance(forHostPublicKeyHex: publicKeyHex) ?? .free(.extra)
            }
        }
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
            lastErrorMessage = "Could not create Device Group: \(String(describing: error))"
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
            try await hostStore.clearGroupID(group.id)
            if selectedGroupID == group.id {
                selectedGroupID = nil
            }
            deviceGroups = try await groupStore.loadGroups()
            await loadPairedHosts()
        } catch {
            lastErrorMessage = "Could not delete Device Group: \(String(describing: error))"
        }
    }

    func assignHost(_ host: PairedHostRecord, toGroupID groupID: String?) async {
        guard entitlementSnapshot.canManageDeviceGroups else {
            upgradePromptReason = .deviceGroups
            return
        }
        do {
            try await hostStore.updateGroupID(publicKeyHex: host.publicKeyHex, groupID: groupID)
            await loadPairedHosts()
        } catch {
            lastErrorMessage = "Could not update Device Group: \(String(describing: error))"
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
            await syncAudioLifecycleSynchronously()?.value
        }
        return true
    }

    func ensurePairingAllowed(forHostPublicKeyHex publicKeyHex: String) async throws(ClientPairingError) {
        let persistedHosts = await (try? hostStore.loadHosts()) ?? pairedHosts
        guard effectiveEntitlement().canPairHost(publicKeyHex: publicKeyHex, existingHosts: persistedHosts) else {
            upgradePromptReason = .additionalHost(includedHostName: freeIncludedHostName())
            throw .tierLimitReached
        }
    }

    func performPairing(request: PairingRequest) async throws(ClientPairingError) -> PairedHostRecord {
        guard operationState == .idle else {
            throw .transportFailed("Another pairing or connection attempt is already in progress.")
        }
        cancelFailover()
        operationState = .pairing
        defer { operationState = .idle }
        lastErrorMessage = nil
        connectionState = .pairing(provisionalSAS: nil)
        let authStore = cloudflareAuthStore
        let dials = makeTailnetDials()
        let context = PairingExecutionContext(
            hostStore: hostStore,
            identityStore: identityStore,
            clientName: clientDeviceName,
            nowUnixSeconds: clock(),
            hostAllowance: { [weak self] hostKey in
                await MainActor.run {
                    self?.hostAllowance(forHostPublicKeyHex: hostKey.hexString) ?? .free(.extra)
                }
            },
            hostAddressResolver: hostAddressResolver,
            tailnetDialEndpoint: { await dials.dialEndpoint(for: $0) },
            transportFactory: transportFactory,
            cloudflareAuthProvider: { route in
                if case let .cloudflareNamedTunnel(hostname) = route {
                    return await authStore.auth(forHostname: hostname)
                }
                return .none
            },
            dualWSSEndpointResolver: dualWSSEndpointResolver
        )
        do {
            let record = try await pairingAdapter.pairHost(
                request: request,
                context: context,
                onProvisionalSAS: { [weak self] sas in
                    Task { @MainActor in
                        self?.connectionState = .pairing(provisionalSAS: sas)
                    }
                }
            )
            await dials.end()
            await loadPairedHosts()
            connectionState = .disconnected
            return record
        } catch {
            await dials.end()
            if Task.isCancelled {
                connectionState = .disconnected
                throw error
            }
            if case let .routeNeedsPersonal(denial) = error {
                upgradePromptReason = upgradeReason(for: denial)
            }
            connectionState = .failed(error.userMessage)
            lastErrorMessage = error.userMessage
            throw error
        }
    }

    func reconcileActiveHostAccessPolicy() async {
        handleRemoteEntitlementDowngradeDuringFailover()
        if let route = activeTransportRoute,
           let activeHostKey = activeConnectedHostPublicKeyHex,
           case let .needsPersonal(denial) = access(toHostPublicKeyHex: activeHostKey, over: route) {
            presentRouteDenial(denial)
            await disconnect(reason: "Remote access requires Vetro Personal.")
            return
        }
        guard let activeHostKey = activeConnectedHostPublicKeyHex,
              let host = pairedHosts.first(where: { $0.publicKeyHex == activeHostKey })
        else {
            return
        }
        let nextLevel = accessLevel(for: host)
        activeHostAccessLevel = nextLevel
        if nextLevel == .readOnlyDueToTierLimit {
            cancelDictationSynchronously(reason: .viewOnly)
            clearCareStateForLockOrPolicy()
            await enqueueReleaseHeldInputsAndDrag(reason: .workspaceBlurred)?.value
        } else if isWorkspaceFocused, connectionState.isConnected {
            keyboardForwarder.resumeForwarding()
        }
    }

    func reconcileWorkspaceFocus(pauseReason: KeyboardPauseReason) async {
        await enqueueReconcileWorkspaceFocus(pauseReason: pauseReason)?.value
    }

    @discardableResult
    func enqueueReconcileWorkspaceFocus(pauseReason: KeyboardPauseReason) -> Task<Void, Never>? {
        if !isWorkspaceFocused {
            cancelDictationForFocusLoss(pauseReason)
            return enqueueReleaseHeldInputsAndDrag(reason: pauseReason)
        }
        if connectionState.isConnected {
            keyboardForwarder.resumeForwarding()
        }
        return nil
    }

    func renderVideoPacket(_ packet: VideoFramePacket) {
        if faceIDLockController.shouldBlockVideoFrames {
            faceIDLockController.recordBlockedVideoFrame()
            return
        }
        try? videoRenderer.renderStream(packet)
    }

    func setZoomScale(_ scale: CGFloat) {
        cursorState.setZoomScale(scale)
    }

    func setZoomScale(_ scale: CGFloat, centeredAt center: CGPoint?) {
        if let center {
            cursorState.setZoomScale(scale, centeredAt: center)
        } else {
            cursorState.setZoomScale(scale)
        }
    }

    func setZoomScale(
        _ scale: CGFloat,
        anchoringHostPoint hostPoint: CGPoint,
        at containerPoint: CGPoint,
        in containerSize: CGSize
    ) {
        cursorState.setZoomScale(
            scale,
            anchoringHostPoint: hostPoint,
            at: containerPoint,
            in: containerSize,
            videoSize: videoRenderer.videoSize
        )
    }

    func applyTrackpadOutput(_ output: TrackpadGestureOutput) async {
        await enqueueTrackpadOutput(output)?.value
    }

    @discardableResult
    func enqueueTrackpadOutput(
        _ output: TrackpadGestureOutput,
        allowWhileUnfocused: Bool = false,
        scrollSource: ScrollInputSource = .trackpad
    ) -> Task<Void, Never>? {
        guard !output.events.isEmpty || output.momentumCoast != nil,
              (isWorkspaceFocused && isEffectiveInputEnabled) || allowWhileUnfocused
        else {
            return nil
        }
        var task: Task<Void, Never>?
        if !output.events.isEmpty {
            keyboardForwarder.recordEmittedEvents(output.events)
            task = enqueueInputEvents(
                output.events,
                allowWhileViewOnly: allowWhileUnfocused,
                allowWhileUnfocused: allowWhileUnfocused,
                scrollTag: .activeSource(scrollSource)
            )
        }
        if !allowWhileUnfocused, let coast = output.momentumCoast {
            startScrollMomentum(coast)
        }
        return task
    }

    func handleIndirectPointerBegan(location: CGPoint, in bounds: CGSize, buttons: Set<MouseButton>) async {
        await enqueueIndirectPointerBegan(location: location, in: bounds, buttons: buttons)?.value
    }

    @discardableResult
    func enqueueIndirectPointerBegan(
        location: CGPoint,
        in bounds: CGSize,
        buttons: Set<MouseButton>
    ) -> Task<Void, Never>? {
        guard isWorkspaceFocused, isEffectiveInputEnabled else {
            return nil
        }
        cancelScrollMomentum(emitEndedIfDispatched: true)
        let events = physicalPointerTracker.handleIndirectPointerBegan(
            location: location,
            in: bounds,
            buttons: buttons,
            cursor: &cursorState
        )
        keyboardForwarder.recordEmittedEvents(events)
        return enqueueInputEvents(events)
    }

    @discardableResult
    func enqueueIndirectPointerMoved(
        location: CGPoint,
        in bounds: CGSize,
        activeButtons: Set<MouseButton>?
    ) -> Task<Void, Never>? {
        guard isWorkspaceFocused, isEffectiveInputEnabled else {
            return nil
        }
        let events = physicalPointerTracker.handleIndirectPointerMoved(
            location: location,
            in: bounds,
            activeButtons: activeButtons,
            cursor: &cursorState
        )
        keyboardForwarder.recordEmittedEvents(events)
        return enqueueInputEvents(events)
    }

    func handleIndirectPointerEnded(location: CGPoint, in bounds: CGSize, remainingButtons: Set<MouseButton>) async {
        await enqueueIndirectPointerEnded(location: location, in: bounds, remainingButtons: remainingButtons)?.value
    }

    @discardableResult
    func enqueueIndirectPointerEnded(
        location: CGPoint,
        in bounds: CGSize,
        remainingButtons: Set<MouseButton>
    ) -> Task<Void, Never>? {
        let events = physicalPointerTracker.handleIndirectPointerEnded(
            location: location,
            in: bounds,
            remainingButtons: remainingButtons,
            cursor: &cursorState
        )
        keyboardForwarder.recordEmittedEvents(events)
        return enqueueInputEvents(events, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    @discardableResult
    func enqueueCancelIndirectPointerButtons() -> Task<Void, Never>? {
        let events = physicalPointerTracker.releaseAllHeldButtons(cursor: cursorState)
        guard !events.isEmpty else {
            return nil
        }
        keyboardForwarder.recordEmittedEvents(events)
        return enqueueInputEvents(events, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    @discardableResult
    func enqueueReleaseHeldInputsAndDrag(reason: KeyboardPauseReason) -> Task<Void, Never>? {
        resetScrollTrackingForBlockedInput()
        var releaseEvents = keyboardForwarder.pauseAndReleaseAll(reason: reason)
        let cancelledTrackpad = trackpadEngine.cancelActiveTouches(cursor: &cursorState)
        releaseEvents.append(contentsOf: cancelledTrackpad.events)
        let cancelledPicture = pictureTouchEngine.cancelActiveTouches(cursor: &cursorState)
        releaseEvents.append(contentsOf: cancelledPicture.events)
        releaseEvents.append(contentsOf: physicalPointerTracker.releaseAllHeldButtons(cursor: cursorState))
        guard !releaseEvents.isEmpty else {
            return nil
        }
        return enqueueInputEvents(releaseEvents, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    func releaseHeldInputsForHostViewOnly() async {
        resetScrollTrackingForBlockedInput()
        var releaseEvents = keyboardForwarder.releaseAllHeldKeysWithoutPausing()
        let cancelledTrackpad = trackpadEngine.cancelActiveTouches(cursor: &cursorState)
        releaseEvents.append(contentsOf: cancelledTrackpad.events)
        let cancelledPicture = pictureTouchEngine.cancelActiveTouches(cursor: &cursorState)
        releaseEvents.append(contentsOf: cancelledPicture.events)
        releaseEvents.append(contentsOf: physicalPointerTracker.releaseAllHeldButtons(cursor: cursorState))
        guard !releaseEvents.isEmpty else {
            return
        }
        await dispatchInputEvents(releaseEvents, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    func recordDispatchedInput(_ event: InputEvent, scrollSource: ScrollInputSource? = nil) {
        videoRenderer.walkTrace.recordInputSent()
        switch event {
        case let .key(scancode, isDown, _):
            if isDown {
                dispatchedHeldScancodes.insert(scancode)
            } else {
                dispatchedHeldScancodes.remove(scancode)
            }
        case let .pointerButton(button, isDown, normalizedX, normalizedY):
            lastDispatchedPointerPosition = (normalizedX, normalizedY)
            if isDown {
                dispatchedHeldButtons.insert(button)
            } else {
                dispatchedHeldButtons.remove(button)
            }
        case let .pointerMove(normalizedX, normalizedY):
            lastDispatchedPointerPosition = (normalizedX, normalizedY)
        case let .scroll(_, _, _, phase):
            recordDispatchedScrollPhase(phase, source: scrollSource)
        case .dictatedText, .systemAction, .contentZoom:
            break
        }
    }

    func shouldForwardRelease(_ event: InputEvent) -> Bool {
        switch event {
        case let .key(scancode, isDown, _) where !isDown:
            dispatchedHeldScancodes.remove(scancode) != nil
        case let .pointerButton(button, isDown, _, _) where !isDown:
            dispatchedHeldButtons.remove(button) != nil
        default:
            true
        }
    }
}
