import Commander

struct DesktopExamples: Equatable {
    struct Example: Equatable, Identifiable {
        let symbol: String
        let words: String

        var id: String { words }
    }

    let doing: [Example]
    let finding = [
        Example(symbol: "magnifyingglass", words: "Where is Search?"),
        Example(symbol: "calendar.badge.clock", words: "Which task is due first?"),
        Example(symbol: "text.viewfinder", words: "Read this window")
    ]

    init(front: String?, skills: [Skill], onlyPoints: Bool) {
        let usual = [
            Example(symbol: "rectangle.split.2x1", words: "Open Notes and Calendar side by side"),
            Example(symbol: "macwindow", words: "Put this window on the left half"),
            Example(symbol: "folder", words: "Move travel receipts into a folder called Expenses")
        ]
        let fitting = skills.first { skill in skill.apps.contains { $0.bundleID == front } }?
            .tasks.map(\.example).first { !$0.contains("‹") }
        doing = if onlyPoints {
            []
        } else if let fitting {
            [Example(symbol: "sparkles", words: fitting.prefix(1).uppercased() + fitting.dropFirst())] + usual
                .dropFirst()
        } else {
            usual
        }
    }
}
