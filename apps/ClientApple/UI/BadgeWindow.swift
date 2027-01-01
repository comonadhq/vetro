import UIKit

final class BadgeWindow: UIWindow {
    var badgeFrame = CGRect.zero

    override func point(inside point: CGPoint, with _: UIEvent?) -> Bool {
        badgeFrame.contains(point)
    }
}
