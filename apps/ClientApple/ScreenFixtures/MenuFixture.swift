#if DEBUG
    import CoreProtocol
    import SwiftUI

    enum MenuFixture {
        static let appID = "com.apple.TextEdit"

        static var pinned: [MenuCommandName] {
            guard let app = try? FrontmostAppBundleID(appID) else {
                return []
            }
            return ["Save As…", "Save"].compactMap { try? MenuCommandName(app: app, path: ["File", $0]) }
        }

        static func state(isSheetPresented: Bool, hasWord: Bool) -> ClientMenuState {
            guard let bundleID = try? FrontmostAppBundleID(appID),
                  let app = try? MenuApp(bundleID: bundleID, name: "TextEdit")
            else {
                return ClientMenuState()
            }
            let rows = [
                row(app, ["File", "Save"], [.command], "S"),
                row(app, ["File", "Save As…"], [.option, .shift, .command], "S"),
                row(app, ["File", "Export as PDF…"], nil, nil),
                row(app, ["File", "Revert To", "Last Saved"], nil, nil, isAvailable: false),
                row(app, ["Edit", "Spelling and Grammar", "Check Document Now"], [.command], ";")
            ].compactMap(\.self)
            let matches = try? MenuMatches(app: app, rows: rows, hasMore: true)
            return ClientMenuState(
                isSheetPresented: isSheetPresented,
                word: hasWord ? "sa" : "",
                outcome: hasWord ? matches.map(MenuSearchOutcome.found) : nil,
                keptRows: Dictionary(uniqueKeysWithValues: rows.prefix(2).map { row in
                    let isAvailable = row.command.title == "Save"
                    return (row.command, MenuCommandMatch(
                        command: row.command,
                        isAvailable: isAvailable,
                        shortcut: row.shortcut
                    ))
                })
            )
        }

        private static func row(
            _ app: MenuApp,
            _ path: [String],
            _ modifiers: KeyModifiers?,
            _ key: String?,
            isAvailable: Bool = true
        ) -> MenuCommandMatch? {
            guard let command = try? MenuCommandName(app: app.bundleID, path: path) else {
                return nil
            }
            let shortcut = modifiers.flatMap { held in key.flatMap { try? MenuShortcut(modifiers: held, key: $0) } }
            return MenuCommandMatch(command: command, isAvailable: isAvailable, shortcut: shortcut)
        }
    }
#endif
