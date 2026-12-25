import Testing
import TransportCore
@testable import VetroClient

@Suite("Tailnet Join Flow Mapping")
struct TailnetJoinFlowMappingTests {
    struct CardLine: Equatable, CustomTestStringConvertible {
        let line: String
        let tone: TailnetJoinTone
        let action: TailnetJoinAction?

        var testDescription: String {
            line
        }
    }

    @Test(
        "A pending tailnet pairing waits for Ready, pairs before the ticket expires, and asks for a new scan after",
        arguments: [
            (TailnetReach.findingRoute, Int64(1999), PendingTailnetPairingStep.waitForReach(.findingRoute)),
            (.ready, 1999, .pair),
            (.ready, 2000, .rescan)
        ]
    )
    func pendingPairingStep(reach: TailnetReach, nowUnixSeconds: Int64, expected: PendingTailnetPairingStep) {
        #expect(PendingTailnetPairingStep.next(
            reach: reach,
            nowUnixSeconds: nowUnixSeconds,
            expiresAtUnixSeconds: 2000
        ) == expected)
    }

    @Test(
        "A progress line that stalls 15 s names the reason and offers Retry, and a tailnet Session shows no card",
        arguments: [
            (
                TailnetReach.findingRoute,
                false,
                CardLine?.some(CardLine(line: "Finding a route", tone: .progress, action: nil))
            ),
            (
                .findingRoute,
                true,
                CardLine(
                    line: "Studio Mac did not answer through Tailscale. Make sure that Vetro runs on it.",
                    tone: .blocked,
                    action: .retry
                )
            ),
            (
                .contactingTailscale,
                true,
                CardLine(line: "Tailscale did not answer. Check the network.", tone: .blocked, action: .retry)
            ),
            (.connected, false, nil)
        ]
    )
    func joinCardStall(reach: TailnetReach, isStalled: Bool, expected: CardLine?) {
        let card = TailnetJoinCard(reach: reach, hostName: "Studio Mac", isStalled: isStalled)
        #expect(card.map { CardLine(line: String(localized: $0.line), tone: $0.tone, action: $0.action) } == expected)
    }
}
