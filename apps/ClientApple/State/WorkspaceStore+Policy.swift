import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

extension WorkspaceStore {
    func loadDeviceGroups() async {
        do {
            deviceGroups = try await groupStore.loadGroups()
        } catch {
            showProblem(SavedDataProblem.ofGroups(error), causedBy: error)
        }
    }

    var planAccess: PlanAccess {
        entitlementSnapshot.access(at: entitlementAdapter.currentDate())
    }

    func hasPlanToStart(isStillWanted: () -> Bool = { !Task.isCancelled }) async -> Bool {
        guard !isSample else {
            return false
        }
        if planAccess == .needsPlan {
            await refreshEntitlement()
        }
        guard planAccess == .needsPlan else {
            return true
        }
        if operationState != .pairing, isStillWanted() {
            openPlanPage()
        }
        return false
    }

    func openPlanPage() {
        triggerSurfaceLaunchSheetDismissal(keepsPlanPage: true)
        showPlanPage()
    }

    func showPlanPage() {
        if !isPlanPagePresented {
            payment.purchaseMessage = nil
            payment.restoreMessage = nil
        }
        isPlanPagePresented = true
    }

    func refreshEntitlement() async {
        beginPlanRead()
        await applyEntitlementSnapshot(entitlementAdapter.verifyEntitlement())
        endPlanRead()
    }

    func applyEntitlementSnapshot(_ snapshot: ClientEntitlementSnapshot) async {
        guard snapshot.readNumber >= entitlementSnapshot.readNumber else {
            return
        }
        let previousAccess = planAccess
        entitlementSnapshot = snapshot
        scheduleEntitlementExpiryCheck(for: snapshot)
        if !payment.isBuying, previousAccess == .needsPlan, planAccess == .open {
            isPlanPagePresented = false
        }
        startRenewalCheck()
        #if VETRO_WORD_LINE
            endLendingWithoutPlan()
        #endif
        await endSessionWithoutPlan()
        openMacAfterPlan()
    }

    private func endSessionWithoutPlan() async {
        guard planAccess == .needsPlan,
              connectionState.isConnected || pendingConnectAttempt?.hasPlan == true || failoverTargetHost != nil
        else {
            return
        }
        rememberMacWithoutPlan()
        clearCareStateForLockOrPolicy()
        lastErrorMessage = nil
        openPlanPage()
        await disconnect(reason: "The Vetro plan ended.")
    }

    private func scheduleEntitlementExpiryCheck(for snapshot: ClientEntitlementSnapshot) {
        entitlementExpiryTask?.cancel()
        entitlementExpiryTask = nil
        guard case let .yearly(endsAt) = snapshot.plan else {
            return
        }
        let currentDate = entitlementAdapter.currentDate
        let nextRead = nextPlanRead(before: endsAt, now: currentDate())
        entitlementExpiryTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let remaining = nextRead.timeIntervalSince(currentDate())
                if remaining <= 0 {
                    await self?.refreshEntitlement()
                    return
                }
                let waitSeconds = min(remaining, 3600)
                try? await Task.sleep(for: .seconds(waitSeconds))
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
        do {
            let group = try await groupStore.createGroup(name: name, nowUnixSeconds: clock())
            deviceGroups = try await groupStore.loadGroups()
            await syncWidgetSnapshotsSerialized()
            return group
        } catch {
            showProblem("This device could not save the group. Unlock it, then try again.", causedBy: error)
            return nil
        }
    }

    func deleteDeviceGroup(_ group: DeviceGroup) async {
        do {
            try await groupStore.deleteGroup(id: group.id)
            try await hostStore.clearGroupID(group.id)
            if selectedGroupID == group.id {
                selectedGroupID = nil
            }
            deviceGroups = try await groupStore.loadGroups()
            await loadPairedHosts()
            await syncWidgetSnapshotsSerialized()
        } catch {
            showProblem("This device could not delete the group. Unlock it, then try again.", causedBy: error)
        }
    }

    func assignHost(_ host: PairedHostRecord, toGroupID groupID: String?) async {
        do {
            try await hostStore.updateGroupID(publicKeyHex: host.publicKeyHex, groupID: groupID)
            await loadPairedHosts()
            await syncWidgetSnapshotsSerialized()
        } catch {
            showProblem("This device could not save the group. Unlock it, then try again.", causedBy: error)
        }
    }

