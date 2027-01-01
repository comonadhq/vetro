import AppKit
import SwiftUI

@MainActor
final class SharingBadgeWindowController {
    private var panel: NSPanel?

    func update(visible: Bool, isViewOnly: Bool, hasPhoneMicrophone: Bool) {
        guard visible else {
            panel?.orderOut(nil)
            return
        }
        let contentView = SharingBadgePillView(isViewOnly: isViewOnly, hasPhoneMicrophone: hasPhoneMicrophone)
        if let existing = panel {
            existing.contentView = NSHostingView(rootView: contentView)
            existing.orderFrontRegardless()
            return
        }
        let badgePanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 34),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        badgePanel.level = .statusBar
        badgePanel.isOpaque = false
        badgePanel.backgroundColor = .clear
        badgePanel.hasShadow = true
        badgePanel.ignoresMouseEvents = true
        badgePanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        badgePanel.contentView = NSHostingView(rootView: contentView)
        if let screenFrame = NSScreen.main?.visibleFrame {
            let xPos = screenFrame.midX - 110
            let yPos = screenFrame.maxY - 46
            badgePanel.setFrameOrigin(NSPoint(x: xPos, y: yPos))
        }
        badgePanel.orderFrontRegardless()
        panel = badgePanel
    }
}

struct SharingBadgePillView: View {
    static let mark = KitRGB(hex: 0x8AAEFF)

    let isViewOnly: Bool
    let hasPhoneMicrophone: Bool

    var body: some View {
        HStack(spacing: 6) {
            if isViewOnly {
                Image(systemName: "eye.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Self.mark.color)
                    .accessibilityHidden(true)
            } else {
                Circle().fill(Self.mark.color).frame(width: 8, height: 8)
            }
            Text(isViewOnly ? "Vetro Sharing (View-Only)" : "Vetro Sharing Active")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
            if hasPhoneMicrophone {
                Image(systemName: "mic.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .accessibilityLabel("Phone Microphone")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(KitPalette.standard.canvas.dark.color, in: .capsule)
    }
}
