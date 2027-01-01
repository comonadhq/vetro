# B20/S9 Function Search Contract

This document gives the list of the functions in the code, the search over it and the reason of a function that cannot work (`#262`, `#240`).
`docs/reference/b20-s8-function-homes-contract.md` gives the place of each function.

## List

- `VetroFunction` holds the place, the name, the sentence, the symbol and the search words of each function (`apps/ClientApple/UI/Functions/VetroFunction.swift`).
- `FunctionRow`, `FunctionSwitch` and `VetroAction` take their texts from the list, so one name and one sentence exist for each function.
- `home(_:)` marks the one control of a function. `FunctionHomeAudit` reads the interface sources and counts the marks (`apps/ClientAppleTests/FunctionHomeAudit.swift`).
- The audit fails for a second mark and for a function with no mark. It also fails for a mark in the file of another place.
- Each function names its start call in `FunctionStart`. The audit fails for a start call in a second file and for a start call that is in no file. It also fails for a switch with no sentence, because only `FunctionRows.swift` can hold a `Toggle`. The check circle of a list (`KitCheckRow.swift`) speaks as a switch to VoiceOver, and it is not a function.
- `WorkspaceRootView+Commands.swift` holds the search rows. The audit does not count them, because a search row is not a home.

Add a function in four steps:

1. Add its `VetroFunction` to one of the three files in `apps/ClientApple/UI/Functions/`, and to the array of its group.
2. Give it a `need` when it cannot always work. `FunctionNeed` holds one small rule for each need.
3. Put its control in one place, with `FunctionRow`, `FunctionSwitch`, `VetroAction` or `home(_:)`.
4. Add its start call to `FunctionStart` in the audit, and its texts in nine languages. Two functions never have the same name in a language.

## Search

- With no Session, the field is on the first screen (`FirstScreenSearchField`). It is at the bottom of the list, and at the top of the sidebar on an iPad. In a Session, the field is in Commands. Both use `FunctionResults`. Settings has no field.
- With no paired Mac, the first screen has no field, because Scan the Code is the one next step.
- Each function shows one time. When it belongs to one Mac and more than one Mac is paired, a tap asks which Mac.
- The results have three parts. The first part holds the functions that work now. The second part, During a Session, holds the functions that open a Mac first. The third part, Not Available Now, holds the functions that cannot work.
- With no Session, the results have no Switch Mac, because there is no Session to end.
- A function whose full name is the text comes first in the first part, whatever its state is.
- In each part, a name that starts with the text comes first, then a name with all words, then a function whose search words match. Functions that remove something come last.
- During a Session has one sentence below its header. VoiceOver says it for each row.
- A tap opens the place of the function. The page scrolls to the control, marks it for one second and moves VoiceOver to it.
- The mark shows one time. When the person goes back or opens the page again, it does not return. A mark whose control is not on the screen ends after four seconds.
- The controls of the fan and of its list show the same mark.
- In Commands, a function with an action runs at the tap. Each other function opens its place.
- Commands shows three functions at most, because the menu commands of the Mac are its first purpose. Commands and Keep as Key are not in its results.
- Return opens nothing.
- The word on the first screen stays after Cancel and after a failed connection. A Session clears it (`WorkspaceRootView`).
- No letter shows behind or below a search field. The page fades to its color above the field, and it stays plain from there to the bottom edge (`KitBottomEdge`).
- Each other lower bar with a button has the same edge. This Mac has no bar with a button. Its page fades only while more tiles follow. On an iPhone on its side, the bar of the plan page has the plain color and no fade.

## Functions that cannot work

