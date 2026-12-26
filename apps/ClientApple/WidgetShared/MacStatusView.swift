import AppIntents
import SwiftUI
import WidgetKit

struct MacStatusView: View {
    let state: WidgetMacState
    let date: Date

    @Environment(\.widgetFamily) private var environmentFamily
    var family: WidgetFamily?

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .widgetURL(launchURL)
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .noMac:
            MacStatusMessage(title: "No paired Macs", caption: "Open Vetro to pair a Mac")
        case .chooseMac:
            MacStatusMessage(title: "Edit the widget to choose a Mac.")
        case let .refused(hostID, .hostTooOld):
            VStack(alignment: .leading, spacing: 0) {
                MacStatusMessage(title: "Update Vetro on this Mac")
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                if (family ?? environmentFamily) != .accessoryRectangular {
                    WideRefreshButton(hostID: hostID)
                }
            }
        case .refused:
            MacStatusMessage(title: "Open Vetro")
        case let .status(status):
            switch family ?? environmentFamily {
            case .systemMedium: MediumMacStatus(status: status, date: date)
            case .accessoryRectangular: LockScreenMacStatus(status: status, date: date)
            default: SmallMacStatus(status: status, date: date)
            }
        }
    }

    private var launchURL: URL? {
        switch state {
        case .noMac, .chooseMac: nil
        case let .refused(hostID, _): WidgetLaunchRoute.url(for: .host(hostID))
        case let .status(status): WidgetLaunchRoute.url(for: .host(status.hostID))
        }
    }
}

private struct MacStatusMessage: View {
    let title: LocalizedStringResource
    var caption: LocalizedStringResource?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            if let caption {
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SmallMacStatus: View {
    let status: WidgetMacStatus
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .vertical) {
                ForEach([CGFloat(50), 44, 38, 32, 26], id: \.self) { size in
                    numbers(size: size)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .macStatusReading(status, date: date)
            if status.reading == nil, status.note == .none {
                WideRefreshButton(hostID: status.hostID)
            } else {
                HStack(spacing: 6) {
                    MacStatusNote(status: status, date: date)
                    RefreshButton(status: status, date: date)
                }
            }
        }
    }

    private func numbers(size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            FreeDisk(status: status, size: size, label: "Disk free")
            Spacer(minLength: 2)
            ViewThatFits(in: .horizontal) {
                memory(.subheadline, label: .caption)
                memory(.footnote, label: .caption)
                memory(.footnote, label: .caption2)
                memory(.caption, label: .caption2).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 2)
        }
    }

    private func memory(_ font: Font, label: Font) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            MacValue(status: status, font: font) { WidgetMacNumbers.memory($0.memoryAvailableBytes) }
            Text("Memory free").font(label).foregroundStyle(.secondary)
        }
        .lineLimit(1)
    }
}

private struct MediumMacStatus: View {
    let status: WidgetMacStatus
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .vertical) {
                ForEach([CGFloat(60), 50, 40, 30], id: \.self) { size in
                    numbers(size: size)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .macStatusReading(status, date: date)
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    MacKindSymbol(kind: status.kind).font(.footnote)
                    MacStatusNote(status: status, date: date, isWide: true)
                }
                Link(destination: WidgetLaunchRoute.url(for: .freeUpSpace(status.hostID))) {
                    HStack(spacing: 3) {
                        Text("Clean")
                        Image(systemName: "chevron.forward").imageScale(.small)
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tint)
                    .lineLimit(1)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    .contentShape(.rect)
                    .padding(.vertical, -8)
                }
                .accessibilityLabel("Clean")
                .accessibilityHint("Free Up Space")
                RefreshButton(status: status, date: date)
            }
        }
    }

    private func numbers(size: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 16) {
            FreeDisk(status: status, size: size, label: "Free Disk Space", hasSymbol: false)
            VStack(spacing: 7) {
                MacDetail(status: status, label: "Free Memory") { WidgetMacNumbers.memory($0.memoryAvailableBytes) }
                if let reading = status.reading {
                    if let permille = reading.processorPermille {
                        MacDetail(status: status, label: "CPU Load") { _ in
                            AttributedString(WidgetMacNumbers.processor(permille))
                        }
                    }
                    if let percent = reading.batteryPercent {
                        MacDetail(status: status, label: "Battery", isCharging: reading.isCharging) { _ in
                            AttributedString(WidgetMacNumbers.battery(percent))
                        }
                    }
                }
            }
            .frame(width: 150)
        }
    }
}

private struct LockScreenMacStatus: View {
    let status: WidgetMacStatus
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    LargeDisk(status: status, size: 34)
                    Text("Disk free").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 1) {
                    MacValue(status: status, font: .subheadline) { WidgetMacNumbers.memory($0.memoryAvailableBytes) }
                    Text("Memory free").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                MacKindSymbol(kind: status.kind)
                MacStatusNote(status: status, date: date, isWide: true, font: .caption2, emptyText: "Open Vetro")
            }
            .font(.caption2)
        }
        .lineLimit(1)
        .macStatusReading(status, date: date)
    }
}

private struct FreeDisk: View {
    let status: WidgetMacStatus
    let size: CGFloat
    let label: LocalizedStringResource
    var hasSymbol = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LargeDisk(status: status, size: size)
            ShareLine(share: status.reading?.freeDiskShare, isSolid: status.note == .none)
                .padding(.top, max(8, size * 0.2))
            HStack(spacing: 6) {
                Text(label)
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if hasSymbol {
                    MacKindSymbol(kind: status.kind)
                }
            }
            .font(.footnote)
            .lineLimit(1)
            .padding(.top, 5)
        }
    }
}

