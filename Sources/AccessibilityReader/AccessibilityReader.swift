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
    private static let prepareBudget = Duration.milliseconds(300)
    private static let maxItems = 3000
    static let maxLevelCount = 200

    let port: any AccessibilityPort
    var checkingPage = false
    let focusPort: (any TextFocusPort)?
    var screenCache = ScreenCache()
    let inputIdleAge: @Sendable () -> Duration?
    let pause: @Sendable (Duration) async throws -> Void
    private let queue = DispatchSerialQueue(label: "uk.co.comonad.vetro.host.accessibility", qos: .userInitiated)

    public init(
        port: any AccessibilityPort,
        focusPort: (any TextFocusPort)? = nil,
        inputIdleAge: (@Sendable () -> Duration?)? = nil,
        pause: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.port = port
        self.focusPort = focusPort
        self.inputIdleAge = inputIdleAge ?? ScreenCache.systemInputIdleAge
        self.pause = pause
    }

    public func invalidateScreenCache() {
        screenCache.invalidate()
    }

    public func searchMenus(for text: MenuSearchText, in front: FrontApp) -> MenuSearchOutcome? {
        guard !Task.isCancelled else {
            return nil
        }
        do {
            guard let bar = try port.menuBar(of: front.processID) else {
                return .noMenus
            }
            return try search(text, in: front, bar: bar)
        } catch {
            guard !Task.isCancelled else {
                return nil
            }
            return switch error {
            case .notAllowed: .accessNeeded(front.app)
            case .noAnswer: .notResponding(front.app)
            case .gone: .noMenus
            }
        }
    }

    public func prepare(
        _ command: MenuCommandName,
        in front: FrontApp,
        requiringShortcut: MenuShortcut? = nil,
        requiringField: PreparedPress.FieldGuard? = nil
    ) -> MenuPreparation {
        guard front.app.bundleID == command.app else {
            return .refused(.appNotInFront)
        }
        do {
            let deadline = port.now + Self.prepareBudget
            guard let bar = try port.menuBar(of: front.processID),
                  let found = try find(command.path, in: front, bar: bar, until: deadline)
            else {
                return .refused(.commandNotFound)
            }
            guard found.isAvailable else {
                return .refused(.commandOff)
            }
            if let requiringShortcut, MenuShortcutParser.shortcut(from: found.node.shortcut) != requiringShortcut {
                return .refused(.commandNotFound)
            }
            let focusedWindow = try port.focusedWindow(of: front.processID)
            if let requiringField {
                guard try port.fieldEditState(of: requiringField.element) == requiringField.state else {
                    return .refused(.commandNotFound)
                }
            }
            return .ready(PreparedPress(
                node: found.node,
                processID: front.processID,
                focusedWindow: focusedWindow,
                requiredField: requiringField,
                port: port
            ))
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
        var waiting = try topMenus(of: bar, until: deadline)
        var found: [FoundCommand] = []
        var readCount = 0
        var index = 0
        var hasUnreadMenu = false
        while index < waiting.count, readCount < Self.maxItems, port.now < deadline, !Task.isCancelled {
            let menu = waiting[index]
            index += 1
            guard let level = try itemsUnlessSilent(of: menu.element, until: deadline) else {
                hasUnreadMenu = true
                continue
            }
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
        guard !Task.isCancelled else {
            return nil
        }
        hasUnreadMenu = hasUnreadMenu || index < waiting.count
        guard !found.isEmpty || !hasUnreadMenu else {
            return .notResponding(front.app)
        }
        let ranked = found.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
        let rows = ranked.prefix(MenuWireLimits.maxMatches).map(\.element.match)
        let hasMore = hasUnreadMenu || found.count > rows.count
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
        in front: FrontApp,
        bar: AccessibilityElement,
        until deadline: ContinuousClock.Instant
    ) throws(AccessibilityFailure) -> (node: MenuNode, isAvailable: Bool)? {
        var menus = try topMenus(of: bar, until: deadline).filter { $0.path == [path[0]] }
        for (depth, title) in path.enumerated().dropFirst() {
            guard menus.count == 1, let menu = menus.first else {
                return nil
            }
            let level = try items(of: menu.element, until: deadline)
            let offered = MenuRules.offered(level, depth: depth, opensWebPages: front.opensWebPages)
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

    private func topMenus(
        of bar: AccessibilityElement,
        until deadline: ContinuousClock.Instant
    ) throws(AccessibilityFailure) -> [OpenMenu] {
        var menus: [OpenMenu] = []
        for title in try port.menuNode(bar).children.dropFirst() {
            guard let node = try node(title, until: deadline), !node.title.isEmpty else {
                continue
            }
            menus += node.children.map { OpenMenu(path: [node.title], isReachable: node.isEnabled, element: $0) }
        }
        return menus
    }

    private func itemsUnlessSilent(
        of menu: AccessibilityElement,
        until deadline: ContinuousClock.Instant
    ) throws(AccessibilityFailure) -> [MenuNode]? {
        do {
            return try items(of: menu, until: deadline)
        } catch .noAnswer {
            return nil
        } catch {
            throw error
        }
    }

    private func items(
        of menu: AccessibilityElement,
        until deadline: ContinuousClock.Instant
    ) throws(AccessibilityFailure) -> [MenuNode] {
        guard let children = try node(menu, until: deadline)?.children, children.count <= Self.maxLevelCount else {
            return []
        }
        var nodes: [MenuNode] = []
        for child in children {
            guard let node = try node(child, until: deadline) else {
                return []
            }
            nodes.append(node)
        }
        return nodes
    }

    private func node(
        _ element: AccessibilityElement,
        until deadline: ContinuousClock.Instant
    ) throws(AccessibilityFailure) -> MenuNode? {
        guard port.now < deadline, !Task.isCancelled else {
            throw .noAnswer
        }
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