- `FunctionBlock` gives one reason and one next step (`apps/ClientApple/UI/Functions/FunctionBlock.swift`). `VetroFunction.block(_:mac:)` is a pure rule over `FunctionFacts`.
- The function stays in its place and is dim. A tap starts nothing.
- `Only This Display` and `Black Screens` are exceptions, because the Mac app does not offer them yet. With no offer from the Mac, no page and no search shows them.
- `docs/reference/b20-s5-only-this-display-contract.md` and `docs/reference/b22-s4-black-screens-contract.md` hold their rules. The search in Vetro for Mac leaves out `Black Screens` in the same way.
- This Mac shows each reason one time below the tiles, with the names of the functions. The page Care shows the reason in the row of each function.
- The reasons of a blocked Mac are the texts of `InputBlockReason`. For a locked Mac that this iPhone can unlock, the next step is to go back to the Mac picture and tap Unlock.
- In Controls, Split View stays and is dim when the screen is too low. Controls shows the next step below it, and VoiceOver reads the reason and the next step. Commands shows both.
- While a file is on its way, This Mac shows Cancel Transfer in the place of Send File.
- Unlock Mac is off on an iPad, also with no Session. On an iPhone, a message says when the Mac is not locked, and it ends when the Mac locks. With an older Mac app, the message says only that the app is too old.
- A locked Mac reports only the lock. When its input is also off, the phone cannot see if View-Only or a missing permission stops it. The reason is then View-Only.

## Limits

- The build has no permission for multicast from Apple yet (`#103`), so the search does not find Wake Mac.

## Acceptance criteria

- Given the list, then each function has 1 place, and a second place fails a test [criterion:FIND-1].
- Given the name of a function that the screen offers, then a search finds it first and opens its place [criterion:FIND-2].
- Given more than one Mac, then each function has 1 result, and a tap asks which Mac [criterion:FIND-3].
- Given a function that cannot work, then its place gives the exact reason and 1 next step, and a tap sends nothing [criterion:FIND-4].
- Given a page that scrolls below a search field, then the light behind and below the field differs by less than 4 percent [criterion:FIND-5].
- Given each text size, then the symbols of a search field stay inside the field [criterion:FIND-6].
- Given a page that scrolls below another lower bar, then the light below its button differs by less than 4 percent [criterion:FIND-7].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| FIND-1 | `function-one-home` | `apps/ClientAppleTests/VetroFunctionTests.swift` |
| FIND-1 | `settings-rows` | `apps/ClientAppleTests/SettingsIndexTests.swift` |
| FIND-2 | `function-search-home`, `function-search-order`, `function-names`, `clipboard-old-names` | `apps/ClientAppleTests/VetroFunctionTests.swift` |
| FIND-2 | `function-page-opens`, `function-mark-ends`, `function-mark-controls` | `apps/ClientAppleTests/VetroFunctionTests.swift` |
| FIND-2 | `mac-care-link` | `apps/ClientAppleTests/FunctionHomesTests.swift` |
| FIND-2 | `first-screen-search-opens`, `commands-open-homes` | `apps/ClientAppleUITests/FunctionHomesUITests.swift` |
| FIND-2 | `first-screen-word` | `apps/ClientAppleTests/MacSwitchTests+Answers.swift` |
| FIND-2 | `plan-restore-link` | `apps/ClientAppleTests/PaymentPageTests.swift` |
| FIND-3 | `function-search-macs` | `apps/ClientAppleTests/VetroFunctionTests.swift` |
| FIND-4 | `tool-blocks`, `display-blocks`, `unlock-blocks`, `device-blocks`, `wake-blocks` | `apps/ClientAppleTests/FunctionBlockTests.swift` |
| FIND-4 | `function-stays` | `apps/ClientAppleTests/VetroFunctionTests.swift` |
| FIND-4 | `unlock-open-mac` | `apps/ClientAppleTests/OpenWindowTests.swift` |
| FIND-4 | `view-only-keeps-tools` | `apps/ClientAppleUITests/FunctionHomesUITests.swift` |
| FIND-5 | `search-field-edge` | `apps/ClientAppleUITests/SearchFieldEdgeUITests.swift` |
| FIND-6 | `search-field-symbols` | `apps/ClientAppleTests/KitSearchFieldTests.swift` |
| FIND-7 | `lower-bar-edge` | `apps/ClientAppleUITests/SearchFieldEdgeUITests.swift` |
| FIND-7 | `mac-panel-soft-edge` | `apps/ClientAppleTests/MacPanelMessageTests.swift` |
