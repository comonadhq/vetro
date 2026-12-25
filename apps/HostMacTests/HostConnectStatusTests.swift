import Foundation
import Testing
@testable import VetroHost

@Suite("Host Status Line")
struct HostConnectStatusTests {
    struct Row: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let line: String
        let step: HostConnectStep?
        let change: @Sendable (inout HostConnectStatusInput) -> Void

        var input: HostConnectStatusInput {
            var input = HostConnectStatusInput()
            change(&input)
            return input
        }
    }

    static let rows = [
        Row(testDescription: "ready on this network", line: "A phone can connect on this network.", step: nil) { _ in },
        Row(testDescription: "ready from other places", line: "A phone can connect.", step: nil) {
            $0.hasRemoteRoute = true
        },
        Row(testDescription: "connected", line: "Alex iPhone is connected.", step: nil) {
            $0.connectedPhone = "Alex iPhone"
            $0.isViewOnly = true
        },
        Row(
            testDescription: "update",
            line: "A phone cannot connect while Vetro updates. Wait 2 minutes.",
            step: nil
        ) { $0.isUpdating = true },
        Row(testDescription: "no setup", line: "A phone cannot connect. Finish the setup.", step: .openSetup) {
            $0.wish = .notSet
            $0.isListening = false
        },
        Row(
            testDescription: "no setup, after an update from the phone",
            line: "A phone can connect only until Vetro closes. Finish the setup.",
            step: .openSetup
        ) { $0.wish = .notSet },
        Row(
            testDescription: "off, before each other fault",
            line: "A phone cannot connect, because sharing is off. Start sharing.",
            step: .startSharing
        ) {
            $0.wish = .off
            $0.isListening = false
            $0.devices = .unreadable
            $0.hasNetwork = false
            $0.needsScreenRecording = true
        },
        Row(
            testDescription: "missing key",
            line: "A phone cannot connect, because the Keychain does not have the key of Vetro now. "
                + "Restart this Mac. If this line stays, start again.",
            step: .startAgain
        ) {
            $0.devices = .keyMissing
            $0.isListening = false
        },
        Row(
            testDescription: "unreadable devices",
            line: "A phone cannot connect, because Vetro cannot read the Keychain. Try again.",
            step: .tryAgain
        ) {
            $0.devices = .unreadable
            $0.isListening = false
        },
        Row(
            testDescription: "devices of a newer version",
            line: "A phone cannot connect, because a newer Vetro saved the keys of this Mac. Update Vetro for Mac.",
            step: nil
        ) {
            $0.devices = .savedByANewerVersion
            $0.isListening = false
        },
        Row(
            testDescription: "no device",
            line: "A phone cannot connect, because no phone is paired. Pair a device.",
            step: .pairDevice
        ) {
            $0.devices = .loaded(count: 0)
            $0.isListening = false
        },
        Row(
            testDescription: "no device, Pair Device is open",
            line: "A phone cannot connect yet. Scan the code in Pair Device.",
            step: nil
        ) {
            $0.devices = .loaded(count: 0)
            $0.isPairing = true
        },
        Row(
            testDescription: "no network",
            line: "A phone cannot connect, because this Mac has no network. Connect it to a network.",
            step: .openNetworkSettings
        ) { $0.hasNetwork = false },
        Row(testDescription: "starting", line: "A phone cannot connect yet. Wait 10 seconds.", step: nil) {
            $0.isListening = false
            $0.isStarting = true
        },
        Row(
            testDescription: "failed start",
            line: "A phone cannot connect, because sharing did not start. Try again.",
            step: .tryAgain
        ) { $0.isListening = false },
        Row(
            testDescription: "both permissions missing",
            line: "A phone can connect, but it gets no picture. Allow Screen Recording.",
            step: .openScreenRecording
        ) {
            $0.needsScreenRecording = true
            $0.accessibilityGap = .noApp(asksPerApp: false)
        },
        Row(
            testDescription: "Accessibility missing",
            line: "A phone can connect, but it can only watch. Allow Accessibility.",
            step: .openAccessibility
        ) {
            $0.accessibilityGap = .noApp(asksPerApp: false)
            $0.isViewOnly = true
        },
        Row(
            testDescription: "Accessibility missing on macOS 27.3",
            line: "A phone can connect, but it can only watch. "
                + "In System & App Protection Override, remove Vetro for Mac if it is there. "
                + "Then add it and choose Override System Protections.",
            step: .openAccessibility
        ) {
            $0.accessibilityGap = .noApp(asksPerApp: true)
            $0.isViewOnly = true
        },
        Row(
            testDescription: "Accessibility for only some apps",
            line: "Vetro can control only some apps. "
                + "In System & App Protection Override, remove Vetro for Mac if it is there. "
                + "Then add it and choose Override System Protections.",
            step: .openAccessibility
        ) {
            $0.accessibilityGap = .someApps
            $0.isViewOnly = true
        },
        Row(
            testDescription: "login item waits",
            line: "A phone can connect, but not after a restart. Allow Vetro for Mac in Login Items.",
            step: .openLoginItems
        ) { $0.needsLoginItemApproval = true },
        Row(
            testDescription: "View-Only",
            line: "A phone can connect, but it can only watch. View-Only is on.",
            step: nil
        ) { $0.isViewOnly = true }
    ]

    @Test("Each state gives one line and at most one step [control:host-status-line]", arguments: rows)
    func eachStateGivesOneLine(row: Row) {
        let status = HostConnectStatus(row.input)

        #expect(status.line == row.line)
        #expect(status.step == row.step)
        #expect((status.tone == .blocked) == row.line.hasPrefix("A phone cannot connect"))
    }
}