    func performPairing(
        request: PairingRequest,
        isPasted: Bool = false
    ) async throws(ClientPairingError) -> PairedHostRecord {
        guard operationState == .idle else {
            throw .busyWithAnotherConnection
        }
        cancelFailover()
        operationState = .pairing
        holdScreen(for: .pairing, true)
        defer {
            operationState = .idle
            holdScreen(for: .pairing, false)
        }
        if activeTransport != nil {
            await disconnect(reason: "Pairing another Mac.")
        }
        lastErrorMessage = nil
        connectionState = .pairing(provisionalSAS: nil)
        let dials = makeTailnetDials()
        let context = makePairingExecutionContext(tailnetDialEndpoint: { await dials.dialEndpoint(for: $0) })
        do {
            let record = try await pairingAdapter.pairHost(
                request: request,
                isPasted: isPasted,
                context: context,
                onProvisionalSAS: { [weak self] sas in
                    Task { @MainActor in
                        self?.connectionState = .pairing(provisionalSAS: sas)
                    }
                }
            )
            await dials.end()
            noteAddressSent(false)
            await loadPairedHosts()
            await syncWidgetSnapshotsSerialized()
            connectionState = .disconnected
            return record
        } catch {
            await dials.end()
            let failure = error.named(for: request, with: nearby.access)
            guard !Task.isCancelled, failure != .localNetworkOff else {
                connectionState = .disconnected
                throw failure
            }
            showPairingFailure(isPasted ? failure.linkSentence : failure.sentence(forTypedDetails: request.isTyped))
            throw failure
        }
    }

    private func makePairingExecutionContext(
        tailnetDialEndpoint: @escaping TailnetDialEndpointResolver
    ) -> PairingExecutionContext {
        let authStore = cloudflareAuthStore
        let authenticator = macUnlockAuthenticator
        let tokenStore = authenticator.pairingTokenStore
        let enrollBiometricToken: (@Sendable (String) -> Bool)? = tokenStore.map { store in
            { @Sendable hostKeyHex in
                store.enrollToken(forHostPublicKeyHex: hostKeyHex)
            }
        }
        let deleteBiometricToken: (@Sendable (String) -> Void)? = tokenStore.map { store in
            { @Sendable hostKeyHex in
                store.deleteToken(forHostPublicKeyHex: hostKeyHex)
            }
        }
        return PairingExecutionContext(
            hostStore: hostStore,
            identityStore: identityStore,
            clientName: clientDeviceName,
            nowUnixSeconds: clock(),
            biometricState: authenticator.biometricState(),
            enrollBiometricToken: enrollBiometricToken,
            deleteBiometricToken: deleteBiometricToken,
            hostAddressResolver: hostAddressResolver,
            tailnetDialEndpoint: tailnetDialEndpoint,
            transportFactory: transportFactory,
            cloudflareAuthProvider: { route in
                if case let .cloudflareNamedTunnel(hostname) = route {
                    return await authStore.auth(forHostname: hostname)
                }
                return .none
            },
            dualWSSEndpointResolver: dualWSSEndpointResolver
        )
    }

