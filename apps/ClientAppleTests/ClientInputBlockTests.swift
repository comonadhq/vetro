import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Client Input Block Reasons", .serialized)
@MainActor
struct ClientInputBlockTests {
    @Test("A secure field gives guidance before the first key and one alert across overlapping prompts")
    func macNeedsAttention() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        defer { Task { await store.disconnect(reason: "test complete") } }
        try await ClientCareTestSupport.enqueueControl(.askReadiness(isOn: true), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.canAsk }
        let count = store.history.entries.count
        store.handleIncomingInputBlock(.passwordField)
        #expect(store.visibleInputBlock == .passwordField)
        #expect(store.activityStatus == .attention)
        let question = store.sessionQuestion
        #expect(question != nil)
        store.handleIncomingMacPrompt(.permission)
        store.dismissMacPromptNotice()
        store.handleIncomingInputBlock(nil)
        #expect(store.sessionQuestion == question)
        #expect(store.history.entries.count == count + 1)
        #expect(!store.canAsk)
        store.handleIncomingMacPrompt(nil)
        #expect(store.sessionQuestion == nil)
        #expect(store.activityStatus == .connected)
        #expect(store.history.entries.count == count + 2)
        #expect(store.canAsk)
    }

    @Test("A blocked key press brings the reason back until the Mac accepts input [control:client-input-block-notice]")
    func blockedKeyPressBringsTheReasonBack() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        #expect(store.inputBlockReason == nil)

        try await ClientCareTestSupport.enqueueControl(.inputBlock(.passwordField), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .passwordField }
        let letter = try #require(MacKeyboardView.layout(.block, layer: .base).flatMap(\.rows).flatMap(\.self).first)
        let keyboard = KeyboardTouchController(store: store, feedback: SystemKeyFeedbackPlayer.shared)
        for key in [letter, MacKeyboardView.Key(role: .system(.missionControl)), .init(role: .modifier(.command))] {
            store.dismissInputBlockNotice()
            #expect(store.visibleInputBlock == nil)
            keyboard.activate(key)
            #expect(store.visibleInputBlock == .passwordField, "\(key.id)")
        }
        store.dismissInputBlockNotice()
        await store.triggerShortcut(.copy)
        #expect(store.visibleInputBlock == .passwordField)

        try await ClientCareTestSupport.enqueueControl(.inputBlock(nil), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == nil }
        #expect(store.visibleInputBlock == nil)

        await store.disconnect(reason: "test complete")
    }

    @Test("A prompt of macOS shows until it closes or the person closes the message [control:client-mac-prompt]")
    func promptShowsUntilItCloses() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        try await ClientCareTestSupport.enqueueControl(.macPrompt(.touchID), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.visibleMacPrompt == .touchID }
        store.dismissMacPromptNotice()
        #expect(store.visibleMacPrompt == nil)
        try await ClientCareTestSupport.enqueueControl(.macPrompt(.password), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.visibleMacPrompt == .password }
        try await ClientCareTestSupport.enqueueControl(.macPrompt(nil), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.screenState.macPrompt == nil }
        #expect(store.visibleMacPrompt == nil)

        store.handleIncomingMacPrompt(.question)
        store.dismissMacPromptNotice()
        let earlier = store.screenState.macPromptCount
        store.handleIncomingMacPrompt(.question)
        #expect(store.visibleMacPrompt == .question)
        #expect(store.screenState.macPromptCount == earlier + 1)
        await store.disconnect(reason: "test complete")
        #expect(store.visibleMacPrompt == nil)
        for prompt in MacPrompt.allCases {
            #expect(prompt.message.key.contains(prompt == .question ? "The Mac shows" : "on the Mac"))
        }
    }

    @Test(
        "A prompt shows with a stop of the sharing and before a password field [control:client-mac-prompt-order]"
    )
    func promptShowsWithTheReason() async throws {
        let (store, _) = try await ClientCareTestSupport.makeConnectedCareStore()
        for reason in [InputBlockReason.sharingStopped, .accessibilityMissing, .passwordField] {
            store.handleIncomingMacPrompt(.question)
            store.handleIncomingInputBlock(reason)
            store.showInputBlockNotice()
            let isFirst = reason == .accessibilityMissing
            #expect(store.shownKinds == [isFirst ? .inputBlock : .macPrompt], "\(reason)")
            #expect((store.blockedPanel != nil) == (reason == .sharingStopped), "\(reason)")
            store.dismissInputBlockNotice()
            #expect(store.shownKinds == [.macPrompt])
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("VoiceOver speaks each prompt one time, when it is visible [control:client-mac-prompt-spoken]")
    func promptIsSpokenWhenItShows() async throws {
        let (store, _) = try await ClientCareTestSupport.makeConnectedCareStore()
        store.handleIncomingInputBlock(.accessibilityMissing)
        store.showInputBlockNotice()
        store.handleIncomingMacPrompt(.question)
        let place = MessagePlace.workspace(isCovered: false, showsGuide: false)
        let words = String(localized: MacPrompt.question.message)
        #expect(store.takeWords(in: place)?.contains(words) == false)
        store.dismissInputBlockNotice()
        #expect(store.takeWords(in: place) == words)
        #expect(store.takeWords(in: place) == nil)
        store.handleIncomingMacPrompt(.question)
        #expect(store.takeWords(in: place) == words)
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "VoiceOver speaks a blocked input as two sentences [control:client-block-voice]",
        arguments: InputBlockReason.allCases
    )
    func blockIsSpokenAsTwoSentences(reason: InputBlockReason) async throws {
        let (store, _) = try await ClientCareTestSupport.makeConnectedCareStore()
        store.handleIncomingInputBlock(reason)
        store.showInputBlockNotice()
        let title = String(localized: reason.title)
        let next = String(localized: store.nextStep(for: reason))
        let place = MessagePlace.workspace(isCovered: false, showsGuide: false)

        #expect(store.takeWords(in: .page) == nil && store.takeWords(in: .panel) == nil)
        let words = try #require(store.takeWords(in: place))
        #expect(title.hasSuffix(".") && words == store.blockedPanel?.words ?? "\(title) \(next)", "\(words)")
        #expect((store.blockedPanel == nil) == [.passwordField, .accessibilityMissing].contains(reason))
        #expect(store.takeWords(in: place) == nil)
        await store.disconnect(reason: "test complete")
    }

    @Test("A tap on Command during View-Only does not wait for the next letter [control:client-view-only-modifier]")
    func viewOnlyKeepsNoTappedModifier() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        try await ClientCareTestSupport.waitUntilCareCondition { store.readyInputSurfaceRevision != nil }
        store.toggleOnScreenModifier(.command)
        #expect(store.keyboardForwarder.onScreenModifiers == [.command])
        store.toggleOnScreenModifier(.command)

        try await ClientCareTestSupport.enqueueControl(.setInputEnabled(false), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .viewOnly }
        store.toggleOnScreenModifier(.command)
        #expect(store.keyboardForwarder.onScreenModifiers.isEmpty)
        await store.disconnect(reason: "test complete")
    }

    @Test("A display that fails after a stop on the Mac still names the stop [control:client-stop-reason-stays]")
    func failedDisplayKeepsTheStopReason() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        try await ClientCareTestSupport.enqueueControl(.inputBlock(.sharingStopped), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .sharingStopped }
        store.dismissInputBlockNotice()

        try await ClientCareTestSupport.enqueueControl(
            .surfaceChanged(.unavailable(.captureFailed)),
            on: transport
        )
        try await ClientCareTestSupport.waitUntilCareCondition { store.visibleInputBlock == .sharingStopped }

        #expect(store.displayFocusState.surfaceNoticeBanner == nil)
        await store.disconnect(reason: "test complete")
    }

    @Test("An app that Vetro cannot control stops no other function [control:client-front-app-block]")
    func blockedFrontAppStopsNoOtherFunction() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        try await ClientCareTestSupport.enqueueControl(.inputBlock(.accessibilityMissing), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .accessibilityMissing }
        let letter = try #require(MacKeyboardView.layout(.block, layer: .base).flatMap(\.rows).flatMap(\.self).first)
        store.dismissInputBlockNotice()

        KeyboardTouchController(store: store, feedback: SystemKeyFeedbackPlayer.shared).activate(letter)
        #expect(store.visibleInputBlock == .accessibilityMissing)
        #expect(store.blockOfTheWholeMac == nil)
        #expect(store.canUseMenuCommands)
        #expect(store.canRequestDeviceDisplay)

        try await ClientCareTestSupport.enqueueControl(.setInputEnabled(false), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.blockOfTheWholeMac == .accessibilityMissing }
        await store.disconnect(reason: "test complete")
    }

    @Test("Each refusal of an app gives the same next step [control:client-app-refusal-words]")
    func appRefusalGivesOneNextStep() throws {
        let app = try MenuApp(bundleID: FrontmostAppBundleID("com.example.editor"), name: "Editor")
        let nextStep = { (reason: InputBlockReason) in reason.nextStep(lockedMac: .unlockAtTheMac) }
        let notice = try #require(CommandsNotice(.accessNeeded(app), nextStep: nextStep))
        let allApps = "Open Vetro on the Mac and allow control of all apps."

        #expect(String(localized: notice.title) == "Vetro can’t control Editor.")
        #expect(notice.nextStep.map { String(localized: $0) } == allApps)
        #expect(notice.canTryAgain)
        #expect(String(localized: nextStep(.accessibilityMissing)) == allApps)
        #expect(String(localized: WorkspaceStore.macUnlockNotice(for: .refusedAccessibilityDenied)).hasSuffix(allApps))
    }

    @Test("A Host that gives no reason still names View-Only and a locked screen")
    func hostWithoutReasonsStillNamesTheState() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()

        try await ClientCareTestSupport.enqueueControl(.setInputEnabled(false), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .viewOnly }

        try await ClientCareTestSupport.enqueueControl(.inputBlock(.accessibilityMissing), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .accessibilityMissing }

        let locked = HostLockStatePayload(
            isScreenLocked: true,
            isRemoteUnlockEnabled: false,
            isRemoteUnlockConfigured: false
        )
        try await ClientCareTestSupport.enqueueControl(.hostLockState(locked), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .screenLocked }

        await store.disconnect(reason: "test complete")
        #expect(store.inputBlockReason == nil)
    }

    struct LockedMac: Sendable, CustomTestStringConvertible {
        let testDescription: String
        var isPhone = true
        var isEnabled = true
        var hasPassword = true
        var isViewOnly = false
        let step: LockedMacStep
    }

    @Test("A locked Mac names the step that helps this person [control:client-locked-step]", arguments: [
        LockedMac(testDescription: "ready", step: .unlockHere),
        LockedMac(testDescription: "the setting is off", isEnabled: false, step: .turnOnRemoteUnlock),
        LockedMac(testDescription: "no saved password", hasPassword: false, step: .finishRemoteUnlock),
        LockedMac(testDescription: "View-Only", isViewOnly: true, step: .unlockAtTheMac),
        LockedMac(testDescription: "iPad", isPhone: false, step: .needsIPhone),
        LockedMac(testDescription: "iPad, the setting is off", isPhone: false, isEnabled: false, step: .needsIPhone),
        LockedMac(testDescription: "iPad, View-Only", isPhone: false, isViewOnly: true, step: .unlockAtTheMac)
    ])
    func lockedMacNamesTheUsefulStep(row: LockedMac) async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore(
            macUnlockAuthenticator: MacUnlockBiometricAuthenticator(isPhoneIdiom: { row.isPhone })
        )
        if row.isViewOnly {
            try await ClientCareTestSupport.enqueueControl(.setInputEnabled(false), on: transport)
        }
        try await ClientCareTestSupport.enqueueControl(.hostLockState(HostLockStatePayload(
            isScreenLocked: true,
            isRemoteUnlockEnabled: row.isEnabled,
            isRemoteUnlockConfigured: row.hasPassword
        )), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .screenLocked }

        #expect(store.lockedMacStep == row.step)
        #expect(store.nextStep(for: .screenLocked) == row.step.sentence)
        #expect(store.block(of: .lockMac) == .macRefuses(.screenLocked, lockedMac: row.step))
        if [.turnOnRemoteUnlock, .finishRemoteUnlock].contains(row.step) {
            #expect(store.block(of: .unlockMac) == .unlockIsOff(row.step))
        }
        #expect(store.canOfferBiometricMacUnlock == (row.step == .unlockHere))
        await store.disconnect(reason: "test complete")
    }

    @Test("The sentences for a locked Mac name the setting and the iPhone [control:client-locked-words]")
    func lockedMacSentences() {
        #expect(LockedMacStep.allCases.map { String(localized: $0.sentence) } == [
            "Go back to the Mac picture and tap Unlock.",
            "To unlock it with Vetro, use an iPhone.",
            "Turn on Unlock With iPhone in Vetro for Mac.",
            "Set up Unlock With iPhone again in Vetro for Mac.",
            "Unlock it on the Mac to continue."
        ])
        #expect(String(localized: InputBlockReason.screenLocked.title) == "The Mac is locked.")
    }
}
