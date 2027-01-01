import SwiftUI

private let palette = KitPalette.standard

struct DesktopToolReview: View {
    let mac: HostSessionController
    let preview: DesktopToolPreview

    var body: some View {
        switch preview {
        case let .windowConsent(filter):
            Label("Read text and controls together?", systemImage: "macwindow").kitType(.question)
            if !filter.isEmpty { Text(verbatim: "Filter · " + filter) }
            Text("Review up to 40 visible rows in reading order. Vetro skips the contents of editable fields.")
            proceed("Preview Rows")
        case let .window(items):
            Label("Text and controls", systemImage: "list.bullet.rectangle").kitType(.question)
            if items.isEmpty { Text("No matching rows.") }
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                Label { Text(verbatim: item.name) } icon: {
                    Image(systemName: item.control?.symbol ?? "text.alignleft")
                }
            }
            Text("Control references expire in 30 seconds.").foregroundStyle(palette.textSecondary.color)
            warning
            proceed(items.count == 1 ? "Share 1 Row" : "Share \(items.count) Rows")
        case let .textConsent(filter):
            Label("Read visible text?", systemImage: "text.viewfinder").kitType(.question)
            if !filter.isEmpty { Text(verbatim: "Filter · " + filter) }
            Text("Vetro skips editable fields. You can check the matching rows before sharing them.")
            proceed("Preview Text")
        case .imageConsent:
            Label("Capture this window?", systemImage: "macwindow").kitType(.question)
            Text("A window image may contain private information. Only you see it until you choose Share Image.")
            proceed("Preview Window Image")
        case let .image(data):
            if let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 240)
                    .accessibilityLabel("The window image that would be shared")
                warning
                proceed("Share Image")
            } else {
                Text("Couldn’t preview this image. Stop and try again.")
            }
        case let .lines(title, lines):
            Label(title, systemImage: "text.alignleft").kitType(.question)
            if lines.isEmpty { Text("No matching rows.") }
            ForEach(lines.indices, id: \.self) { i in
                Text(verbatim: lines[i]).textSelection(.enabled)
                Divider()
            }
            warning
            proceed("Share \(lines.count) Rows")
        case let .canvas(name, frame):
            DesktopStepCard(
                symbol: "scribble",
                title: name,
                detail: "Drawing area · \(Int(frame.width)) × \(Int(frame.height))"
            )
            Text("Share a reference for 30 seconds. You review the stroke separately.")
            proceed("Share Drawing Area")
        case let .stroke(frame, points):
            Label("Draw one stroke?", systemImage: "pencil.tip").kitType(.question)
            GeometryReader { box in
                Path { path in
                    for (index, point) in points.enumerated() {
                        let x = (point.x - frame.minX) * box.size.width / frame.width
                        let y = (point.y - frame.minY) * box.size.height / frame.height
                        if index == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(palette.textAction.color, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                .background(palette.badge.color, in: .rect(cornerRadius: KitRadius.inner))
            }
            .aspectRatio(frame.width / frame.height, contentMode: .fit)
            .frame(maxWidth: 420, maxHeight: 180)
            .accessibilityLabel("Stroke with \(points.count) sampled positions")
            Text("Check the active drawing tool. Move this panel away from the canvas before drawing.")
            proceed("Draw Stroke")
        }
    }

    private var warning: some View {
        Label("The connected tool can send this information to another service.", systemImage: "hand.raised")
            .font(.callout.weight(.medium))
    }

    private func proceed(_ title: String) -> some View {
        Button(title) { Task { await mac.ask.services.link.reviewExtra(on: mac) } }.buttonStyle(.kit(.consent))
    }
}
