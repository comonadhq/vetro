import Foundation
import Testing
import TransportCore
@testable import VetroHost

@Suite("Host Status Line")
struct HostConnectStatusTests {
    struct Row: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let line: String
        var detail: String?
        let step: HostConnectStep?
        let change: @Sendable (inout HostConnectStatusInput) -> Void

        var input: HostConnectStatusInput {
            var input = HostConnectStatusInput()
            change(&input)
            return input
        }
    }

    static let rows = connection + permissions + remoteWays

    private static let connection = [
        Row(testDescription: "ready on this network", line: "A phone can connect on this network.", step: nil) { _ in },
        Row(testDescription: "connected", line: "Alex iPhone is connected.", step: nil) {
            $0.connectedPhone = "Alex iPhone"
            $0.isViewOnly = true
        },
        Row(
            testDescription: "update",
            line: "A phone cannot connect while Vetro updates. Wait 2 minutes.",
            step: nil
        ) { $0.isUpdating = true },
        Row(testDescription: "no setup", line: "A phone cannot connect. Finish the setup.", step: .continueSetup) {
            $0.wish = .notSet
            $0.isListening = false
        },
        Row(
            testDescription: "no setup, after an update from the phone",
            line: "A phone can connect until Vetro closes. Finish the setup.",
            step: .continueSetup
        ) { $0.wish = .notSet },
        Row(
            testDescription: "the setup shows its code",
            line: "A phone cannot connect yet. Finish the setup.",
            step: .continueSetup
        ) {
            $0.isSetupOpen = true
            $0.isPairing = true
            $0.devices = .loaded(count: 0)
        },
        Row(
            testDescription: "the setup is open after the pairing",
            line: "A phone can connect. Finish the setup.",
            step: .continueSetup
        ) {
            $0.isSetupOpen = true
            $0.screen = .switchOff(.notAsked)
        },
        Row(
            testDescription: "off, before each other fault",
            line: "A phone cannot connect. Sharing is off.",
            step: .startSharing
        ) {
            $0.wish = .off
            $0.isListening = false
            $0.devices = .unreadable
            $0.hasNetwork = false
            $0.screen = .switchOff(.notAsked)
        },
        Row(
            testDescription: "missing key",
            line: "A phone cannot connect. The key of Vetro is missing.",
            detail: "Restart this Mac. If this line stays, start again.",
            step: .startAgain
        ) {
            $0.devices = .keyMissing
            $0.isListening = false
        },
        Row(
            testDescription: "unreadable devices",
            line: "A phone cannot connect. Vetro cannot read the Keychain.",
            step: .tryAgain
        ) {
            $0.devices = .unreadable
            $0.isListening = false
        },
        Row(
            testDescription: "devices of a newer version",
            line: "A phone cannot connect. Update Vetro for Mac.",
            detail: "A newer Vetro saved the keys of this Mac.",
            step: nil
        ) {
            $0.devices = .savedByANewerVersion
            $0.isListening = false
        },
        Row(testDescription: "no device", line: "A phone cannot connect. No phone is paired.", step: .pairDevice) {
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
            line: "A phone cannot connect. This Mac has no network.",
            step: .openNetworkSettings
        ) { $0.hasNetwork = false },
        Row(testDescription: "starting", line: "A phone cannot connect yet. Wait 10 seconds.", step: nil) {
            $0.isListening = false
            $0.isStarting = true
        },
        Row(testDescription: "failed start", line: "A phone cannot connect. Sharing did not start.", step: .tryAgain) {
            $0.isListening = false
        }
    ]

    private static let noPicture = "A phone can connect, but it gets no picture."

    private static let permissions = [
        Row(
            testDescription: "both permissions missing",
            line: noPicture,
            detail: "Allow Vetro for Mac in Screen & System Audio Recording. macOS asks you first.",
            step: .allowScreenRecording
        ) {
            $0.screen = .switchOff(.notAsked)
            $0.accessibilityGap = .noApp(asksPerApp: false)
        },
        Row(
            testDescription: "macOS asked about the screen",
            line: noPicture,
            detail: "Switch on Vetro for Mac in Screen & System Audio Recording, then choose Quit & Reopen.",
            step: .openScreenRecording
        ) { $0.screen = .switchOff(.asked) },
        Row(
            testDescription: "one restart left",
            line: noPicture,
            detail: "macOS gives Vetro the screen after a restart of Vetro.",
            step: .restartVetro
        ) { $0.screen = .switchOff(.allowedAfterRestart) },
        Row(
            testDescription: "macOS asks about the picture, also in a Session",
            line: noPicture,
            detail: "This Mac shows a question. If it asks about Vetro and this screen, choose Allow.",
            step: nil
        ) {
            $0.screen = .asking(wasRefused: false)
            $0.connectedPhone = "Alex iPhone"
        },
        Row(
            testDescription: "macOS refused the picture",
            line: noPicture,
            detail: "macOS asked about the screen and got no Allow.",
            step: .askForScreenAgain
        ) { $0.screen = .refused },
        Row(
            testDescription: "Accessibility missing",
            line: "A phone can connect, but it can only watch.",
            detail: "Switch on Vetro for Mac in the Accessibility list.",
            step: .openAccessibility
        ) {
            $0.accessibilityGap = .noApp(asksPerApp: false)
            $0.isViewOnly = true
        },
        Row(
            testDescription: "Accessibility missing on macOS 27.3",
            line: "A phone can connect, but it can only watch.",
            detail: "In System & App Protection Override, add Vetro for Mac and choose Override System Protections.",
            step: .openAccessibility
        ) {
            $0.accessibilityGap = .noApp(asksPerApp: true)
            $0.isViewOnly = true
        },
        Row(
            testDescription: "Accessibility for only some apps",
            line: "A phone can connect, but control only some apps.",
            detail: "In System & App Protection Override, remove Vetro for Mac. "
                + "Then add it again and choose Override System Protections.",
            step: .openAccessibility
        ) {
            $0.accessibilityGap = .someApps
            $0.isViewOnly = true
        },
        Row(
            testDescription: "Local Network refused",
            line: "A phone cannot find this Mac on Wi-Fi.",
            detail: "Allow Local Network for Vetro for Mac.",
            step: .openLocalNetwork
        ) { $0.isLocalNetworkRefused = true },
        Row(
            testDescription: "login item waits",
            line: "A phone can connect, but not after a restart.",
            detail: "Allow Vetro for Mac in Login Items.",
            step: .openLoginItems
        ) { $0.needsLoginItemApproval = true },
        Row(
            testDescription: "View-Only",
            line: "A phone can connect, but it can only watch.",
            detail: "View-Only is on.",
            step: nil
        ) { $0.isViewOnly = true }
    ]

    private static let anywhere = "A phone can connect from anywhere."
    private static let onlyHere = "A phone can connect only on this network."

    private static let remoteWays = [
        Row(testDescription: "Tailscale works", line: anywhere, step: nil) { $0.tailscale = .works },
        Row(testDescription: "a tunnel works", line: anywhere, step: nil) { $0.hasTunnel = true },
        Row(
            testDescription: "the sign-in ends soon",
            line: anywhere,
            detail: "Your Tailscale sign-in ends in 3 days.",
            step: .openAdminConsole
        ) { $0.tailscale = .endsSoon(daysLeft: 3) },
        Row(
            testDescription: "the sign-in ends tomorrow",
            line: anywhere,
            detail: "Your Tailscale sign-in ends in 1 day.",
            step: .openAdminConsole
        ) { $0.tailscale = .endsSoon(daysLeft: 1) },
        Row(
            testDescription: "the sign-in ended",
            line: onlyHere,
            detail: "Your Tailscale sign-in ended.",
            step: .renewTailscale
        ) { $0.tailscale = .ended },
        Row(
            testDescription: "the sign-in ended, and a tunnel works",
            line: anywhere,
            detail: "It uses only Cloudflare. Your Tailscale sign-in ended.",
            step: .renewTailscale
        ) {
            $0.tailscale = .ended
            $0.hasTunnel = true
        },
        Row(
            testDescription: "Tailscale does not answer",
            line: onlyHere,
            detail: "Tailscale does not answer. Check the internet connection.",
            step: .retryTailscale
        ) { $0.tailscale = .noAnswer },
        Row(
            testDescription: "Tailscale stopped",
            line: onlyHere,
            detail: "Tailscale stopped on this Mac.",
            step: .retryTailscale
        ) { $0.tailscale = .stopped },
        Row(
            testDescription: "the sign-in is not readable",
            line: onlyHere,
            detail: "Vetro cannot read its Tailscale sign-in.",
            step: .signInToTailscaleAgain
        ) { $0.tailscale = .unreadable },
        Row(
            testDescription: "a lost way comes before View-Only",
            line: onlyHere,
            detail: "Your Tailscale sign-in ended.",
            step: .renewTailscale
        ) {
            $0.tailscale = .ended
            $0.isViewOnly = true
        },
        Row(
            testDescription: "the owner of the network must allow this Mac",
            line: onlyHere,
            detail: "The owner of your Tailscale network must allow this Mac.",
            step: .openAdminConsole
        ) { $0.tailscale = .waitsForTheOwner }
    ]

    @Test("Each state gives one short line and at most one step [control:host-status-line]", arguments: rows)
    func eachStateGivesOneLine(row: Row) {
        let status = HostConnectStatus(row.input)

        #expect(status.line == row.line)
        #expect(status.detail == row.detail)
        #expect(status.step == row.step)
        #expect(status.line.count <= 60)
        #expect((status.tone == .blocked) == row.line.hasPrefix("A phone cannot connect"))
    }

    @Test("Remote Access shows no step of the status line two times [control:host-status-once]")
    func remoteAccessHasEachStepOneTime() {
        let steps = Self.remoteWays.compactMap(\.step) + [HostConnectStep.openLocalNetwork, .startSharing]
        #expect(HostSettingsPane.remoteAccess.connectSteps.isSuperset(of: steps))
    }

    @MainActor
    @Test("Only a stored sign-in changes the line, and an ending one marks the icon [control:host-status-remote]")
    func lostSignInIsNotGreen() throws {
        let settings = makePrivateHostTailnetSettings()
        let host = makeRemoteSetupHost(
            hostTailnet: nil,
            tailnetSettings: settings,
            sharingSettings: .inMemory(wish: .on)
        ).listeningForScreens()
        host.sharing.devices = .loaded(count: 1)
        host.remoteSetup.nodeState = .signedOut(.keyExpired)
        #expect(host.connectStatus(needsLoginItemApproval: false).tone == .ready)

        settings.setHasStoredSignIn(true)
        let lost = host.connectStatus(needsLoginItemApproval: false)
        #expect(lost.step == .renewTailscale)
        #expect(host.needsOwnerInTheMenuBar)
        host.remoteSetup.nodeState = try .running(makeTailnetSelf(keyExpiry: Date().addingTimeInterval(3 * 86400)))
        host.tailscaleRoute = try .tailnet(TailnetRoute(magicDNSName: "studio-vetro.tail1a2b3.ts.net"))
        #expect(host.connectStatus(needsLoginItemApproval: false).step == .openAdminConsole)
    }
}
