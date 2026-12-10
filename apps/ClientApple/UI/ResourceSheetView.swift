import CoreProtocol
import Foundation
import SwiftUI

struct ResourceDisplayMetric: Equatable, Identifiable, Sendable {
    let id: String
    let title: LocalizedStringResource
    let value: String
    let subtitle: LocalizedStringResource?
    let systemImage: String
    let tint: KitTint
}

enum ResourceSheetFormatter {
    static func metrics(for snapshot: HostResourceSnapshot) -> [ResourceDisplayMetric] {
        var rows: [ResourceDisplayMetric] = [
            ResourceDisplayMetric(
                id: "cpu",
                title: "CPU Load",
                value: formatCPUPermille(snapshot.cpuUsagePermille),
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
                subtitle: "Free, inactive, speculative, and purgeable",
                systemImage: "memorychip.fill",
                tint: .green
            ),
            ResourceDisplayMetric(
                id: "disk-free",
                title: "Free Disk Space",
                value: formatBytes(snapshot.diskAvailableBytes),
                subtitle: "of \(formatBytes(snapshot.diskTotalBytes)) total",
                systemImage: "internaldrive",
                tint: .orange
            ),
            ResourceDisplayMetric(
                id: "uptime",
                title: "Uptime",
                value: formatUptime(seconds: snapshot.uptimeSeconds),
                subtitle: nil,
                systemImage: "clock",
                tint: .gray
            )
        ]
        if let battery = snapshot.battery {
            rows.append(ResourceDisplayMetric(
                id: "battery",
                title: "Battery",
                value: "\(battery.percent)%",
                subtitle: battery.isCharging ? "Charging" : nil,
                systemImage: battery.isCharging ? "battery.100percent.bolt" : "battery.75percent",
                tint: battery.percent <= 20 ? .red : .green
            ))
        }
        return rows
    }

    static func formatCPUPermille(_ permille: UInt16) -> String {
        let clamped = min(1000, permille)
        let whole = clamped / 10
        let tenths = clamped % 10
        return "\(whole).\(tenths)%"
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB, .useTB]
        formatter.countStyle = .binary
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: Int64(min(bytes, UInt64(Int64.max))))
    }

    static func formatUptime(seconds: UInt64) -> String {
        let days = seconds / 86400
        let hours = (seconds % 86400) / 3600
        let minutes = (seconds % 3600) / 60
        if days > 0 {
            return "\(days)d \(hours)h \(minutes)m"
        }
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(max(1, minutes))m"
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
                        header: "Live System Load",
                        footer: """
                        Updates every 2 seconds while this sheet is open. \
                        Counters only, with no files or process lists.
                        """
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
                            }
                            .accessibilityIdentifier("macResources.row.\(metric.id)")
                        }
                    }
                } else {
                    KitSection(header: "Live System Load") {
                        KitRow(
                            glyph: KitRowGlyph(systemImage: "gauge.with.dots.needle.33percent", tint: .blue),
                            title: "Reading Mac Load",
                            subtitle: "Waiting for the next live resource snapshot."
                        ) {
                            ProgressView()
                        }
                        .accessibilityIdentifier("macResources.loading")
                    }
                }
            }
        }
    }
}