private struct LargeDisk: View {
    let status: WidgetMacStatus
    let size: CGFloat

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: size, through: size * 0.55, by: -2)), id: \.self) { size in
                Text(number(size: size))
                    .lineLimit(1)
                    .padding(.leading, -size * 0.03)
                    .padding(.top, -size * 0.25)
                    .padding(.bottom, -size * 0.235)
            }
        }
        .opacity(status.numberOpacity)
        .contentTransition(.numericText())
        .privacySensitive()
    }

    private func number(size: CGFloat) -> AttributedString {
        let weight = status.numberWeight(.bold)
        guard let reading = status.reading else {
            var empty = AttributedString("--")
            empty.font = .system(size: size, weight: weight)
            return empty
        }
        var text = WidgetMacNumbers.disk(reading.diskAvailableBytes)
        text.font = .system(size: max(11, size * 0.34), weight: status.numberWeight(.semibold))
        for run in text.runs where run.measurement == .value {
            text[run.range].font = .system(size: size, weight: weight)
            text[run.range].tracking = -size * 0.02
        }
        return text
    }
}

private struct ShareLine: View {
    let share: Double?
    let isSolid: Bool

    var body: some View {
        Capsule()
            .fill(.fill.secondary)
            .frame(height: 5)
            .overlay(alignment: .leading) {
                if let share {
                    GeometryReader { space in
                        Capsule()
                            .fill(.primary.opacity(isSolid ? 1 : 0))
                            .strokeBorder(.primary, lineWidth: 1)
                            .frame(width: max(5, space.size.width * share))
                    }
                }
            }
            .privacySensitive()
    }
}

private struct MacValue: View {
    let status: WidgetMacStatus
    let font: Font
    let value: (WidgetMacReading) -> AttributedString

    var body: some View {
        Text(status.reading.map(value) ?? AttributedString("--"))
            .font(font.weight(status.numberWeight(.semibold)))
            .opacity(status.numberOpacity)
            .privacySensitive()
    }
}

private struct MacDetail: View {
    let status: WidgetMacStatus
    let label: LocalizedStringResource
    var isCharging = false
    let value: (WidgetMacReading) -> AttributedString

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).font(.footnote).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if isCharging {
                Image(systemName: "bolt.fill").font(.caption2).foregroundStyle(.secondary)
            }
            MacValue(status: status, font: .callout, value: value).layoutPriority(1)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

private struct MacKindSymbol: View {
    let kind: MacDeviceKind?

    var body: some View {
        if let kind {
            Image(systemName: kind.systemImage).foregroundStyle(.secondary)
        }
    }
}

private extension WidgetMacStatus {
    var numberOpacity: Double {
        reading == nil || isOld ? 0.62 : 1
    }

    func numberWeight(_ fresh: Font.Weight) -> Font.Weight {
        if isOld {
            .light
        } else {
            reading == nil || note == .noAnswer ? .regular : fresh
        }
    }
}

private struct RefreshButton: View {
    let status: WidgetMacStatus
    let date: Date

    @Environment(\.redactionReasons) private var redactionReasons

    var body: some View {
        Button(intent: RefreshHostStatusIntent(hostID: status.hostID)) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(.fill.secondary, in: .circle)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(-8)
        .accessibilityLabel("Refresh")
        .accessibilityValue(redactionReasons.contains(.privacy) ? "" : MacStatusSpeech.note(of: status, at: date))
    }
}

private struct WideRefreshButton: View {
    let hostID: UUID

    var body: some View {
        Button(intent: RefreshHostStatusIntent(hostID: hostID)) {
            Label("Refresh", systemImage: "arrow.clockwise")
                .labelStyle(.titleAndIcon)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(.fill.secondary, in: .capsule)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.vertical, -7)
    }
}

private struct MacStatusNote: View {
    let status: WidgetMacStatus
    let date: Date
    var isWide = false
    var font = Font.caption
    var emptyText: LocalizedStringResource = "Refresh"

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if isWide {
                HStack(alignment: .firstTextBaseline, spacing: 6) { parts }
            }
            VStack(alignment: .leading, spacing: 0) { parts }
        }
        .fixedSize(horizontal: false, vertical: true)
        .font(font)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .invalidatableContent()
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var parts: some View {
        switch status.note {
        case .none: EmptyView()
        case .oldNumbers: Text("Old Numbers").fontWeight(.semibold)
        case .noAnswer: Text("No Answer").fontWeight(.semibold)
        }
        if let reading = status.reading {
            let time = WidgetMacNumbers.time(of: reading, at: date)
            Group {
                if status.note == .none {
                    Text("Updated \(time)").lineLimit(2)
                } else {
                    ViewThatFits(in: .horizontal) {
                        Text("Updated \(time)")
                        Text(verbatim: time)
                    }
                }
            }
            .foregroundStyle(.secondary)
            .privacySensitive()
        } else if status.note == .none {
            Text(emptyText).foregroundStyle(.secondary)
        }
    }
}

private struct MacStatusReadingModifier: ViewModifier {
    let status: WidgetMacStatus
    let date: Date
    @Environment(\.widgetFamily) private var family
    @Environment(\.redactionReasons) private var redactionReasons

    func body(content: Content) -> some View {
        content
            .invalidatableContent()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }

    private var label: String {
        redactionReasons.contains(.privacy)
            ? String(localized: "Mac Status")
            : MacStatusSpeech.reading(of: status, at: date, hasDetails: family == .systemMedium)
    }
}

private extension View {
    func macStatusReading(_ status: WidgetMacStatus, date: Date) -> some View {
        modifier(MacStatusReadingModifier(status: status, date: date))
    }
}
