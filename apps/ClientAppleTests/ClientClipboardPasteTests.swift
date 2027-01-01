import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@MainActor
@Suite("After Paste to Mac, one tap pastes on the Mac", .serialized, .timeLimit(.minutes(1)))
struct ClientClipboardPasteTests {
    enum Block: CaseIterable {
        case viewOnly, lockedMac, passwordField
    }

    private func phoneAfterThePush() async throws -> DisplayFocusClientFixture {
        let phone = try await makeDisplayFocusClientFixture(
            productivityConfig: ClientProductivityConfiguration(pasteboard: FakeClientPasteboard(initialText: "a note"))
        )
        await phone.store.setModalPresented(false)
        await phone.store.pushClipboardToHost()
        guard case let .sending(request) = phone.store.clipboardPushStatus else {
            Issue.record("The phone sent no copy.")
            return phone
        }
        phone.store.handleIncomingClipboardPushResult(requestID: request, result: .applied)
        return phone
    }

    private func keys(of phone: DisplayFocusClientFixture) async -> [InputEvent] {
        await phone.store.sendQueueTail?.value
        return await phone.transport.sentSurfaceInputs.map(\.event)
    }

    @Test("Paste presses Command-V one time, also after two taps [control:client-clipboard-paste-button]")
    func pastePressesOneCommandV() async throws {
        let phone = try await phoneAfterThePush()
        #expect(phone.store.openMessages.contains { $0.id.kind == .clipboard && $0.endsByItself })

        await phone.store.pasteOnTheMac()
        await phone.store.pasteOnTheMac()

        #expect(await keys(of: phone) == [
            .key(scancode: 0x09, isDown: true, modifiers: .command, names: .usLabel),
            .key(scancode: 0x09, isDown: false, modifiers: [], names: .usLabel)
        ])
        #expect(phone.store.clipboardPushStatus == .idle)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "A block after the copy sends no key and says why [control:client-clipboard-paste-blocked]",
        arguments: Block.allCases
    )
    func blockStopsThePaste(block: Block) async throws {
        let phone = try await phoneAfterThePush()
        switch block {
        case .viewOnly:
            try await phone.transport.enqueueInbound(.control(.setInputEnabled(false)))
            try await waitForClientCondition(label: "View-Only") { phone.store.inputBlockReason == .viewOnly }
        case .lockedMac: phone.store.handleIncomingInputBlock(.screenLocked)
        case .passwordField: phone.store.handleIncomingInputBlock(.passwordField)
        }
        phone.store.dismissInputBlockNotice()

        await phone.store.pasteOnTheMac()

        #expect(await keys(of: phone).isEmpty)
        #expect(phone.store.visibleInputBlock != nil)
        #expect(phone.store.clipboardPushStatus == .idle)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A copy on the Mac pastes nothing by itself [control:client-clipboard-no-auto-paste]")
    func copyPastesNothingByItself() async throws {
        let phone = try await phoneAfterThePush()
        #expect(phone.store.clipboardPushStatus == .applied)
        #expect(await keys(of: phone).isEmpty)
        phone.store.dismissClipboardPushStatus()
        await phone.store.pasteOnTheMac()
        #expect(await keys(of: phone).isEmpty)
        await phone.store.disconnect(reason: "test complete")
    }
}
