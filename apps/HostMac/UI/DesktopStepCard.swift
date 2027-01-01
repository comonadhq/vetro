import AskEngine
import SwiftUI

private let palette = KitPalette.standard

struct DesktopStepCard: View {
    let symbol: String
    let title: String
    let detail: String
    var appPath: String?
    var tone = palette.textAction

    var body: some View {
        HStack(spacing: 12) {
            if let appPath {
                Image(nsImage: NSWorkspace.shared.icon(forFile: appPath))
                    .resizable().frame(width: 44, height: 44).accessibilityHidden(true)
            } else {
                Image(systemName: symbol)
                    .font(.title2.weight(.medium))
                    .foregroundStyle(tone.color)
                    .frame(width: 38, height: 38)
                    .background(tone.color.opacity(0.1), in: .rect(cornerRadius: KitRadius.inner))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).kitType(.question).textSelection(.enabled)
                if !detail.isEmpty {
                    Text(verbatim: detail).font(.callout).foregroundStyle(palette.textSecondary.color)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .background(palette.badge.color.opacity(0.55), in: .rect(cornerRadius: KitRadius.outer))
        .accessibilityElement(children: .combine)
    }
}

struct DesktopPlanProgress: View {
    let number: Int
    let total: Int

    var body: some View {
        HStack(spacing: 12) {
            Text("Step \(number) of \(total)").font(.callout.weight(.medium)).monospacedDigit()
            HStack(spacing: 4) {
                ForEach(1 ... total, id: \.self) { index in
                    Capsule().fill(index <= number ? KitTint.blue.color : palette.textSecondary.color.opacity(0.2))
                        .frame(height: 4)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

extension ScreenControl {
    var symbol: String {
        switch kind {
        case .button: "hand.tap"
        case .field: "character.cursor.ibeam"
        case .menu: "menubar.rectangle"
        case .tab: "rectangle.on.rectangle"
        case .link: "link"
        case .onOffSwitch: "switch.2"
        }
    }
}

struct ControlPlace: Equatable {
    let horizontal: CGFloat
    let vertical: CGFloat
    let display: Int?

    init?(target: CGRect, screens: [CGRect]) {
        guard let main = screens.first else { return nil }
        let point = CGPoint(x: target.midX, y: main.maxY - target.midY)
        guard let index = screens.firstIndex(where: { screen in
            screen.width > 0 && screen.height > 0 && point.x >= screen.minX && point.x < screen.maxX
                && point.y > screen.minY && point.y <= screen.maxY
        }) else { return nil }
        let screen = screens[index]
        horizontal = (point.x - screen.minX) / screen.width
        vertical = (screen.maxY - point.y) / screen.height
        display = screens.count > 1 ? index + 1 : nil
    }

    private var area: String {
        let places = [
            "Top left", "Top", "Top right", "Left", "Middle", "Right", "Bottom left", "Bottom", "Bottom right"
        ]
        let column = min(Int(horizontal * 3), 2)
        let row = min(Int(vertical * 3), 2)
        return places[3 * row + column]
    }

    var label: String {
        display.map { "\(area) · Display \($0)" } ?? area
    }

    var description: String {
        let screen = display.map { "display \($0)" } ?? "the display"
        return "at the \(area.lowercased()) of \(screen)"
    }
}

struct ControlPlaceMap: View {
    let place: ControlPlace

    var body: some View {
        RoundedRectangle(cornerRadius: KitRadius.small)
            .strokeBorder(palette.textSecondary.color.opacity(0.55), lineWidth: 1)
            .frame(width: 36, height: 24)
            .overlay(alignment: .topLeading) {
                Circle().fill(palette.textAction.color).frame(width: 6, height: 6)
                    .offset(x: 3 + 24 * place.horizontal, y: 3 + 12 * place.vertical)
            }
            .accessibilityHidden(true)
    }
}

struct DesktopTargetTitle: View {
    let desktop: DesktopAsk
    let frontName: String?

    var body: some View {
        let name = desktop.appName ?? frontName ?? "Ask Vetro"
        HStack(spacing: 6) {
            Text(verbatim: desktop.filing == nil ? name : "Organize Files")
                .kitType(.question).layoutPriority(1)
            if let title = desktop.request?.look?.windowTitle, title != name {
                Text("·").foregroundStyle(palette.textSecondary.color)
                Text(verbatim: title).foregroundStyle(palette.textSecondary.color).truncationMode(.middle).help(title)
            }
        }
        .lineLimit(1)
    }
}

struct DesktopGuidance: View {
    let mac: HostSessionController
    let desktop: DesktopAsk

    var body: some View {
        if let help = desktop.request?.help {
            VStack(alignment: .leading, spacing: 6) {
                Label("Help from \(desktop.appName ?? "the app")", systemImage: "questionmark.circle")
                    .font(.callout.weight(.medium)).foregroundStyle(palette.textSecondary.color)
                Text(verbatim: help).textSelection(.enabled)
                Button(desktop.readingAnswer ? "Stop Reading" : "Read Aloud") {
                    if desktop.readingAnswer {
                        desktop.stopSpeaking()
                    } else {
                        desktop.speakHelp(on: mac, using: mac.ask.services.preferences.synthesizer())
                    }
                }.buttonStyle(.kit())
            }
        } else if desktop.request?.helpName != nil {
            Text("I found the control. The app didn’t provide a separate description.")
                .foregroundStyle(palette.textSecondary.color)
        } else {
            Text("Vetro only highlighted this control. You can use it in the app.")
        }
    }
}
