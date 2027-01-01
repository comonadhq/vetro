# B23/S1 Menu Search Contract

This document gives the rules of Commands: a person finds and runs a menu command of the front Mac app from the phone (`#251`).
The plan in `docs/plans/vetro-v1/B23.md` holds the decisions. `docs/adr/0011-protocol-versions-for-v1-features.md` holds the message numbers.

## Mac reader

- `Sources/AccessibilityReader` is the one place that reads other apps through Accessibility. It runs on its own serial queue, so a slow app does not hold the Host.
- Each search reads the menus again. The reader keeps no menu name.
- The reader never opens a menu. It skips the Apple menu and a menu with more than 200 items.
- A search stops after 700 ms or 3000 items. The limit holds for each item. The search then sends the matches of the menus that it read, and it says that more can match. With no match, it says that the app does not respond.
- `MenuRules.offered` decides what one menu gives. The search and the press both use it, so a hidden command cannot run.
- A title that starts with the text comes first, then a title with all words, then a command whose menu has the word.

## Personal names

- The Mac sends 20 matches or fewer, and no other menu name.
- Recent documents, recent folders, windows, tabs, profiles, history and bookmarks stay on the Mac. The reader knows them by the action name of the menu item, which does not change with the language.
- In a browser, a command in the first level needs a letter shortcut or an action that no other item of the menu has. A command in a submenu needs a letter shortcut.
- One action is an exception: `commandDispatch:`. The open-source base of several browsers gives it to its fixed commands. Its tabs, profiles, history and bookmarks have other actions.
- The writer selects the answer at the moment of the send. When a lock, a password field, View-Only or a stop of the sharing began in that time, it sends a refusal with no names.
- When one item of a menu gives no answer, the reader drops that menu and goes on with the next one.
- Limit: some apps use one action name for each item. A recent file of such an app can be in an answer when it matches the word. The paired phone sees and controls the same screen, so this gives it no new right.

## Press

- A command has a name: the app and the full menu path. The Host finds exactly one item with that name again, or it refuses.
- Two items with one path are one command only when they share an action that no other item has. Else the row is not available.
- `InputEngine.performWhenInputAllowed` runs the press directly after the gate of a key press. The gate reads view-only, the lock, Secure Input, the Accessibility permission, the Session and the surface revision.
- Held keys go up first. When a release fails, the press does not run.
- The second look for the command stops after 300 ms, so a slow app holds the input for about 1 second at most.
- The last look reads the title, the action and the state one more time. The Host then reads the gate again, sends one press and never repeats it.
- An app that gives no answer to the press gives `unconfirmed`, because a dialog can hold the answer.

## Phone

- Commands is a row in Controls (`apps/ClientApple/UI/Deck/ToolFanView.swift`). It opens one sheet with the field at its lower edge. The keyboard opens at once only when the page has no command to tap.
- A search starts 150 ms after the last letter. Only the answer to the newest search shows. The rows before it stay until it comes, and a tap on one runs the command of that row. After 3 seconds with no answer, the sheet says so and gives Try Again.
- A tap on a row is the only way to run a command. Return runs nothing.
- While a drag holds an item, the phone sends no run. It says to drop the item first (`docs/reference/b20-s4-hand-contract.md`).
- The phone sends one run at a time. A run that waits behind another message goes away when the Mac was blocked in that time or the Session ends.
- After a password field, the phone still asks the Mac, because the Mac tells the end of that block only after the next request.
- The list also finds each function of Vetro (`docs/reference/b20-s9-function-search-contract.md`). `VetroAction` runs a function in This Mac and in the list.
- Before the first letter, the sheet shows the kept commands below Pinned, because the Full view shows the bar only with the keyboard. Below them, Recent has the last 5 commands that ran in the front app. A kept command shows only below Pinned. Ask Vetro and Dictate to a Mac App are the last card.
- With no kept and no recent command, one sentence says what to type.
- Recent stays in memory. App Lock and the end of the Session delete it, and no line of Diagnostics has it.
- The title of the sheet has the name of the front app, also before a search. With a hidden window list, it has no name.
- After the Mac pressed a command, one message has its name and ends by itself. It says "Sent" and not "Done", because the Mac does not see what the app did.
- A text with ` ▸ ` is a full menu path. The Host answers it with that one command and its state, and with nothing when the command is not there.
- The sheet asks for the state of each kept and each recent command one time after it opens. It asks again when the front app changes or the word becomes empty. It asks for the next one after each answer, also when a menu does not respond. It does not ask for a path of more than 128 bytes. A command that is off shows as off and cannot run. A command with no answer stays on. While the Mac blocks input, each kept command shows as off.
- A pin keeps a command as a key in the bar, and a second tap removes the key. This also works while the Mac blocks input. The key is in the list of its app (`docs/reference/b20-s4-own-keys-contract.md`).

## Measurements

The report is off by default. This command prints times and counts, and no menu title:

```sh
VETRO_LIVE_MENUS=1 swift test --filter LiveMenuReport
```

On an M5 Max with macOS 27.3, five open apps gave these times:

| App | Search | Second look at one command |
|---|---|---|
| Finder | 55 ms | 1.6 ms |
| Four other apps | 15 to 66 ms | 0.9 to 2.1 ms |

