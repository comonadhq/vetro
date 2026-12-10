import CoreProtocol
import CryptoNoise
import Foundation
import Testing
@testable import VetroClient

@Suite("Keyboard Toolbar Layout and Hold-Key Actions")
struct KeyboardToolbarTests {
    @Test(
        "Toolbar configuration reorders rows, normalizes idempotently, and persists [control:keyboard-toolbar-layout]"
    )
    func toolbarOrderAndHoldActionsNormalizeAndPersist() throws {
        let suiteName = "vetro.test.toolbar.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var config = KeyboardToolbarConfiguration.default
        let movedSystem = config.movingKey(in: .systemActions, from: 0, to: 3)
        let movedMedia = movedSystem.movingKey(in: .mediaControls, from: 8, to: 1)
        let movedModifier = movedMedia.movingKey(in: .modifierRow, from: 3, to: 0)
        config = movedModifier.settingHoldAction(.systemAction(.spotlight), forKeyID: "esc")
            .settingHoldAction(.shortcut(.copy), forKeyID: "tab")
            .settingHoldAction(.systemAction(.volumeMute), forKeyID: "system-9")

        #expect(config.normalized() == config.normalized().normalized())

        KeyboardToolbarPreference.save(config, to: defaults)
        let reloaded = KeyboardToolbarPreference.load(from: defaults)
        #expect(reloaded == config)

        let systemRow = try #require(
            MacKeyboardView.layout(
                page: .letters,
                functionRow: .systemActions,
                width: .compact,
                toolbar: reloaded
            ).first
        )
        #expect(systemRow.keys.first?.role == .functionRowToggle)
        #expect(systemRow.keys.dropFirst().map(\.id) == reloaded.systemActionsRow)
        #expect(systemRow.keys[4].id == "esc")

