import AppKit
import SwiftUI

private let palette = KitPalette.standard

struct SetupMoveDrawing: View {
    var body: some View {
        HStack(spacing: 26) {
            icon(NSApplication.shared.applicationIconImage)
            Image(systemName: "arrow.right")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(KitTone.cobalt.color)
            icon(NSWorkspace.shared.icon(forFile: URL.applicationDirectory.path))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .accessibilityHidden(true)
    }

    private func icon(_ image: NSImage) -> some View {
        Image(nsImage: image)
            .resizable()
            .frame(width: 96, height: 96)
    }
}

struct SetupListDrawing: View {
    enum Control {
        case appSwitch
        case addButton
    }

    let control: Control

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 28, height: 28)
            Text("Vetro for Mac")
                .foregroundStyle(palette.textPrimary.color)
            Spacer()
            switch control {
            case .appSwitch:
                Capsule()
                    .fill(KitTone.cobalt.color)
                    .frame(width: 38, height: 22)
                    .overlay(alignment: .trailing) {
                        Circle().fill(.white).padding(2)
                    }
            case .addButton:
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(palette.textPrimary.color)
                    .frame(width: 34, height: 24)
                    .background(palette.badge.color, in: .rect(cornerRadius: KitRadius.inner, style: .continuous))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(palette.card.color, in: .rect(cornerRadius: KitRadius.outer, style: .continuous))
        .frame(maxWidth: 360)
        .accessibilityHidden(true)
    }
}
