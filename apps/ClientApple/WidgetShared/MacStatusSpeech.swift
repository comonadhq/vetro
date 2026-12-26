import Foundation

enum MacStatusSpeech {
    static func note(of status: WidgetMacStatus, at date: Date) -> String {
        let word: String? = switch status.note {
        case .none: nil
        case .oldNumbers: String(localized: "Old Numbers")
        case .noAnswer: String(localized: "No Answer")
        }
        let time = status.reading.map { reading in
            String(localized: "Updated \(WidgetMacNumbers.time(of: reading, at: date))")
        }
        return joined([word, time])
    }

    static func reading(of status: WidgetMacStatus, at date: Date, hasDetails: Bool) -> String {
        let name = status.kind.map { String(localized: $0.title) }
        guard let reading = status.reading else {
            return joined([name ?? String(localized: "Mac Status"), note(of: status, at: date)])
        }
        var parts = [
            name,
            status.note == .noAnswer ? String(localized: "No Answer") : nil,
            status.isOld ? String(localized: "Old Numbers") : nil,
            pair("Disk", freeDisk(of: reading)),
            pair("Memory Available", WidgetMacNumbers.spokenMemory(reading.memoryAvailableBytes))
        ]
        if hasDetails {
            parts.append(reading.processorPermille.map { pair("CPU Load", WidgetMacNumbers.processor($0)) })
            if let percent = reading.batteryPercent {
                parts.append(pair("Battery", WidgetMacNumbers.battery(percent)))
                parts.append(reading.isCharging ? String(localized: "Charging") : nil)
            }
        }
        let time = WidgetMacNumbers.time(of: reading, at: date)
        return joined(parts + [String(localized: "Updated \(time)")])
    }

    private static func freeDisk(of reading: WidgetMacReading) -> String {
        let free = WidgetMacNumbers.spokenDisk(reading.diskAvailableBytes)
        let total = WidgetMacNumbers.spokenDisk(reading.diskTotalBytes)
        return String(localized: "\(free) free of \(total)")
    }

    private static func pair(_ label: LocalizedStringResource, _ value: String) -> String {
        "\(String(localized: label)), \(value)"
    }

    private static func joined(_ parts: [String?]) -> String {
        parts.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ". ")
    }
}
