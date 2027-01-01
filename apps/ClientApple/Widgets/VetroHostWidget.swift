import AppIntents
import SwiftUI
import WidgetKit

struct VetroHostWidgetConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Paired Computer"
    static let description = IntentDescription("Choose the computer that this widget opens.")

    @Parameter(title: "Computer")
    var host: WidgetHostEntity?
}

struct VetroHostTimelineEntry: TimelineEntry {
    let date: Date
    let primaryHost: WidgetHostSnapshot?
    let powerTargetHost: WidgetHostSnapshot?
    let hosts: [WidgetHostSnapshot]
    let isConfiguredHostMissing: Bool

    init(
        date: Date,
        primaryHost: WidgetHostSnapshot?,
        powerTargetHost: WidgetHostSnapshot? = nil,
        hosts: [WidgetHostSnapshot],
        isConfiguredHostMissing: Bool
    ) {
        self.date = date
        self.primaryHost = primaryHost
        self.powerTargetHost = powerTargetHost
        self.hosts = hosts
        self.isConfiguredHostMissing = isConfiguredHostMissing
    }

    init(spec: WidgetHostTimelineSpec) {
        date = spec.date
        primaryHost = spec.primaryHost
        powerTargetHost = spec.powerTargetHost
        hosts = spec.hosts
        isConfiguredHostMissing = spec.isConfiguredHostMissing
    }
}

struct VetroHostTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> VetroHostTimelineEntry {
        VetroHostTimelineEntry(
            date: Date(),
            primaryHost: WidgetHostSnapshot(
                id: UUID(),
                displayName: "Computer",
                groupID: nil,
                groupName: nil,
                powerState: .unknown,
                lastConnectedAtUnixSeconds: nil,
                updatedAtUnixSeconds: 0
            ),
            hosts: [],
            isConfiguredHostMissing: false
        )
    }

    func snapshot(for configuration: VetroHostWidgetConfiguration, in _: Context) async -> VetroHostTimelineEntry {
        let now = Date()
        let payload = WidgetSnapshotStore().loadRecovering()
        let specs = WidgetHostTimelineBuilder.makeEntries(
            payload: payload,
            selectedID: configuration.host?.id,
            now: now
        )
        if let first = specs.first {
            return VetroHostTimelineEntry(spec: first)
        }
        return VetroHostTimelineEntry(date: now, primaryHost: nil, hosts: [], isConfiguredHostMissing: false)
    }

    func timeline(
        for configuration: VetroHostWidgetConfiguration,
        in _: Context
    ) async -> Timeline<VetroHostTimelineEntry> {
        let now = Date()
        let payload = WidgetSnapshotStore().loadRecovering()
        let entries = WidgetHostTimelineBuilder.makeEntries(
            payload: payload,
            selectedID: configuration.host?.id,
            now: now
        ).map(VetroHostTimelineEntry.init(spec:))
        return Timeline(entries: entries, policy: .never)
    }
}

