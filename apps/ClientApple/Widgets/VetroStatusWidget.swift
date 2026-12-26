import AppIntents
import SwiftUI
import WidgetKit

struct VetroStatusWidgetConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Computer Status"
    static let description = IntentDescription("Choose the computer that this widget shows.")

    @Parameter(title: "Computer")
    var host: WidgetHostEntity?
}

struct VetroStatusTimelineEntry: TimelineEntry {
    let date: Date
    let state: WidgetMacState
}

struct VetroStatusTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> VetroStatusTimelineEntry {
        VetroStatusTimelineEntry(date: Date(), state: .status(WidgetMacSample.status(reading: nil, at: Date())))
    }

    func snapshot(
        for configuration: VetroStatusWidgetConfiguration,
        in context: Context
    ) async -> VetroStatusTimelineEntry {
        let now = Date()
        if context.isPreview {
            let status = WidgetMacSample.status(reading: WidgetMacSample.reading(at: now), at: now)
            return VetroStatusTimelineEntry(date: now, state: .status(status))
        }
        return entries(for: configuration, now: now).first ?? placeholder(in: context)
    }

    func timeline(
        for configuration: VetroStatusWidgetConfiguration,
        in _: Context
    ) async -> Timeline<VetroStatusTimelineEntry> {
        Timeline(entries: entries(for: configuration, now: Date()), policy: .never)
    }

    private func entries(for configuration: VetroStatusWidgetConfiguration, now: Date) -> [VetroStatusTimelineEntry] {
        WidgetMacTimeline.entries(
            payload: WidgetSnapshotStore().loadRecovering(),
            selectedID: configuration.host?.id,
            record: WidgetMacStatusStore().record,
            now: now
        ).map { VetroStatusTimelineEntry(date: $0.date, state: $0.state) }
    }
}

enum WidgetMacSample {
    static func reading(at date: Date) -> WidgetMacReading {
        WidgetMacReading(
            processorPermille: 120,
            memoryAvailableBytes: 6_549_825_126,
            diskAvailableBytes: 212_000_000_000,
            diskTotalBytes: 994_000_000_000,
            batteryPercent: 80,
            isCharging: false,
            readAtUnixSeconds: Int64(date.timeIntervalSince1970)
        )
    }

    static func status(reading: WidgetMacReading?, at _: Date) -> WidgetMacStatus {
        WidgetMacStatus(hostID: UUID(), kind: nil, reading: reading, isOld: false, note: .none)
    }
}

struct VetroStatusWidget: Widget {
    static let kind = "uk.co.comonad.vetro.widget.status"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: Self.kind,
            intent: VetroStatusWidgetConfiguration.self,
            provider: VetroStatusTimelineProvider()
        ) { entry in
            MacStatusView(state: entry.state, date: entry.date)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Computer Status")
        .description("Shows the free disk space and memory of a computer.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}
