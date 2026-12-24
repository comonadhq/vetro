struct OfferedMenuItem: Equatable {
    let node: MenuNode
    let isExact: Bool
}

enum MenuRules {
    static let maxLevelCount = 200

    private static let recentDocumentsAction = "clearRecentDocuments:"
    private static let personalActions: Set<String> = [
        "makeKeyAndOrderFront:",
        "_openRecentDocument:",
        "cmdRecentFoldersItem:",
        "openHistoryMenuItem:",
        "openBookmarkMenuItem:"
    ]
    private static let sharedCommandActions: Set<String> = ["commandDispatch:"]

    static func offered(_ level: [MenuNode], depth: Int, opensWebPages: Bool) -> [OfferedMenuItem] {
        guard level.count <= maxLevelCount, !level.contains(where: { $0.action == recentDocumentsAction }) else {
            return []
        }
        let actions = Dictionary(grouping: level, by: \.action)
        let commands = level.filter { node in
            guard !node.title.isEmpty, !personalActions.contains(node.action ?? "") else {
                return false
            }
            return !opensWebPages || !node.children.isEmpty || hasLetterShortcut(node)
                || sharedCommandActions.contains(node.action ?? "")
                || (depth == 1 && node.action != nil && actions[node.action]?.count == 1)
        }
        return uniqueByTitle(commands, actions: actions)
    }

    private static func uniqueByTitle(_ commands: [MenuNode], actions: [String?: [MenuNode]]) -> [OfferedMenuItem] {
        let titles = Dictionary(grouping: commands, by: \.title)
        var seen: Set<String> = []
        return commands.compactMap { node in
            guard seen.insert(node.title).inserted, let twins = titles[node.title] else {
                return nil
            }
            let isOneCommand = node.action != nil && twins.allSatisfy { $0.action == node.action }
                && actions[node.action]?.count == twins.count
            return OfferedMenuItem(node: node, isExact: twins.count == 1 || isOneCommand)
        }
    }

    private static func hasLetterShortcut(_ node: MenuNode) -> Bool {
        node.shortcut.character?.first?.isLetter == true
    }
}