Nobody measured an older Mac, or a browser with a history.

## Acceptance criteria

- Given a word, then the list shows the matching commands of the front app with their menu, state and shortcut [criterion:MENU-FIND-1].
- Given a personal name that matches the word, then it stays on the Mac [criterion:MENU-NAMES-1].
- Given a tap, then exactly the command of the row runs one time, or the phone says why not [criterion:MENU-RUN-1].
- Given a view-only Session, a locked Mac, Secure Input or an earlier picture, then 0 commands run. A blocked Mac sends 0 names [criterion:MENU-GATE-1].
- Given a slow app or a lost answer, then input continues and the phone says so in 3 seconds [criterion:MENU-SLOW-1].
- Given a kept command, then its key shows only while its app is in front, and it goes away with the Pairing [criterion:MENU-KEEP-1].
- Given a command that ran, then a message names it. Recent holds the last 5 of the app in front, and the lock and the end of the Session delete them [criterion:MENU-RECENT-1].
- Given the messages, then each one keeps its bytes, its limits, its direction and bit 14 [criterion:MENU-WIRE-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| MENU-FIND-1 | `menu-search-matches` | `Tests/AccessibilityReaderTests/AccessibilityReaderTests.swift` |
| MENU-FIND-1 | `menu-word-match`, `menu-shortcut` | `Tests/AccessibilityReaderTests/MenuRulesTests.swift` |
| MENU-FIND-1 | `client-menu-shortcut` | `apps/ClientAppleTests/ClientMenuCommandTests.swift` |
| MENU-NAMES-1 | `menu-personal-names` | `Tests/AccessibilityReaderTests/AccessibilityReaderTests.swift` |
| MENU-RUN-1 | `menu-press-exact`, `menu-press-front`, `menu-press-once` | `Tests/AccessibilityReaderTests/AccessibilityReaderTests.swift` |
| MENU-RUN-1 | `host-menu-run` | `apps/HostMacTests/HostMenuCommandTests.swift` |
| MENU-RUN-1 | `client-menu-run-once`, `client-menu-not-ready`, `client-menu-drag-lock` | `apps/ClientAppleTests/ClientMenuCommandTests.swift` |
| MENU-GATE-1 | `gated-action-blocked`, `gated-action-release` | `Tests/InputEngineTests/GatedActionTests.swift` |
| MENU-GATE-1 | `host-menu-blocked`, `host-menu-stale`, `host-menu-send` | `apps/HostMacTests/HostMenuCommandTests.swift` |
| MENU-GATE-1 | `client-menu-blocked`, `client-menu-clears`, `client-menu-queue` | `apps/ClientAppleTests/ClientMenuCommandTests.swift` |
| MENU-SLOW-1 | `menu-search-limits`, `menu-search-refusals` | `Tests/AccessibilityReaderTests/AccessibilityReaderTests.swift` |
| MENU-SLOW-1 | `host-menu-newest`, `host-menu-password` | `apps/HostMacTests/HostMenuCommandTests.swift` |
| MENU-SLOW-1 | `client-menu-newest`, `client-menu-no-answer`, `client-menu-password` | `apps/ClientAppleTests/ClientMenuCommandTests.swift` |
| MENU-KEEP-1 | `client-menu-kept`, `client-menu-kept-blocked`, `client-menu-kept-off`, `client-menu-kept-silent`, `client-menu-kept-typing` | `apps/ClientAppleTests/ClientMenuCommandTests.swift` |
| MENU-KEEP-1 | `menu-exact-path` | `Tests/AccessibilityReaderTests/AccessibilityReaderTests.swift` |
| MENU-RECENT-1 | `client-menu-recent`, `client-menu-recent-lock`, `client-menu-start-page`, `client-menu-sent` | `apps/ClientAppleTests/ClientMenuCommandTests+Start.swift` |
| MENU-RECENT-1 | `commands-empty-keyboard` | `apps/ClientAppleUITests/SessionMomentsUITests.swift` |
| MENU-WIRE-1 | `menu-command-wire`, `menu-command-limits`, `menu-command-direction` | `Tests/CoreProtocolTests/MenuCommandProtocolTests.swift` |

## Walk on a real Mac

| Step | Action | Expected |
|---|---|---|
| 1 | Run 10 commands in 3 apps, one of them in a submenu. | Each command runs one time. |
| 2 | Run Print or Export, which open a dialog. | The dialog opens. The phone can say to look at the Mac. |
| 3 | Search the title of a page from the history of Safari and of one other browser. | The list does not show it. |
| 4 | Keep a command, restart the phone app and open the Mac app of the command. | The key is in the bar and runs the command. |
| 5 | Lock the Mac and tap a kept key. | No command runs, and the phone says that the Mac is locked. |
| 6 | Turn on VoiceOver and select a kept key in the bar. Then open Commands and use Remove Key. | VoiceOver reads the command and its menu, and the key goes away. |

## Formal model

- `formal/KeptCommandCheck.tla` has the questions for the kept and the recent commands. The phone asks one question at a time, and a question never stops a typed search.

`formal/HostInputSafety.tla` has a prepared press. TLC finds 624 states and no error. A press with no gate breaks `NoInjectionWhenBlocked`.