        let mediaRow = try #require(
            MacKeyboardView.layout(
                page: .letters,
                functionRow: .mediaControls,
                width: .compact,
                toolbar: reloaded
            ).first
        )
        #expect(mediaRow.keys.dropFirst().map(\.id) == reloaded.mediaControlsRow)
        #expect(mediaRow.keys[2].id == "system-16")

        let compactRows = MacKeyboardView.layout(
            page: .letters,
            functionRow: .systemActions,
            width: .compact,
            toolbar: reloaded
        )
        let modifierRow = compactRows[compactRows.count - 2]
        #expect(modifierRow.keys.map(\.id) == reloaded.modifierRow)
        #expect(modifierRow.keys.first?.modifierKey?.modifier == .command)

        let corrupted = KeyboardToolbarConfiguration(
            systemActionsRow: ["system-2", "unknown-key", "system-2"],
            mediaControlsRow: ["system-16"],
            functionKeysRow: ["f12", "f1"],
            modifierRow: ["modifier-8-left", "bogus"],
            holdActions: ["esc": .systemAction(.appExpose), "bogus": .shortcut(.copy)]
        ).normalized()
        #expect(corrupted.systemActionsRow.count == KeyboardToolbarConfiguration.default.systemActionsRow.count)
        #expect(Set(corrupted.systemActionsRow) == Set(KeyboardToolbarConfiguration.default.systemActionsRow))
        #expect(corrupted.systemActionsRow.first == "system-2")
        #expect(corrupted.holdActions["bogus"] == nil)
        #expect(corrupted.holdActions["esc"] == .systemAction(.appExpose))
        #expect(corrupted == corrupted.normalized())
    }

    @Test("Hold engine emits modifier down/up, runs held action once, and short tap runs tap action")
    func holdEngineTransitionsCoverModifierActionAndShortTap() {
        var engine = ToolbarKeyHoldEngine()
        let base = ContinuousClock.now

        #expect(engine.touchDown(keyID: "modifier-8-left", holdAction: .modifier(.command), at: base) == .none)
        #expect(engine.evaluateHold(for: "modifier-8-left", at: base.advanced(by: .milliseconds(279))) == .none)
        #expect(
            engine.evaluateHold(
                for: "modifier-8-left",
                at: base.advanced(by: ToolbarKeyHoldEngine.holdThreshold)
            ) == .beginHeldModifier(.command)
        )
        #expect(engine.evaluateHold(for: "modifier-8-left", at: base.advanced(by: .milliseconds(600))) == .none)
        #expect(engine.touchUp(keyID: "modifier-8-left", insideBounds: false) == .endHeldModifier(.command))

        let t2 = base.advanced(by: .seconds(2))
        #expect(engine.touchDown(keyID: "esc", holdAction: .systemAction(.missionControl), at: t2) == .none)
        #expect(
            engine.evaluateHold(
                for: "esc",
                at: t2.advanced(by: ToolbarKeyHoldEngine.holdThreshold)
            ) == .triggerSystemAction(.missionControl)
        )
        #expect(engine.evaluateHold(for: "esc", at: t2.advanced(by: .milliseconds(900))) == .none)
        #expect(engine.touchUp(keyID: "esc", insideBounds: true) == .none)

        let t3 = base.advanced(by: .seconds(3))
        #expect(engine.touchDown(keyID: "esc", holdAction: .systemAction(.missionControl), at: t3) == .none)
        #expect(engine.touchUp(keyID: "esc", insideBounds: true) == .performTap)

        let t4 = base.advanced(by: .seconds(4))
        #expect(engine.touchDown(keyID: "tab", holdAction: .shortcut(.copy), at: t4) == .none)
        #expect(engine.evaluateHold(for: "tab", at: t4.advanced(by: .milliseconds(350))) == .triggerShortcut(.copy))
        #expect(engine.touchUp(keyID: "tab", insideBounds: true) == .none)

        let t5 = base.advanced(by: .seconds(5))
        #expect(engine.touchDown(keyID: "modifier-8-left", holdAction: .modifier(.command), at: t5) == .none)
        #expect(
            engine.touchDown(keyID: "esc", holdAction: .modifier(.command), at: t5.advanced(by: .milliseconds(50)))
                == .none
        )
        #expect(
            engine.evaluateHold(for: "modifier-8-left", at: t5.advanced(by: .milliseconds(280)))
                == .beginHeldModifier(.command)
        )
        #expect(engine.evaluateHold(for: "esc", at: t5.advanced(by: .milliseconds(330))) == .none)
        #expect(engine.touchUp(keyID: "modifier-8-left", insideBounds: true) == .none)
        #expect(engine.touchUp(keyID: "esc", insideBounds: true) == .endHeldModifier(.command))
    }

    @MainActor
    @Test(
        "Held modifiers emit real key down/up, clear on view-only, and block in view-only [control:toolbar-hold-phases]"
    )
    func heldModifiersSendRealKeyPhasesAndRespectViewOnly() async throws {
        let suiteName = "vetro.test.toolbar.store.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fixture = try await makeConnectedToolbarStore(defaults: defaults)
        let store = fixture.store
        let transport = fixture.transport
        let hostStore = fixture.hostStore

        await store.beginHeldOnScreenModifier(.command)
        await store.tapOnScreenKey(scancode: MacKeycodeMap.keyC)
        await store.endHeldOnScreenModifier(.command)
        await store.triggerSystemAction(.appExpose)
        await store.triggerToolbarShortcut(.paste)

        let sentInteractive = await transport.sentInputEvents
        #expect(sentInteractive == [
            .key(scancode: MacKeycodeMap.command, isDown: true, modifiers: [.command]),
            .key(scancode: MacKeycodeMap.keyC, isDown: true, modifiers: [.command]),
            .key(scancode: MacKeycodeMap.keyC, isDown: false, modifiers: [.command]),
            .key(scancode: MacKeycodeMap.command, isDown: false, modifiers: []),
            .systemAction(.appExpose),
            .key(scancode: MacKeycodeMap.keyV, isDown: true, modifiers: [.command]),
            .key(scancode: MacKeycodeMap.keyV, isDown: false, modifiers: [])
        ])

        await store.beginHeldOnScreenModifier(.option)
        await store.releaseHeldInputsForHostViewOnly()
        let afterRelease = await transport.sentInputEvents
        #expect(afterRelease.suffix(2) == [
            .key(scancode: MacKeycodeMap.option, isDown: true, modifiers: [.option]),
            .key(scancode: MacKeycodeMap.option, isDown: false, modifiers: [])
        ])

        let display = DisplayDescriptor(id: 1, name: "Main", width: 1920, height: 1080, scaleFactor: 2)
        store.connectionState = .connected(hostName: "Studio Mac", displays: [display], hostInputEnabled: false)
        await store.beginHeldOnScreenModifier(.shift)
        await store.triggerSystemAction(.missionControl)
        await store.triggerToolbarShortcut(.copy)
        #expect(await transport.sentInputEvents == afterRelease)

        store.setToolbarHoldAction(.systemAction(.volumeUp), forKeyID: "esc")
        store.moveToolbarKey(in: .modifierRow, from: 0, to: 3)

        let secondStore = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: InMemoryClientKeychainBackend()),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            productivityConfig: ClientProductivityConfiguration(toolbarDefaults: defaults)
        )
        #expect(secondStore.toolbarConfiguration.holdAction(forKeyID: "esc") == .systemAction(.volumeUp))
        #expect(secondStore.toolbarConfiguration.modifierRow.last == "tab")

        await store.disconnect(reason: "test complete")
    }

    struct ConnectedToolbarFixture {
        let store: WorkspaceStore
        let transport: GatedOrderTransport
        let hostStore: PairedHostStore
    }

    @MainActor
    func makeConnectedToolbarStore(
        defaults: UserDefaults,
        pauseFirstInput: Bool = false
    ) async throws -> ConnectedToolbarFixture {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let transport = GatedOrderTransport(pauseFirstInput: pauseFirstInput)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport },
            productivityConfig: ClientProductivityConfiguration(toolbarDefaults: defaults)
        )
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()
        try await store.connect(to: host)

        let deadline = ContinuousClock.now + .seconds(2)
        while store.readyInputSurfaceRevision == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.readyInputSurfaceRevision != nil)
        return ConnectedToolbarFixture(store: store, transport: transport, hostStore: hostStore)
    }

    @Test("VoiceOver accessibility label speaks both the tap action and the hold action")
    func voiceOverSpeaksTapAndHoldActions() {
        let withSystemHold = String(localized: MacKeyboardView.accessibilityLabel(
            tapName: "Esc",
            holdAction: .systemAction(.spotlight)
        ))
        #expect(withSystemHold.contains("Esc"))
        #expect(withSystemHold.contains("Spotlight"))

        let withModifierHold = String(localized: MacKeyboardView.accessibilityLabel(
            tapName: "Command",
            holdAction: .modifier(.command)
        ))
        #expect(withModifierHold.contains("Command"))
        #expect(withModifierHold.localizedCaseInsensitiveContains("hold"))

        let withoutHold = String(localized: MacKeyboardView.accessibilityLabel(tapName: "Tab", holdAction: .none))
        #expect(withoutHold == "Tab")
    }

    @Test("Cancelling an active key hold releases held modifier without firing a tap")
    func cancelKeyReleasesHeldModifierWithoutTap() {
        var engine = ToolbarKeyHoldEngine()
        let start = ContinuousClock.now

        #expect(engine.touchDown(keyID: "modifier-8-left", holdAction: .modifier(.command), at: start) == .none)
        #expect(engine.cancel(keyID: "modifier-8-left") == .none)
        #expect(engine.activeTouches.isEmpty)

        #expect(engine.touchDown(keyID: "modifier-8-left", holdAction: .modifier(.command), at: start) == .none)
        #expect(
            engine.evaluateHold(
                for: "modifier-8-left",
                at: start.advanced(by: ToolbarKeyHoldEngine.holdThreshold)
            ) == .beginHeldModifier(.command)
        )
        #expect(engine.cancel(keyID: "modifier-8-left") == .endHeldModifier(.command))
        #expect(engine.activeHeldModifiers.isEmpty)
        #expect(engine.cancel(keyID: "modifier-8-left") == .none)
    }

    @Test("Wide keyboard honors saved Tab order and exposes right Option and Command hold settings")
    func wideKeyboardHonorsTabOrderAndRightModifierHoldSettings() throws {
        let reordered = KeyboardToolbarConfiguration.default
            .movingKey(in: .modifierRow, from: 0, to: 3)
            .settingHoldAction(.shortcut(.copy), forKeyID: "modifier-4-right")
            .settingHoldAction(.systemAction(.spotlight), forKeyID: "modifier-8-right")

        let wideRows = MacKeyboardView.layout(
            page: .letters,
            functionRow: .systemActions,
            width: .wide,
            toolbar: reordered
        )
        let topCharRow = wideRows[2]
        #expect(!topCharRow.keys.contains { $0.id == "tab" })

        let bottomRow = try #require(wideRows.last)
        let leftClusterIDs = Array(bottomRow.keys.dropFirst().prefix(4).map(\.id))
        #expect(leftClusterIDs == reordered.modifierRow)
        #expect(leftClusterIDs.last == "tab")

        #expect(KeyboardToolbarCatalog.extraModifierKeyIDs.contains("modifier-4-right"))
        #expect(KeyboardToolbarCatalog.extraModifierKeyIDs.contains("modifier-8-right"))
        let rightOptionTitle = String(localized: KeyboardToolbarCatalog.descriptor(forKeyID: "modifier-4-right").title)
        let rightCommandTitle = String(localized: KeyboardToolbarCatalog.descriptor(forKeyID: "modifier-8-right").title)
        #expect(rightOptionTitle == "Right Option")
        #expect(rightCommandTitle == "Right Command")
        #expect(reordered.holdAction(forKeyID: "modifier-4-right") == .shortcut(.copy))
        #expect(reordered.holdAction(forKeyID: "modifier-8-right") == .systemAction(.spotlight))
    }

    @Test("Hardware keystrokes preserve held toolbar modifiers and combine with physical modifiers")
    func hardwareKeystrokesPreserveHeldToolbarModifiers() {
        var forwarder = PhysicalKeyboardForwarder()
        let cmdDown = forwarder.beginHeldOnScreenModifier(.command)
        #expect(cmdDown == [.key(scancode: MacKeycodeMap.command, isDown: true, modifiers: [.command])])

        let keyDown = forwarder.handlePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [.shift])
        #expect(keyDown == [.key(scancode: MacKeycodeMap.keyA, isDown: true, modifiers: [.shift, .command])])
        #expect(forwarder.activeModifiers == [.shift, .command])

        let keyUp = forwarder.handlePhysicalKeyUp(hidUsageCode: 0x04, modifiers: [])
        #expect(keyUp == [.key(scancode: MacKeycodeMap.keyA, isDown: false, modifiers: [.command])])
        #expect(forwarder.activeModifiers == [.command])

        let physicalShiftDown = forwarder.handlePhysicalKeyDown(hidUsageCode: 0x05, modifiers: [.shift])
        #expect(physicalShiftDown == [.key(scancode: MacKeycodeMap.keyB, isDown: true, modifiers: [.shift, .command])])
        let cmdUp = forwarder.endHeldOnScreenModifier(.command)
        #expect(cmdUp == [.key(scancode: MacKeycodeMap.command, isDown: false, modifiers: [.shift])])
        #expect(forwarder.activeModifiers == [.shift])
    }
}

