#if DEBUG
    import SwiftUI
    import WidgetKit

    enum MacStatusFixture: View {
        case numbers
        case others
        case home

        private static let hostID = UUID(uuid: (1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1))
        private static let now = Calendar.current.date(
            from: DateComponents(year: 2027, month: 1, day: 15, hour: 9, minute: 41)
        ) ?? .now

        var body: some View {
            ScrollView {
                VStack(spacing: 16) {
                    switch self {
                    case .numbers: numbers
                    case .others: others
                    case .home: home
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .secondarySystemBackground))
        }

        @ViewBuilder
        private var home: some View {
            tile(.systemMedium, status(hasBattery: false, note: .none))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("status.medium")
            tile(.systemSmall, status(hasBattery: false, note: .none))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("status.small")
        }

        @ViewBuilder
        private var numbers: some View {
            HStack(spacing: 16) {
                tile(.systemSmall, status(note: .none))
                tile(.systemSmall, status(isOld: true, note: .oldNumbers))
            }
            tile(.systemMedium, status(note: .none))
            tile(.systemMedium, status(isOld: true, note: .noAnswer, kind: .laptop))
            HStack(spacing: 16) {
                tile(.accessoryRectangular, status(note: .none))
                tile(.accessoryRectangular, status(isOld: true, note: .oldNumbers, kind: .mini))
            }
        }

        @ViewBuilder
        private var others: some View {
            HStack(spacing: 16) {
                tile(.systemSmall, status(isOld: true, note: .noAnswer, kind: .studio))
                tile(.systemSmall, status(hasReading: false, note: .none))
            }
            HStack(spacing: 16) {
                tile(.systemSmall, status(hasReading: false, note: .noAnswer))
                tile(.systemSmall, .noMac)
            }
            HStack(spacing: 16) {
                tile(.systemSmall, .chooseMac)
                tile(.systemSmall, .refused(hostID: Self.hostID, .hostTooOld))
            }
            HStack(spacing: 16) {
                tile(.systemSmall, .refused(hostID: Self.hostID, .removedFromHost))
                tile(.accessoryRectangular, status(hasReading: false, note: .none))
            }
            tile(.systemMedium, status(hasReading: false, note: .none))
            HStack(spacing: 16) {
                tile(.systemSmall, status(isLarge: true, note: .none, kind: .studio))
                tile(.accessoryRectangular, status(isLarge: true, note: .noAnswer, kind: .studio))
            }
            tile(.systemMedium, status(isLarge: true, note: .none))
        }

        private func tile(_ family: WidgetFamily, _ state: WidgetMacState) -> some View {
            let size = switch family {
            case .systemMedium: CGSize(width: 338, height: 158)
            case .accessoryRectangular: CGSize(width: 160, height: 72)
            default: CGSize(width: 158, height: 158)
            }
            return MacStatusView(state: state, date: Self.now, family: family)
                .padding(family == .accessoryRectangular ? 0 : 16)
                .frame(width: size.width, height: size.height)
                .background(
                    Color(uiColor: .systemBackground),
                    in: .rect(cornerRadius: family == .accessoryRectangular ? 0 : 24)
                )
        }

        private func status(
            hasReading: Bool = true,
            isOld: Bool = false,
            isLarge: Bool = false,
            hasBattery: Bool = true,
            note: WidgetMacStatus.Note,
            kind: MacDeviceKind? = nil
        ) -> WidgetMacState {
            .status(WidgetMacStatus(
                hostID: Self.hostID,
                kind: kind,
                reading: hasReading ? Self.reading(isOld: isOld, isLarge: isLarge, hasBattery: hasBattery) : nil,
                isOld: isOld,
                note: note
            ))
        }

        private static func reading(isOld: Bool, isLarge: Bool, hasBattery: Bool) -> WidgetMacReading {
            WidgetMacReading(
                processorPermille: 120,
                memoryAvailableBytes: isLarge ? 118_400_000_000 : 6_600_000_000,
                diskAvailableBytes: isLarge ? 1_420_000_000_000 : 212_000_000_000,
                diskTotalBytes: isLarge ? 2_000_000_000_000 : 994_000_000_000,
                batteryPercent: isLarge || !hasBattery ? nil : 80,
                isCharging: isOld,
                readAtUnixSeconds: Int64(now.timeIntervalSince1970) - (isOld ? 86400 : 0)
            )
        }
    }
#endif
