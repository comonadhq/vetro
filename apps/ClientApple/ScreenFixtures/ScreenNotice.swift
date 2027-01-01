#if DEBUG
    import SwiftUI
    import UIKit

    private let noticePrefix = "uk.co.comonad.vetro.ui-test-screen."
    private let noticeArrived = Notification.Name("vetro.uiTest.screen")

    /// An interface test posts the name of a screen, and the app that runs shows it with no second launch.
    struct ScreenNotice: ViewModifier {
        private static let isStill = ProcessInfo.processInfo.arguments.contains("--vetro-ui-test-still")

        private static let started: Void = {
            if isStill {
                UIView.setAnimationsEnabled(false)
            }
            for screen in ClientScreen.allCases {
                CFNotificationCenterAddObserver(
                    CFNotificationCenterGetDarwinNotifyCenter(),
                    nil,
                    { _, _, name, _, _ in
                        guard let name = name?.rawValue as String? else {
                            return
                        }
                        NotificationCenter.default.post(
                            name: noticeArrived,
                            object: String(name.dropFirst(noticePrefix.count))
                        )
                    },
                    (noticePrefix + screen.rawValue) as CFString,
                    nil,
                    .deliverImmediately
                )
            }
        }()

        let show: (ClientScreen) -> Void

        static func start() {
            _ = started
        }

        func body(content: Content) -> some View {
            content
                .transaction { [isStill = Self.isStill] transaction in
                    if isStill {
                        transaction.animation = nil
                        transaction.disablesAnimations = true
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: noticeArrived)) { notice in
                    if let screen = (notice.object as? String).flatMap(ClientScreen.init(rawValue:)) {
                        show(screen)
                    }
                }
        }
    }
#endif
