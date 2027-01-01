import Foundation

enum WidgetMacNumbers {
    static func batterySymbol(_ percent: UInt8, isCharging: Bool) -> String {
        guard !isCharging else {
            return "battery.100percent.bolt"
        }
        return switch percent {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }

    static func disk(_ bytes: UInt64, locale: Locale = .current) -> AttributedString {
        attributed(diskAmount(bytes), width: .abbreviated, locale: locale)
    }

    static func memory(_ bytes: UInt64, locale: Locale = .current) -> AttributedString {
        attributed(memoryAmount(bytes), width: .abbreviated, locale: locale)
    }

    static func spokenDisk(_ bytes: UInt64, locale: Locale = .current) -> String {
        String(attributed(diskAmount(bytes), width: .wide, locale: locale).characters)
    }

    static func spokenMemory(_ bytes: UInt64, locale: Locale = .current) -> String {
        String(attributed(memoryAmount(bytes), width: .wide, locale: locale).characters)
    }

    static func processor(_ permille: UInt16, locale: Locale = .current) -> String {
        percent(Int(permille / 10), locale: locale)
    }

    static func battery(_ percent: UInt8, locale: Locale = .current) -> String {
        Self.percent(Int(percent), locale: locale)
    }

    static func time(
        of reading: WidgetMacReading,
        at date: Date,
        locale: Locale = .current,
        calendar: Calendar = .current
    ) -> String {
        time(ofUnixSeconds: reading.readAtUnixSeconds, at: date, locale: locale, calendar: calendar)
    }

    static func time(
        ofUnixSeconds seconds: Int64,
        at date: Date,
        locale: Locale = .current,
        calendar: Calendar = .current
    ) -> String {
        let moment = Date(timeIntervalSince1970: TimeInterval(seconds))
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar)
        style.timeZone = calendar.timeZone
        if !calendar.isDate(moment, inSameDayAs: date) {
            style = style.day().month(.abbreviated)
        }
        return moment.formatted(style)
    }

    static func percent(_ value: Int, locale: Locale = .current) -> String {
        value.formatted(.percent.locale(locale))
    }

    private static func diskAmount(_ bytes: UInt64) -> Measurement<UnitInformationStorage> {
        let gigabytes = Double(bytes) / 1_000_000_000
        return gigabytes < 1000
            ? Measurement(value: gigabytes, unit: .gigabytes)
            : Measurement(value: gigabytes / 1000, unit: .terabytes)
    }

    private static func memoryAmount(_ bytes: UInt64) -> Measurement<UnitInformationStorage> {
        Measurement(value: Double(bytes) / 1_073_741_824, unit: .gigabytes)
    }

    private static func attributed(
        _ amount: Measurement<UnitInformationStorage>,
        width: Measurement<UnitInformationStorage>.FormatStyle.UnitWidth,
        locale: Locale
    ) -> AttributedString {
        let digits = FloatingPointFormatStyle<Double>.number
            .precision(.fractionLength(amount.value < 10 ? 0 ... 1 : 0 ... 0))
            .rounded(rule: .down)
        return amount.formatted(
            .measurement(width: width, usage: .asProvided, numberFormatStyle: digits).attributed.locale(locale)
        )
    }
}

extension Calendar {
    func midnight(after date: Date) -> Date? {
        nextDate(after: date, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime)
    }
}
