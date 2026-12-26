#if DEBUG
    import SwiftUI
    import UIKit

    struct UnlabeledSheetButton: UIViewRepresentable {
        func makeUIView(context _: Context) -> UIView {
            Planter()
        }

        func updateUIView(_: UIView, context _: Context) {}

        private final class Planter: UIView {
            private var sheet: UIView? {
                window?.rootViewController?.presentedViewController?.presentationController?.presentedView
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                Task { [weak self] in
                    while self?.window != nil, await (try? Task.sleep(for: .milliseconds(50))) != nil {
                        if let sheet = self?.sheet {
                            self?.plant(in: sheet)
                            return
                        }
                    }
                }
            }

            private func plant(in sheet: UIView) {
                let button = UIButton(frame: CGRect(x: sheet.bounds.width * 0.62, y: 20, width: 44, height: 44))
                button.accessibilityIdentifier = "vetro.uiTest.unlabeledButton"
                sheet.addSubview(button)
            }
        }
    }
#endif