struct VetroHostWidget: Widget {
    static let kind = "uk.co.comonad.vetro.widget.host"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: Self.kind,
            intent: VetroHostWidgetConfiguration.self,
            provider: VetroHostTimelineProvider()
        ) { entry in
            VetroHostWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Paired Computer")
        .description("Opens Vetro with the screen of a computer.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

private struct VetroHostWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: VetroHostTimelineEntry

    var body: some View {
        switch family {
        case .accessoryCircular:
            accessoryCircularView
        case .accessoryRectangular:
            accessoryRectangularView
        case .accessoryInline:
            accessoryInlineView
        case .systemMedium:
            systemMediumView
        default:
            systemSmallView
        }
    }

    private var primaryLaunchURL: URL? {
        entry.primaryHost.map { WidgetLaunchRoute.url(for: .host($0.id)) }
    }

    private func symbol(of host: WidgetHostSnapshot?) -> Image {
        Image(systemName: (host?.kind ?? .desktop).systemImage)
    }

    private var accessoryCircularView: some View {
        ZStack {
            AccessoryWidgetBackground()
            symbol(of: entry.primaryHost)
                .font(.title3.weight(.semibold))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: WidgetPrivacyCopy.lockScreenAccessibilityLabel(for: entry.primaryHost)))
        .widgetURL(primaryLaunchURL)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var accessoryRectangularView: some View {
        HStack(spacing: 8) {
            symbol(of: entry.primaryHost)
                .font(.title3.weight(.semibold))
            Text(verbatim: WidgetPrivacyCopy.lockScreenText(for: entry.primaryHost))
                .font(.headline)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: WidgetPrivacyCopy.lockScreenAccessibilityLabel(for: entry.primaryHost)))
        .widgetURL(primaryLaunchURL)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var accessoryInlineView: some View {
        Label {
            Text(verbatim: WidgetPrivacyCopy.lockScreenText(for: entry.primaryHost))
        } icon: {
            symbol(of: entry.primaryHost)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: WidgetPrivacyCopy.lockScreenAccessibilityLabel(for: entry.primaryHost)))
        .widgetURL(primaryLaunchURL)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var systemSmallView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                symbol(of: entry.primaryHost)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.tint)
                Spacer()
                Text(verbatim: "Vetro")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let host = entry.primaryHost {
                Text(host.displayName)
                    .font(.headline)
                    .lineLimit(1)
                    .privacySensitive()
                if let powerBadge = WidgetPowerStatusCopy.homeScreenBadge(for: host, at: entry.date) {
                    Text(verbatim: powerBadge)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .privacySensitive()
                } else {
                    Text("Connect")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if entry.isConfiguredHostMissing {
                Text("Mac unavailable")
                    .font(.headline)
                Text("Open Vetro to choose a paired Mac")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("No paired Macs")
                    .font(.headline)
                Text("Open Vetro to pair a Mac")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(primaryLaunchURL)
        .containerBackground(.background, for: .widget)
    }

    private var systemMediumView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label {
                    Text(verbatim: "Vetro")
                } icon: {
                    symbol(of: entry.primaryHost)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let powerTarget = entry.powerTargetHost {
                    Text(powerTarget.displayName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .privacySensitive()
                    powerActionButtons(for: powerTarget)
                }
            }
            if entry.isConfiguredHostMissing {
                Spacer(minLength: 0)
                Text("Mac unavailable")
                    .font(.headline)
                Text("Open Vetro to choose a paired Mac")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else if entry.hosts.isEmpty {
                Spacer(minLength: 0)
                Text("No paired Macs")
                    .font(.headline)
                Text("Open Vetro to pair a Mac")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(entry.hosts) { host in
                        Link(destination: WidgetLaunchRoute.url(for: .host(host.id))) {
                            HStack(spacing: 6) {
                                symbol(of: host)
                                    .font(.caption.weight(.semibold))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(host.displayName)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                        .privacySensitive()
                                    if let badge = WidgetPowerStatusCopy.homeScreenBadge(for: host, at: entry.date) {
                                        Text(verbatim: badge)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.7)
                                            .privacySensitive()
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(.background, for: .widget)
    }

    private func powerActionButtons(for host: WidgetHostSnapshot) -> some View {
        let entity = WidgetHostEntity(snapshot: host)
        return HStack(spacing: 6) {
            Button(intent: RunHostPowerControlIntent(host: entity, action: .lock)) {
                Label("Lock", systemImage: "lock.fill")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.quaternary, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(WidgetPrivacyCopy.controlCenterPowerAccessibilityLabel(for: .lock)))

            Button(intent: RunHostPowerControlIntent(host: entity, action: .sleep)) {
                Label("Sleep", systemImage: "moon.fill")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.quaternary, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(WidgetPrivacyCopy.controlCenterPowerAccessibilityLabel(for: .sleep)))
        }
    }
}
