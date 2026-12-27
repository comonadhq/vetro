import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("App icons in window lists", .serialized, .timeLimit(.minutes(1)))
struct WindowIconTests {
    @Test("A Mac keeps its picture until removal and respects a chosen symbol [control:client-mac-icon]")
    func macIcon() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        let mac = phone.hostRecord
        let key = mac.publicKeyHex
        let file = MacIcons.file(for: key)
        defer {
            MacDeviceKind.forget(mac)
            store.forgetMac(key)
        }
        #expect(store.macGlyph(for: mac).artwork == nil)
        try await waitForClientCondition {
            await phone.transport.sentControlMessages.contains(.device(.requestMacHardwareIcon))
        }
        let icon = try MacHardwareIcon(png: picture(side: MacHardwareIcon.side))
        try await phone.transport.enqueueInbound(.control(.device(.macHardwareIcon(icon))))
        try await waitForClientCondition { store.macGlyph(for: mac).artwork?.image != nil }
        #expect(store.macGlyph(for: mac).artwork?.image?.width == MacHardwareIcon.side)
        #expect(try Data(contentsOf: file) == icon.png)
        await store.requestMacIcon(token: store.activeSessionToken)
        let sent = await phone.transport.sentControlMessages
        #expect(sent.filter { $0 == .device(.requestMacHardwareIcon) }.count == 1)
        await store.disconnect(reason: "test complete")
        store.firstScreen.macIcons = MacIcons()
        await store.restoreMacIcons()
        #expect(store.macGlyph(for: mac).artwork?.image != nil)
        store.changeIcon(of: mac, to: .mini)
        #expect(store.macGlyph(for: mac).artwork == nil)
        #expect(store.macGlyph(for: mac).systemImage == MacDeviceKind.mini.systemImage)
        store.changeIcon(of: mac, to: nil)
        #expect(store.macGlyph(for: mac).artwork?.image != nil)
        await store.removeHost(mac)
        #expect(store.firstScreen.macIcons.images.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("A stale or invalid Mac icon never replaces the fallback [control:client-mac-icon-invalid]")
    func invalidMacIcon() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        let key = phone.hostRecord.publicKeyHex
        defer { store.forgetMac(key) }
        try await waitForClientCondition {
            await phone.transport.sentControlMessages.contains(.device(.requestMacHardwareIcon))
        }
        let icon = try MacHardwareIcon(png: picture(side: MacHardwareIcon.side))
        let small = try MacHardwareIcon(png: picture())
        #expect(await WindowIcons.decode(small.png, side: MacHardwareIcon.side) == nil)
        try small.png.write(to: MacIcons.file(for: key))
        await store.restoreMacIcons()
        #expect(store.firstScreen.macIcons.images.isEmpty)
        store.receiveMacIcon(icon)
        store.activeSessionToken = UUID()
        await store.disconnect(reason: "test complete")
        store.receiveMacIcon(icon)
        #expect(store.firstScreen.macIcons.images.isEmpty)
        #expect(try Data(contentsOf: MacIcons.file(for: key)) == small.png)
    }

    @Test("All windows of one app share one requested icon on the same Mac [control:client-window-icons]")
    func shared() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        let first = try window(1)
        let second = try window(2)
        let key = phone.hostRecord.publicKeyHex
        try store.noteWindows([first, second, window(3, app: "Hidden", visibility: .minimized)])
        let id = try #require(store.windowIcons.pending?.id)
        let request = try WindowIconRequest([first.identity])
        let message = ControlMessage.windows(.icons(requestID: id, request))
        try await waitForClientCondition { await phone.transport.sentControlMessages.contains(message) }
        let icon = try WindowIcon(window: first.identity, png: picture())
        await store.handleIncomingWindows(.icon(requestID: UUID(), icon))
        let other = try WindowIcon(window: second.identity, png: picture())
        await store.handleIncomingWindows(.icon(requestID: id, other))
        #expect(store.windowIcons.images.isEmpty)
        let payload = try ControlMessage.windows(.icon(requestID: id, icon)).encode()
        try await phone.transport.enqueueInbound(WireFrame(channel: .control, payload: payload))
        try await waitForClientCondition { store.windowIcons.pending == nil }
        let recent = RecentWindow(second)
        #expect(store.artwork(for: recent, on: phone.hostRecord).image?.width == WindowIcon.side)
        #expect(store.artwork(for: first).image != nil)
        #expect(store.windowIcons.image(first.bundleID, on: "another host") == nil)
        try store.noteWindows([window(2, revision: 2)])
        #expect(store.windowIcons.pending == nil)
        await store.disconnect(reason: "test complete")
        #expect(store.artwork(for: recent, on: phone.hostRecord).image != nil)
        store.firstScreen.windows[key]?.atUnixSeconds = store.clock() - RecentWindows.freshSeconds
        store.forgetOldWindows()
        #expect(store.windowIcons.images.isEmpty)
    }

    @Test("The window board accepts no icon from a previous list, lock or Mac [control:client-window-icon-late]")
    func late() async throws {
        let phone = try await makeDisplayFocusClientFixture()
        let store = phone.store
        let first = try window(1)
        let icon = try WindowIcon(window: first.identity, png: picture())
        let board = try WindowBoard(revision: 1, layout: .none, windows: [BoardWindow(window: first, displayID: 1)])
        let id = UUID()
        store.productivity.windows.listID = id
        await store.handleIncomingWindows(.listed(requestID: id, .board(board)))
        let request = try #require(store.windowIcons.pending?.id)
        try store.noteWindows([window(1, revision: 2)])
        await store.handleIncomingWindows(.icon(requestID: request, icon))
        #expect(store.windowIcons.images.isEmpty)
        for reason in [InputBlockReason.screenLocked, .sharingStopped, .screenRecordingMissing] {
            store.noteWindows([first])
            let before = try #require(store.windowIcons.pending?.id)
            store.handleIncomingInputBlock(reason)
            store.handleIncomingInputBlock(nil)
            await store.handleIncomingWindows(.icon(requestID: before, icon))
            #expect(store.windowIcons.images.isEmpty)
        }
        store.noteWindows([first])
        let pending = try #require(store.windowIcons.pending?.id)
        store.hideWindowsForLock()
        await store.handleIncomingWindows(.icon(requestID: pending, icon))
        #expect(store.windowIcons.images.isEmpty)
        store.noteWindows([first])
        let next = try #require(store.windowIcons.pending?.id)
        await store.handleIncomingWindows(.icon(requestID: next, icon))
        #expect(store.artwork(for: first).image != nil)
        store.forgetMac(phone.hostRecord.publicKeyHex)
        #expect(store.windowIcons.images.isEmpty)
        await store.disconnect(reason: "test complete")
    }

    @Test("An older Mac has recognizable initials and no repeated subtitle [control:client-window-icon-fallback]")
    func fallback() async throws {
        let phone = try await makeDisplayFocusClientFixture(features: .v1Baseline.subtracting(.windowIcons))
        let app = try window(1, app: "Music Box")
        phone.store.noteWindows([app])
        #expect(phone.store.windowIcons.pending == nil)
        let art = phone.store.artwork(for: app)
        #expect(art.initials == "MB" && art.image == nil)
        #expect(RecentWindow(app).subtitle() == nil)
        #expect(RecentWindow(app).subtitle(on: "Studio") == "Studio")
        #expect(try RecentWindow(window(2)).subtitle(on: "Studio") == "Studio · Mail")
        #expect(await WindowIcons.decode(picture(side: 64)) == nil)
        #expect(await WindowIcons.decode(Data(picture().prefix(8))) == nil)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("Short titles fit beside the app and longer titles get room below the Mac")
    func windowLayout() throws {
        func measure(_ title: String, size: DynamicTypeSize = .large) throws -> CGSize {
            let row = try MacWindowRow(
                window: RecentWindow(window(2, title: title)),
                artwork: MacAppArtwork(name: "Mail", image: nil),
                placement: .underMac(iconSize: 38, isFirst: true),
                action: {}
            )
            let host = UIHostingController(rootView: row.dynamicTypeSize(size))
            return host.sizeThatFits(in: CGSize(width: 288, height: 800))
        }
        let short = try measure("Inbox")
        let long = try measure("An itinerary for our spring trip to the mountains")
        let large = try measure("Inbox", size: .accessibility3)
        #expect(short.height >= 44)
        #expect(long.height > short.height && long.width <= 288)
        #expect(large.height > short.height && large.width <= 288)
    }

    private func window(
        _ id: UInt32,
        revision: UInt64 = 1,
        app: String = "Mail",
        title: String? = nil,
        visibility: WindowAvailability = .visible
    ) throws -> WindowDescriptor {
        try WindowDescriptor(
            identity: WindowIdentity(windowID: id, ownerPID: app == "Mail" ? 101 : 202, catalogRevision: revision),
            title: title ?? (id == 1 ? app : "Inbox"),
            applicationName: app,
            bundleID: "com.example.\(app)",
            availability: visibility
        )
    }

    private func picture(side: Int = WindowIcon.side) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: side, height: side)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.systemGreen.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }
}