    private func showPairingFailure(_ sentence: LocalizedStringResource) {
        connectionState = .failed(sentence)
        lastErrorMessage = sentence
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
            settleKeyboard()
            performPendingAlertActionIfReady()
        }
        return nil
    }

    func renderVideoPacket(_ packet: VideoFramePacket) {
        if faceIDLockController.shouldBlockVideoFrames || !isSceneActive {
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
        notePictureZoom()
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

    private func movesOnlyTheArrow(to location: CGPoint, in bounds: CGSize) -> Bool {
        guard isWorkspaceFocused else {
            return true
        }
        guard !isEffectiveInputEnabled else {
            return false
        }
        _ = PhysicalPointerClassifier.pointerMoveEvent(
            location: location,
            in: bounds,
            cursor: &cursorState,
            follow: .none
        )
        return true
    }

    func handleIndirectPointerBegan(location: CGPoint, in bounds: CGSize, buttons: Set<MouseButton>) async {
        await enqueueIndirectPointerBegan(location: location, in: bounds, buttons: buttons)?.value
    }

    @discardableResult
    func enqueueIndirectPointerBegan(
        location: CGPoint,
        in bounds: CGSize,
        buttons: Set<MouseButton>,
        on surface: ScreenSurface = .trackpad
    ) -> Task<Void, Never>? {
        guard !movesOnlyTheArrow(to: location, in: bounds) else {
            return nil
        }
        pausePictureMotion()
        cancelScrollMomentum(emitEndedIfDispatched: true)
        dropLockedItem()
        let events = physicalPointerTracker.handleIndirectPointerBegan(
            location: location,
            in: bounds,
            buttons: buttons.filter { $0.isKnown(to: negotiatedProtocolFeatures) },
            on: surface,
            cursor: &cursorState
        )
        keyboardForwarder.recordEmittedEvents(events)
        return enqueueInputEvents(events)
    }

    @discardableResult
    func enqueueIndirectPointerMoved(
        location: CGPoint,
        in bounds: CGSize,
        activeButtons: Set<MouseButton>?,
        on surface: ScreenSurface = .trackpad
    ) -> Task<Void, Never>? {
        guard !movesOnlyTheArrow(to: location, in: bounds) else {
            return nil
        }
        let events = physicalPointerTracker.handleIndirectPointerMoved(
            location: location,
            in: bounds,
            activeButtons: activeButtons?.filter { $0.isKnown(to: negotiatedProtocolFeatures) },
            on: surface,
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
        remainingButtons: Set<MouseButton>,
        on surface: ScreenSurface = .trackpad
    ) -> Task<Void, Never>? {
        let events = physicalPointerTracker.handleIndirectPointerEnded(
            location: location,
            in: bounds,
            remainingButtons: remainingButtons,
            on: surface,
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
        let scrollEnd = endOfPictureScroll
        resetScrollTrackingForBlockedInput()
        var releaseEvents = scrollEnd + keyboardForwarder.pauseAndReleaseAll(reason: reason)
        let cancelledTrackpad = trackpadEngine.cancelActiveTouches(cursor: &cursorState)
        releaseEvents.append(contentsOf: cancelledTrackpad.events)
        let cancelledPicture = pictureTouchEngine.cancelActiveTouches(cursor: &cursorState)
        releaseEvents.append(contentsOf: cancelledPicture.events)
        releaseEvents.append(contentsOf: physicalPointerTracker.releaseAllHeldButtons(cursor: cursorState))
        releaseEvents.append(contentsOf: cancelDeviceTouches())
        guard !releaseEvents.isEmpty else {
            return nil
        }
        return enqueueInputEvents(releaseEvents, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    func releaseHeldInputsWithoutPause() async {
        let scrollEnd = endOfPictureScroll
        resetScrollTrackingForBlockedInput()
        var releaseEvents = scrollEnd + keyboardForwarder.releaseAllHeldKeysWithoutPausing()
        let cancelledTrackpad = trackpadEngine.cancelActiveTouches(cursor: &cursorState)
        releaseEvents.append(contentsOf: cancelledTrackpad.events)
        let cancelledPicture = pictureTouchEngine.cancelActiveTouches(cursor: &cursorState)
        releaseEvents.append(contentsOf: cancelledPicture.events)
        releaseEvents.append(contentsOf: physicalPointerTracker.releaseAllHeldButtons(cursor: cursorState))
        releaseEvents.append(contentsOf: cancelDeviceTouches())
        guard !releaseEvents.isEmpty else {
            return
        }
        await dispatchInputEvents(releaseEvents, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    func recordDispatchedInput(_ event: InputEvent, scrollSource: ScrollInputSource? = nil) {
        videoRenderer.walkTrace.recordInputSent()
        switch event {
        case let .key(scancode, isDown, _, names):
            let key = DispatchedKey(scancode: scancode, names: names)
            if isDown {
                dispatchedHeldKeys.insert(key)
            } else {
                dispatchedHeldKeys.remove(key)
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
        case let .device(input):
            recordDispatchedInput(input)
        case .dictatedText, .typedText, .systemAction, .contentZoom:
            break
        }
    }

    func shouldForwardRelease(_ event: InputEvent) -> Bool {
        switch event {
        case let .key(scancode, isDown, _, names) where !isDown:
            dispatchedHeldKeys.remove(DispatchedKey(scancode: scancode, names: names)) != nil
        case let .pointerButton(button, isDown, _, _) where !isDown:
            dispatchedHeldButtons.remove(button) != nil
        case let .device(input):
            shouldForwardRelease(input)
        default:
            true
        }
    }
}
