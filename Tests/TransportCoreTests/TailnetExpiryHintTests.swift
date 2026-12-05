import Foundation
import Testing
import TransportCore

@Suite("Tailnet Expiry Hint")
struct TailnetExpiryHintTests {
    @Test(
        "The hint shows from 14 days before the key expires, not at 15, and never for no expiry or a past expiry",
        arguments: [
            (14 * 86400, 14),
            (15 * 86400, nil),
            (3600, 1),
            (0, nil),
            (nil, nil)
        ] as [(TimeInterval?, Int?)]
    )
    func hintShowsFromFourteenDaysBeforeExpiry(secondsToExpiry: TimeInterval?, daysLeft: Int?) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let hint = TailnetExpiryHint(keyExpiry: secondsToExpiry.map { now.addingTimeInterval($0) }, now: now)

        #expect(hint?.daysLeft == daysLeft)
    }
}
