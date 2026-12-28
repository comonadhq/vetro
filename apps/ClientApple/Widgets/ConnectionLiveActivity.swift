import ActivityKit
import SwiftUI
import WidgetKit

struct ConnectionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ConnectionActivity.self) { context in
            let status = ConnectionPresentation(context: context)
            HStack(spacing: 14) {
                status.symbol.font(.title)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "Vetro").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(status.title).font(.headline)
                }
                Spacer(minLength: 0)
                status.elapsed
            }
            .padding()
            .activityBackgroundTint(.black.opacity(0.88))
            .foregroundStyle(.white)
        } dynamicIsland: { context in
            let status = ConnectionPresentation(context: context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack { status.symbol
                        Text(verbatim: "Vetro").bold()
                    }
                }
                DynamicIslandExpandedRegion(.trailing) { status.elapsed }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(status.title).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                status.symbol
            } compactTrailing: {
                if status.showsTime {
                    status.elapsed
                } else {
                    Text(verbatim: "V").font(.caption.bold())
                }
            } minimal: {
                status.symbol
            }
        }
    }
}

private struct ConnectionPresentation {
    let context: ActivityViewContext<ConnectionActivity>

    var showsTime: Bool {
        !context.isStale && (context.state == .connected || context.state == .viewing)
    }

    var title: LocalizedStringResource {
        if context.isStale { return "Open Vetro to check the connection" }
        return switch context.state {
        case .connected: "Connected"
        case .viewing: "View-Only"
        case .paused: "Session paused"
        case .reconnecting: "Reconnecting…"
        case .attention: "A Mac needs your answer."
        }
    }

    var symbol: some View {
        let icon = switch context.state {
        case .connected: "display"
        case .viewing: "eye"
        case .paused: "pause.circle.fill"
        case .reconnecting: "arrow.triangle.2.circlepath"
        case .attention: "bell.badge.fill"
        }
        return Image(systemName: context.isStale ? "questionmark.circle" : icon)
            .foregroundStyle(context.isStale ? Color.yellow : context.state == .attention ? .cyan : .mint)
            .accessibilityLabel(Text(title))
    }

    @ViewBuilder
    var elapsed: some View {
        if showsTime {
            Text(context.attributes.started, style: .timer)
                .font(.caption.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .frame(width: 59)
        }
    }
}
