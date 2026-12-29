import Foundation

extension DesktopReading {
    struct Schedule {
        let first: Bool
        let needsDate: Bool
        let needsTime: Bool

        init?(_ request: String) {
            let time = /(?:(?:what|which) is |show (?:me )?)?(?:the )?(earliest|latest) (date|time|deadline|due date)/
            if let match = request.wholeMatch(of: time) {
                first = match.1 == "earliest"
                needsDate = match.2 != "time"
                needsTime = match.2 == "time"
                return
            }
            let question = /(?:what|which|who)(?: (?:one|item|task|meeting|event|bill|invoice|train|flight))?/
            let order = /(?: is due|['’]s due| comes due| starts| arrives| leaves| departs| comes) (first|last|soonest)/
            guard let lead = request.prefixMatch(of: question),
                  let match = request[lead.range.upperBound...].wholeMatch(of: order) else { return nil }
            first = match.1 != "last"
            needsDate = false
            needsTime = false
        }

        func answer(in reading: DesktopReading) -> Answer {
            let header = reading.rows.first?.text.lowercased().split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
            let headers = ["task due", "task due date", "task deadline", "item due date", "event start", "event time"]
            let rows = reading.rows.dropFirst(header.map(headers.contains) == true ? 1 : 0)
            let dates = rows.compactMap { Moment($0.text) }
            guard !reading.isPartial, dates.count == rows.count, let sample = dates.first,
                  !needsDate || sample.hasDate, !needsTime || sample.minute != nil,
                  dates.allSatisfy({ $0.comparable(to: sample) }) else {
                let title = "Check the rows. I need one clear date or time per row in a complete list."
                return Answer(title: title, rows: reading.rows)
            }
            let chosen = dates.reduce(sample) { current, candidate in
                let better = first ? candidate.order < current.order : candidate.order > current.order
                return better ? candidate : current
            }
            let matches = zip(rows, dates).compactMap { $1.order == chosen.order ? $0 : nil }
            let kind = sample.hasDate ? "date" : "time"
            let title = "\(first ? "Earliest" : "Latest") visible \(kind) · \(chosen.label)"
            return Answer(title: title, rows: matches, speakRow: true)
        }
    }

    private enum Day {
        case relative(Int), calendar(Int)

        var number: Int {
            switch self {
            case let .relative(index), let .calendar(index): index
            }
        }
    }

    private struct Moment {
        private let date: Day?
        var hasDate: Bool { date != nil }
        let minute: Int?
        let label: String
        var order: Int { (date?.number ?? 0) * 1440 + (minute ?? 0) }

        func comparable(to other: Self) -> Bool {
            guard (minute == nil) == (other.minute == nil) else { return false }
            switch (date, other.date) {
            case (.none, .none), (.calendar, .calendar), (.relative, .relative): return true
            default: return false
            }
        }

        init?(_ source: String) {
            var text = source.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            var labels: [String] = []
            let clock = /(?:^| )([0-9]{1,2}):([0-9]{2})(?: ?([ap]m))?(?= |$)/
            if let match = text.firstMatch(of: clock.ignoresCase()) {
                guard let hour = Int(match.1), let minutes = Int(match.2), minutes < 60, hour < 24 else { return nil }
                if let half = match.3?.lowercased() {
                    guard (1 ... 12).contains(hour) else { return nil }
                    minute = (hour % 12 + (half == "pm" ? 12 : 0)) * 60 + minutes
                } else {
                    minute = hour * 60 + minutes
                }
                labels.append(match.0.trimmingCharacters(in: .whitespaces))
                text.replaceSubrange(match.range, with: " ")
            } else {
                minute = nil
            }
            let pattern = #/
                (?:^|\s)([0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9]{1,2}\s[a-z]+\s[0-9]{4}
                |[a-z]+\s[0-9]{1,2},?\s[0-9]{4}|yesterday|today|tomorrow)(?=\s|$)
            /#
            if let match = text.firstMatch(of: pattern.ignoresCase()) {
                guard let value = Self.dayNumber(match.1.lowercased()) else { return nil }
                date = value
                labels.insert(String(match.1), at: 0)
                text.replaceSubrange(match.range, with: " ")
            } else {
                date = nil
            }
            let ambiguous = #/
                \b(?:today|tomorrow|yesterday|am|pm|local\s+time|utc|gmt|[ecmp][ds]t|[ce]est|cet|bst|jst|ist|kst
                |a[ewc][ds]t|[eap]et|[pmce]t|mon(?:day)?|tue(?:sday)?|wed(?:nesday)?|thu(?:rsday)?
                |fri(?:day)?|sat(?:urday)?|sun(?:day)?)\b
            /#
            guard !labels.isEmpty, !text.contains(where: \.isNumber), !text.contains(ambiguous.ignoresCase())
            else { return nil }
            label = labels.joined(separator: " ")
        }

        private static func dayNumber(_ text: String) -> Day? {
            if let index = ["yesterday", "today", "tomorrow"].firstIndex(of: text) { return .relative(index) }
            let months = [
                "january", "february", "march", "april", "may", "june", "july", "august", "september",
                "october", "november", "december"
            ]
            let fields = text.split { " ,-".contains($0) }
            guard fields.count == 3 else { return nil }
            let year: Int
            let month: Int
            let day: Int
            if let number = Int(fields[0]), fields[0].count == 4, let m = Int(fields[1]), let d = Int(fields[2]) {
                (year, month, day) = (number, m, d)
            } else {
                let index = Int(fields[0]) == nil ? 0 : 1
                let name = fields[index]
                guard let position = months.firstIndex(where: { $0 == name || $0.prefix(3) == name }),
                      let d = Int(fields[1 - index]), let y = Int(fields[2]) else { return nil }
                (year, month, day) = (y, position + 1, d)
            }
            let parts = DateComponents(year: year, month: month, day: day)
            guard year > 0, parts.isValidDate(in: Calendar(identifier: .gregorian)) else { return nil }
            return .calendar(year * 10000 + month * 100 + day)
        }
    }
}
