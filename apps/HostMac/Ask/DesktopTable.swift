import Foundation

extension DesktopReading {
    struct TableQuestion {
        private let headers: Set<String>
        private let name: String

        init?(_ text: String) {
            let query = /(?:what is|what['’]s|read) (?:the )?(.+?) (?:for|of) (.+)/
            if let match = text.wholeMatch(of: /who owns (.+)/) {
                headers = ["owner", "assignee", "assigned to"]
                name = Self.key(match.1)
            } else if let match = text.wholeMatch(of: /when is (.+) due/) {
                headers = ["due", "due date", "deadline"]
                name = Self.key(match.1)
            } else if let match = text.wholeMatch(of: query) {
                headers = [Self.key(match.1)]
                name = Self.key(match.2)
            } else {
                return nil
            }
            guard !name.isEmpty, !headers.contains("") else { return nil }
        }

        func answer(in reading: DesktopReading) -> Answer {
            let unclear = Answer(
                title: "Check the table. I need one matching row and a clear column heading.",
                rows: []
            )
            guard !reading.isPartial, let header = reading.rows.first, header.cells.count >= 2,
                  !header.cells.contains(where: { Self.key($0.text).isEmpty }) else { return unclear }
            let columns = header.cells.indices.filter { headers.contains(Self.key(header.cells[$0].text)) }
            let rows = reading.rows.dropFirst()
            guard columns.count == 1, let column = columns.first, column > 0,
                  reading.rows.allSatisfy({ Self.aligned($0, with: header) }) else { return unclear }
            let matches = rows.filter { $0.cells.first.map { Self.key($0.text) } == name }
            guard matches.count == 1, let row = matches.first, let label = row.cells.first,
                  !Self.key(row.cells[column].text).isEmpty else { return unclear }
            let value = TableValue(name: label.text, heading: header.cells[column].text, cell: row.cells[column])
            return Answer(title: value.title, rows: [row], speakRow: true, value: value)
        }

        private static func aligned(_ row: Row, with header: Row) -> Bool {
            guard row.cells.count == header.cells.count else { return false }
            for (index, cell) in row.cells.enumerated() {
                let box = cell.frame
                guard !box.isEmpty, index == 0 || row.cells[index - 1].frame.maxX <= box.minX else { return false }
                let overlaps = header.cells.indices.filter {
                    let title = header.cells[$0].frame
                    return title.minX < box.maxX && box.minX < title.maxX
                }
                if overlaps != [index] { return false }
            }
            return true
        }

        private static func key(_ text: some StringProtocol) -> String {
            text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
    }
}
