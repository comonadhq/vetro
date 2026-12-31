import AppKit
import SwiftUI

private let palette = KitPalette.standard

struct SetupPanesDrawing: View {
    let step: HostSetupStep

    var body: some View {
        ZStack {
            VetroMarkShape(pane: .base)
                .fill(palette.textPrimary.color)
            VetroMarkShape(pane: .lid)
                .fill(step == .showScreen ? palette.divider.color : KitTint.blue.color)
                .offset(x: step == .showScreen ? 12 : 0)
        }
        .frame(width: 150, height: 106)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityHidden(true)
    }
}

struct SetupMoveDrawing: View {
    var body: some View {
        HStack(spacing: 26) {
            icon(NSApplication.shared.applicationIconImage)
            Image(systemName: "arrow.right")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(KitTint.blue.color)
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
                    .fill(KitTint.blue.color)
                    .frame(width: 38, height: 22)
                    .overlay(alignment: .trailing) {
                        Circle().fill(.white).padding(2)
                    }
            case .addButton:
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(palette.textPrimary.color)
                    .frame(width: 34, height: 24)
                    .background(palette.control.color, in: .rect(cornerRadius: 7, style: .continuous))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(palette.card.color, in: .rect(cornerRadius: 10, style: .continuous))
        .frame(maxWidth: 360)
        .accessibilityHidden(true)
    }
}

struct SetupWayDrawing: View {
    enum Way {
        case wifi
        case tailscale
    }

    let way: Way
    let isReady: Bool
    var height: CGFloat = 78

    private static let box = CGSize(width: 220, height: 74)

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / Self.box.width, size.height / Self.box.height)
            context.translateBy(
                x: (size.width - Self.box.width * scale) / 2,
                y: (size.height - Self.box.height * scale) / 2
            )
            context.scaleBy(x: scale, y: scale)
            context.stroke(house, with: .color(palette.textSecondary.color.opacity(0.45)), style: Self.outline)
            drawMac(in: context)
            drawPhone(in: context)
            drawRod(in: context)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .accessibilityHidden(true)
    }

    private static let outline = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)

    private var phoneX: CGFloat {
        way == .wifi ? 154 : 184
    }

    private var house: Path {
        let right: CGFloat = way == .wifi ? 206 : 112
        return Path { path in
            path.move(to: CGPoint(x: 14, y: 66))
            path.addLine(to: CGPoint(x: 14, y: 30))
            path.addLine(to: CGPoint(x: (14 + right) / 2, y: way == .wifi ? 6 : 14))
            path.addLine(to: CGPoint(x: right, y: 30))
            path.addLine(to: CGPoint(x: right, y: 66))
        }
    }

    private func drawMac(in context: GraphicsContext) {
        let screen = CGRect(x: 38, y: 34, width: 50, height: 32)
        context.fill(Path(roundedRect: screen, cornerRadius: 4), with: .color(palette.textPrimary.color))
        context.fill(
            Path(roundedRect: screen.insetBy(dx: 4, dy: 4), cornerRadius: 2),
            with: .color(palette.card.color.opacity(0.3))
        )
    }

    private func drawPhone(in context: GraphicsContext) {
        let phone = Path(roundedRect: CGRect(x: phoneX, y: 30, width: 20, height: 36), cornerRadius: 5)
        context.fill(phone, with: .color(palette.card.color))
        context.stroke(phone, with: .color(rod), lineWidth: 1.5)
    }

    private func drawRod(in context: GraphicsContext) {
        var line = Path()
        line.move(to: CGPoint(x: 93, y: 50))
        line.addLine(to: CGPoint(x: phoneX - 5, y: 50))
        let style = StrokeStyle(lineWidth: 3, lineCap: .round, dash: isReady ? [] : [2, 7])
        context.stroke(line, with: .color(rod), style: style)
        if isReady {
            let middle = CGPoint(x: (93 + phoneX - 5) / 2, y: 50)
            let light = CGRect(x: middle.x - 5, y: middle.y - 5, width: 10, height: 10)
            context.fill(Path(ellipseIn: light), with: .color(rod))
        }
    }

    private var rod: Color {
        isReady ? KitTone.cobalt.color : palette.textSecondary.color
    }
}