@MainActor
extension KeyboardToolbarTests {
    @Test("Holding Left Command on hardware and toolbar releases cleanly when the final holder lifts")
    func sharedHardwareAndToolbarCommandReleasesCleanlyOnFinalLift() async throws {
        let suiteName = "vetro.test.toolbar.shared-cmd.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fixture = try await makeConnectedToolbarStore(defaults: defaults)
        let store = fixture.store
        let transport = fixture.transport

        await store.handlePhysicalKeyDown(hidUsageCode: 0xE3, modifiers: [.command])
        await store.beginHeldOnScreenModifier(.command)
        await store.handlePhysicalKeyUp(hidUsageCode: 0xE3, modifiers: [])
        await store.endHeldOnScreenModifier(.command)

        let firstOrder = await transport.sentInputEvents
        #expect(firstOrder == [
            .key(scancode: MacKeycodeMap.command, isDown: true, modifiers: [.command]),
            .key(scancode: MacKeycodeMap.command, isDown: false, modifiers: [])
        ])

        await store.beginHeldOnScreenModifier(.command)
        await store.handlePhysicalKeyDown(hidUsageCode: 0xE3, modifiers: [.command])
        await store.endHeldOnScreenModifier(.command)
        await store.handlePhysicalKeyUp(hidUsageCode: 0xE3, modifiers: [])

        let secondOrder = await transport.sentInputEvents
        #expect(secondOrder.suffix(2) == [
            .key(scancode: MacKeycodeMap.command, isDown: true, modifiers: [.command]),
            .key(scancode: MacKeycodeMap.command, isDown: false, modifiers: [])
        ])

        await store.disconnect(reason: "test complete")
    }

    @Test("Triggering a system action while the input surface is pending does not increment counters")
    func triggerSystemActionWhileSurfacePendingLeavesCountersZero() async throws {
        let suiteName = "vetro.test.toolbar.pending-surface.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fixture = try await makeConnectedToolbarStore(defaults: defaults)
        let store = fixture.store
        let transport = fixture.transport

        store.displayFocusState.pendingRequestID = UUID()
        #expect(store.readyInputSurfaceRevision == nil)

        await store.triggerSystemAction(.spotlight)

        #expect(store.keyboardForwarder.counters.systemActionsCount == 0)
        #expect(await transport.sentInputEvents.isEmpty)

        await store.disconnect(reason: "test complete")
    }

    @Test("Physical Command press while surface is pending does not suppress later toolbar Command hold")
    func pendingSurfacePhysicalCommandDoesNotSuppressToolbarHold() async throws {
        let suiteName = "vetro.test.toolbar.pending-phys.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fixture = try await makeConnectedToolbarStore(defaults: defaults)
        let store = fixture.store
        let transport = fixture.transport

        store.displayFocusState.pendingRequestID = UUID()
        #expect(store.readyInputSurfaceRevision == nil)

        await store.handlePhysicalKeyDown(hidUsageCode: 0xE3, modifiers: [.command])
        #expect(store.keyboardForwarder.heldScancodes.isEmpty)
        #expect(await transport.sentInputEvents.isEmpty)

        store.displayFocusState.pendingRequestID = nil
        #expect(store.readyInputSurfaceRevision != nil)

        await store.beginHeldOnScreenModifier(.command)
        await store.endHeldOnScreenModifier(.command)

        #expect(await transport.sentInputEvents == [
            .key(scancode: MacKeycodeMap.command, isDown: true, modifiers: [.command]),
            .key(scancode: MacKeycodeMap.command, isDown: false, modifiers: [])
        ])

        await store.disconnect(reason: "test complete")
    }

    @Test("Host surface change drops queued physical Command without suppressing later toolbar Command hold")
    func hostSurfaceChangeDropsQueuedPhysicalCommandWithoutSuppressingToolbarHold() async throws {
        let suiteName = "vetro.test.toolbar.host-surface.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fixture = try await makeConnectedToolbarStore(defaults: defaults, pauseFirstInput: true)
        let store = fixture.store
        let transport = fixture.transport
        do {
            try #require(store.readyInputSurfaceRevision == 1)

            let firstTask = try #require(store.enqueuePhysicalKeyDown(hidUsageCode: 0x04, modifiers: []))
            await transport.waitUntilFirstInputPaused()
            let queuedCmdTask = try #require(store.enqueuePhysicalKeyDown(hidUsageCode: 0xE3, modifiers: [.command]))

            let info = try DisplaySurfaceInfo(
                displayID: 2, isVirtual: false, aspect: nil, width: 1920, height: 1080, scaleFactor: 2
            )
            try await transport.enqueueInbound(
                TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(info: info, surfaceRevision: 2)
            )
            let rev2Wait = ContinuousClock.now + .seconds(2)
            while store.displayFocusState.activeOutcome?.surfaceRevision != 2, ContinuousClock.now < rev2Wait {
                try await Task.sleep(for: .milliseconds(10))
            }
            await transport.resumeFirstInput()
            await firstTask.value
            await queuedCmdTask.value

            let rev2Keyframe = try TestVideoEncoderHelper.makeVideoWireFrame(
                surfaceRevision: 2, sequence: 2, isKeyframe: true
            )
            await transport.enqueueInbound(rev2Keyframe)
            let rev2Deadline = ContinuousClock.now + .seconds(2)
            while store.readyInputSurfaceRevision != 2, ContinuousClock.now < rev2Deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            await store.beginHeldOnScreenModifier(.command)
            await store.endHeldOnScreenModifier(.command)
            let rev2Events = await transport.sentSurfaceInputs.filter { $0.surfaceRevision == 2 }.map(\.event)
            #expect(rev2Events == [
                .key(scancode: MacKeycodeMap.command, isDown: true, modifiers: [.command]),
                .key(scancode: MacKeycodeMap.command, isDown: false, modifiers: [])
            ])
        } catch {
            await transport.resumeFirstInput()
            await store.disconnect(reason: "test failed")
            throw error
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("Dropped rev 1 physical Command does not erase a newer rev 2 Command hold during transient loss")
    func droppedRev1CommandDoesNotEraseNewerRev2CommandHold() throws {
        var forwarder = PhysicalKeyboardForwarder()
        _ = forwarder.handlePhysicalKeyDown(hidUsageCode: 0xE3, modifiers: [.command])
        let rev1Token = try #require(forwarder.lastPhysicalKeyDownToken)

        _ = forwarder.releaseAllHeldKeysWithoutPausing()
        _ = forwarder.handlePhysicalKeyDown(hidUsageCode: 0xE3, modifiers: [.command])
        let rev2Token = try #require(forwarder.lastPhysicalKeyDownToken)
        #expect(rev1Token != rev2Token)

        forwarder.clearUnsentPhysicalKeyDown(MacKeycodeMap.command, token: rev1Token)
        #expect(forwarder.physicalHeldScancodes.contains(MacKeycodeMap.command))
        #expect(forwarder.activeModifiers == [.command])

        let rev2Release = forwarder.handlePhysicalKeyUp(hidUsageCode: 0xE3, modifiers: [])
        #expect(rev2Release == [.key(scancode: MacKeycodeMap.command, isDown: false, modifiers: [])])

        _ = forwarder.handlePhysicalKeyDown(hidUsageCode: 0xE3, modifiers: [.command])
        let droppedToken = try #require(forwarder.lastPhysicalKeyDownToken)
        forwarder.clearUnsentPhysicalKeyDown(MacKeycodeMap.command, token: droppedToken)
        #expect(!forwarder.physicalHeldScancodes.contains(MacKeycodeMap.command))
        #expect(forwarder.activeModifiers.isEmpty)
        #expect(
            forwarder.beginHeldOnScreenModifier(.command)
                == [.key(scancode: MacKeycodeMap.command, isDown: true, modifiers: [.command])]
        )
    }
}
