import Foundation
@testable import VetroHost

extension HostWaits {
    static let short = HostWaits(
        textFocusRead: .milliseconds(5),
        silentAppReads: [.milliseconds(5), .milliseconds(50), .seconds(1)],
        inputBlockLook: .milliseconds(10),
        openFieldLook: .milliseconds(5),
        phoneLook: .milliseconds(5),
        pairingCodeLook: .milliseconds(5),
        askLook: .milliseconds(5),
        quitLook: .milliseconds(5),
        displayLook: .milliseconds(5),
        windowReturnPause: .milliseconds(20)
    )

    func with(_ change: (inout Self) -> Void) -> Self {
        var next = self
        change(&next)
        return next
    }
}
