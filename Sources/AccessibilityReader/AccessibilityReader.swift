import CoreProtocol
import Dispatch

public actor AccessibilityReader {
    private struct OpenMenu {
        let path: [String]
        let isReachable: Bool
        let element: AccessibilityElement
    }

    private struct FoundCommand {
        let rank: Int
        let match: MenuCommandMatch
    }

    private static let searchBudget = Duration.milliseconds(700)
    private static let maxItems = 3000

    private let port: any AccessibilityPort
    private let queue = DispatchSerialQueue(label: "uk.co.comonad.vetro.host.accessibility", qos: .userInitiated)

    public init(port: any AccessibilityPort) {
        self.port = port
    }

    public func searchMenus(for text: MenuSearchText, in front: FrontApp) -> MenuSearchOutcome? {
        do {
            guard let bar = try port.menuBar(of: front.processID) else {
                return .noMenus
            }
            return try search(text, in: front, bar: bar)
        } catch {
            return switch error {
            case .notAllowed: .accessNeeded(front.app)
            case .noAnswer: .notResponding(front.app)
            case .gone: .noMenus
            }
        }
    }

    public func prepare(_ command: MenuCommandName, in front: FrontApp) -> MenuPreparation {
        guard front.app.bundleID == command.app else {
            return .refused(.appNotInFront)
        }
        do {
            guard let bar = try port.menuBar(of: front.processID), let found = try find(
                command.path,
                opensWebPages: front.opensWebPages,
                bar: bar
            ) else {
                return .refused(.commandNotFound)
            }
            guard found.isAvailable else {
                return .refused(.commandOff)
            }
            return .ready(PreparedPress(node: found.node, processID: front.processID, port: port))
        } catch {
            return .refused(.refusal(for: error))
        }
    }

    private func search(
        _ text: MenuSearchText,
        in front: FrontApp,
        bar: AccessibilityElement
    ) throws(AccessibilityFailure) -> MenuSearchOutcome? {
        let deadline = port.now + Self.searchBudget
        var waiting = try topMenus(of: bar)
        var found: [FoundCommand] = []
        var readCount = 0
        var index = 0
        while index < waiting.count, readCount < Self.maxItems, port.now < deadline {
            guard !Task.isCancelled else {
                return nil
            }
            let menu = waiting[index]
            index += 1
            let level = try items(of: menu.element)
            readCount += level.count
            for item in MenuRules.offered(level, depth: menu.path.count, opensWebPages: front.opensWebPages) {
                let path = menu.path + [item.node.title]
                let isReachable = menu.isReachable && item.node.isEnabled
                if !item.node.children.isEmpty {
                    waiting += item.isExact ? item.node.children.map {
                        OpenMenu(path: path, isReachable: isReachable, element: $0)
                    } : []
                } else if let command = command(
                    path,
                    item: item,
                    isReachable: isReachable,
                    text: text,
                    app: front.app
                ) {
                    found.append(command)
                }
            }
        }
        let ranked = found.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
        let rows = ranked.prefix(MenuWireLimits.maxMatches).map(\.element.match)
        let hasMore = index < waiting.count || found.count > rows.count
        return (try? MenuMatches(app: front.app, rows: rows, hasMore: hasMore)).map(MenuSearchOutcome.found) ?? .noMenus
    }

    private func command(
        _ path: [String],
        item: OfferedMenuItem,
        isReachable: Bool,
        text: MenuSearchText,
        app: MenuApp
    ) -> FoundCommand? {
        guard let rank = MenuWordMatch.rank(of: path, for: text.value),
              let name = try? MenuCommandName(app: app.bundleID, path: path)
        else {
            return nil
        }
        return FoundCommand(rank: rank, match: MenuCommandMatch(
            command: name,
            isAvailable: isReachable && item.isExact,
            shortcut: MenuShortcutParser.shortcut(from: item.node.shortcut)
        ))
    }

    private func find(
        _ path: [String],
        opensWebPages: Bool,
        bar: AccessibilityElement
    ) throws(AccessibilityFailure) -> (node: MenuNode, isAvailable: Bool)? {
        var menus = try topMenus(of: bar).filter { $0.path == [path[0]] }
        for (depth, title) in path.enumerated().dropFirst() {
            guard menus.count == 1, let menu = menus.first else {
                return nil
            }
            let level = try items(of: menu.element)
            let offered = MenuRules.offered(level, depth: depth, opensWebPages: opensWebPages)
            guard let item = offered.first(where: { $0.node.title == title }) else {
                return nil
            }
            let isReachable = menu.isReachable && item.node.isEnabled && item.isExact
            guard depth < path.count - 1 else {
                return item.node.children.isEmpty ? (item.node, isReachable) : nil
            }
            menus = item.node.children.map {
                OpenMenu(path: menu.path + [title], isReachable: isReachable, element: $0)
            }
        }
        return nil
    }

    private func topMenus(of bar: AccessibilityElement) throws(AccessibilityFailure) -> [OpenMenu] {
        var menus: [OpenMenu] = []
        for title in try port.menuNode(bar).children.dropFirst() {
            guard let node = try nodeUnlessGone(title), !node.title.isEmpty else {
                continue
            }
            menus += node.children.map { OpenMenu(path: [node.title], isReachable: node.isEnabled, element: $0) }
        }
        return menus
    }

    private func items(of menu: AccessibilityElement) throws(AccessibilityFailure) -> [MenuNode] {
        guard let children = try nodeUnlessGone(menu)?.children, children.count <= MenuRules.maxLevelCount else {
            return []
        }
        var nodes: [MenuNode] = []
        for child in children {
            guard let node = try nodeUnlessGone(child) else {
                return []
            }
            nodes.append(node)
        }
        return nodes
    }

    private func nodeUnlessGone(_ element: AccessibilityElement) throws(AccessibilityFailure) -> MenuNode? {
        do {
            return try port.menuNode(element)
        } catch .gone {
            return nil
        } catch {
            throw error
        }
    }
}

public extension AccessibilityReader {
    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }
}
