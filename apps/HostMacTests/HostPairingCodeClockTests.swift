import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("The pairing code of the Mac when its clock goes back")
@MainActor
struct HostPairingCodeClockTests {
    @Test("A code whose life ended gets a new one, also when the clock went back [control:host-code-clock-step]")
    func endedCodeGetsANewOne() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil, clock: { 1_800_000_000 })
        try await controller.startHosting(port: 0)
        let endedOffer = try await ended(controller.beginPairing(mode: .manualDetails))
        controller.activePairingOffer = endedOffer

        let renewal = Task { try await controller.keepPairingOfferFresh() }
        try await waitUntilMain { hasReplacedPairingOffer(endedOffer, on: controller) }
        renewal.cancel()
        try await renewal.value

        #expect(controller.activePairingOffer?.mode == .manualDetails)
        await controller.stopHosting()
    }

    @Test("A clock that goes forward past the life of a code brings a new one [control:host-code-clock-forward]")
    func clockForwardRenewsTheCode() async throws {
        let wallSeconds = Mutex<Int64>(1_800_000_000)
        let controller = makeRemoteSetupHost(hostTailnet: nil, clock: { wallSeconds.withLock { $0 } })
        try await controller.startHosting(port: 0)
        let shown = try await controller.beginPairing(mode: .qrCode)
        let renewal = Task.immediate { @MainActor in try await controller.keepPairingOfferFresh() }

        wallSeconds.withLock { $0 += 120 }
        try await waitUntilMain { hasReplacedPairingOffer(shown, on: controller) }

        renewal.cancel()
        try await renewal.value
        await controller.stopHosting()
    }

    @Test("The countdown shows the shorter of the two clocks")
    func countdownShowsTheShorterTime() {
        let uptime = ContinuousClock.now
        let ticket = PairingTicket(
            preSharedKey: .generate(),
            expiresAtUnixSeconds: 5000,
            deadline: uptime + .milliseconds(29500),
            mode: .qrCode
        )

        #expect(ticket.secondsLeft(nowUnixSeconds: 1000, monotonicNow: uptime) == 30)
        #expect(ticket.secondsLeft(nowUnixSeconds: 4990, monotonicNow: uptime) == 10)
        #expect(ticket.secondsLeft(nowUnixSeconds: 6000, monotonicNow: uptime) == 0)
        #expect(ticket.secondsLeft(nowUnixSeconds: 1000, monotonicNow: uptime + .seconds(30)) == 0)
        #expect(pairingTicketFractionRemaining(secondsLeft: 30) == 0.25)
    }

    private func ended(_ offer: ActivePairingOffer) -> ActivePairingOffer {
        ActivePairingOffer(
            ticket: PairingTicket(
                offerID: offer.ticket.offerID,
                preSharedKey: offer.ticket.preSharedKey,
                expiresAtUnixSeconds: offer.ticket.expiresAtUnixSeconds,
                deadline: .now,
                mode: offer.mode
            ),
            mode: offer.mode,
            qrURI: offer.qrURI,
            advertisedRoutes: offer.advertisedRoutes,
            tailnetAdvert: offer.tailnetAdvert,
            manualHostAddress: offer.manualHostAddress,
            manualPort: offer.manualPort,
            manualPublicKey: offer.manualPublicKey,
            manualPreSharedKey: offer.manualPreSharedKey,
            manualCodeCheck: offer.manualCodeCheck,
            isUsed: offer.isUsed
        )
    }
}
