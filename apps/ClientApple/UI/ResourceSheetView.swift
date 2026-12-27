import CoreProtocol
import Foundation
import SwiftUI

struct ResourceDisplayMetric: Equatable, Identifiable, Sendable {
    let id: String
    let title: LocalizedStringResource
    let value: String
    let spokenValue: String
    let subtitle: LocalizedStringResource?
    let systemImage: String
    let tint: KitTint

    init(
        id: String,
        title: LocalizedStringResource,
        value: String,
        spokenValue: String? = nil,
        subtitle: LocalizedStringResource?,
        systemImage: String,
        tint: KitTint
    ) {
        self.id = id
        self.title = title
        self.value = value
        self.spokenValue = spokenValue ?? value
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tint = tint
    }
}

enum ResourceSheetFormatter {
    static func metrics(
        for snapshot: HostResourceSnapshot,
        locale: Locale = .current
    ) -> [ResourceDisplayMetric] {
        var rows: [ResourceDisplayMetric] = [
            ResourceDisplayMetric(
                id: "cpu",
                title: "CPU Load",
                value: formatCPUPermille(snapshot.cpuUsagePermille, locale: locale),
                subtitle: nil,
                systemImage: "cpu",
                tint: .blue
            ),
            ResourceDisplayMetric(
                id: "memory-used",
                title: "Memory in Use",
                value: formatBytes(snapshot.memoryUsedBytes),
                subtitle: "of \(formatBytes(snapshot.memoryTotalBytes)) total",
                systemImage: "memorychip",
                tint: .purple
            ),
            ResourceDisplayMetric(
                id: "memory-available",
                title: "Memory Available",
                value: formatBytes(snapshot.memoryAvailableBytes),
                subtitle: "Apps can use this now.",
                systemImage: "memorychip.fill",
                tint: .green
            ),
            ResourceDisplayMetric(
                id: "disk-free",
                title: "Free Disk Space",
                value: ClientCareCopy.formatBytes(snapshot.diskAvailableBytes),
                subtitle: "of \(ClientCareCopy.formatBytes(snapshot.diskTotalBytes)) total",
                systemImage: "internaldrive",
                tint: .orange
            ),
            ResourceDisplayMetric(
                id: "uptime",
                title: "Time Since Restart",
                value: formatUptime(seconds: snapshot.uptimeSeconds, locale: locale),
                spokenValue: formatSpokenUptime(seconds: snapshot.uptimeSeconds),
                subtitle: nil,
                systemImage: "clock",
                tint: .gray
            )
        ]
        if let battery = snapshot.battery {
            rows.append(ResourceDisplayMetric(
                id: "battery",
                title: "Battery",
                value: WidgetMacNumbers.percent(Int(battery.percent), locale: locale),
                subtitle: battery.isCharging ? "Charging" : nil,
                systemImage: WidgetMacNumbers.batterySymbol(battery.percent, isCharging: battery.isCharging),
                tint: battery.percent <= 20 ? .red : .green
            ))
        }
        return rows
    }

    static func formatCPUPermille(_ permille: UInt16, locale: Locale = .current) -> String {
        (Double(min(1000, permille)) / 1000)
            .formatted(.percent.precision(.fractionLength(1)).locale(locale))
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB, .useTB]
        formatter.countStyle = .binary
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: Int64(min(bytes, UInt64(Int64.max))))
    }

    static func formatUptime(seconds: UInt64, locale: Locale = .current) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = switch seconds {
        case 86400...: [.days, .hours, .minutes]
        case 3600...: [.hours, .minutes]
        default: [.minutes]
        }
        return Duration.seconds(max(60, seconds)).formatted(
            .units(
                allowed: units,
                width: .narrow,
                zeroValueUnits: .show(length: 1),
                fractionalPart: .hide(rounded: .down)
            ).locale(locale)
        )
    }

    static func formatSpokenUptime(seconds: UInt64) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = seconds >= 86400
            ? [.day, .hour, .minute]
            : (seconds >= 3600 ? [.hour, .minute] : [.minute])
        formatter.maximumUnitCount = 3
        let interval = TimeInterval(max(60, seconds))
        return formatter.string(from: interval) ?? formatUptime(seconds: seconds)
    }
}

struct ResourceSheetView: View {
    let store: WorkspaceStore
    let hostName: String
    let onDismiss: () -> Void

    var body: some View {
        KitSheet(
            title: "Mac Resources",
            verbatimSubtitle: hostName,
            onClose: onDismiss
        ) {
            KitScrollPage {
                if let snapshot = store.latestResourceSnapshot {
                    KitSection(
                        header: "Right Now",
                        footer: "Updates every 2 seconds."
                    ) {
                        ForEach(ResourceSheetFormatter.metrics(for: snapshot)) { metric in
                            KitRow(
                                glyph: KitRowGlyph(systemImage: metric.systemImage, tint: metric.tint),
                                title: metric.title,
                                subtitle: metric.subtitle
                            ) {
                                Text(verbatim: metric.value)
                                    .font(.body.monospacedDigit())
                                    .foregroundStyle(KitPalette.standard.textPrimary.color)
                                    .accessibilityLabel(Text(verbatim: metric.spokenValue))
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("macResources.row.\(metric.id)")
                        }
                    }
                } else {
                    KitSection(header: "Right Now") {
                        KitRow(
                            glyph: KitRowGlyph(systemImage: "gauge.with.dots.needle.33percent", tint: .blue),
                            title: "Reading Mac Load",
                            subtitle: "Waiting for the next values from the Mac."
                        ) {
                            ProgressView()
                        }
                        .accessibilityIdentifier("macResources.loading")
                    }
                }
                OpenAppsSection(store: store)
            }
        }
    }
}
