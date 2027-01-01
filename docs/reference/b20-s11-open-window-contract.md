# B20/S11 Open Window Contract

This document gives the windows on the first screen (`#240`). It also gives the one tap that opens a window, a function or the menus of a Mac.

## Windows on the first screen

- The card of a Mac shows up to 4 windows of its last Session, each with its title and its app (`RecentWindows.shown`).
- The app in front comes first, and each app has a row before an app has a second row.
- The list stays in memory for 5 minutes after the end of the Session, also during a Session with another Mac. It never goes to the widget or to a file. A suspended app deletes an old list when it starts again.
- The end of a Pairing deletes the list of that Mac.
- The search of the first screen finds each window of the list, also a window with no row.

## Requests for the list

- The phone asks when This Mac opens (`WorkspaceStore.askForRecentWindows()`). It also asks 1 second after the start of a Session or after a new app comes to the front. The block of the Mac arrives before the first request.
- It does not ask while the Windows sheet or a display request is open.
- It does not ask for a locked Mac, for a Mac with stopped sharing or for a Mac with no permission for the screen. On such a Mac, a request can open a macOS prompt again and again. Only the first request for a window that a person taps goes out at once.
- The rows of the Windows sheet wait for the new list, because the Mac refuses a row of an old list.

## One tap

- Each tap that opens something on the first screen ends in `WorkspaceStore.openMac(_:at:)`. On an iPad, a tap on a Mac in the sidebar only selects it (`docs/reference/b20-s15-ipad-first-screen-contract.md`). `MacTarget` names the desktop, a window, a function or a word for the menus.
- The target holds the token of its own connection. A cancelled tap has no effect on the next Session.
- A second connection replaces the connection that waits.
- A window opens in the new list of the Mac by its window number and its process number.
- With no such window, the person sees the desktop. The saved Vetro Display returns with the front window (`b20-s2-device-display-contract.md`). A message says that the Mac does not show the window now, because it can be closed, minimized or in another Space. VoiceOver speaks the message.
- When the Mac shares nothing or has no permission for the screen, the wait ends, and the message of the Mac gives the reason. While the Mac still waits for its first picture, the tap stays, and the window opens from the first list.
- On a locked Mac, the window opens one time after the unlock. This holds also for an unlock from the phone with App Lock on. When the link drops before that, the tap stays for the Session after the reconnection. An end with no reconnection also ends the wait.
- Another request of the person for a display or a window ends the wait. The start of Fit to iPhone ends it too, and a late list has no effect. App Lock ends it also, and nothing opens behind the lock page. The saved Vetro Display then returns when the Mac has a window for it.
- A function of the Session opens its place after the connection. It starts nothing. A page that the person opens during the connection wins. With more than one Mac, the row asks which Mac.
- Search the Mac menus opens Commands with the same word. It also asks which Mac.

## Limits

- The end of the lock comes with feature bit 13. With an older Mac app, the person opens the window in Windows after the unlock.
- A wide window has small text on an iPhone. With Vetro Display on, a tap on its name in Windows moves it to that display and gives it a readable size.
- The list carries no screenshot. With bit 40 the phone asks for up to 24 app icons from the current list. Each app needs one icon. The Mac reads its static icon from the app bundle and checks the window and the permission again before it sends the icon.
- While the icons load or on an older Mac, each row shows the initials of its app. A title that matches the app name needs no second line. The phone holds the icons in memory with the list for that Mac.
- No person opened a covered, a closed and a locked window on a real Mac yet.

## Acceptance criteria

- Given a Session in the last 5 minutes, then the card shows up to 4 windows, and the search finds each of them [criterion:WINDOW-1].
- Given a tap on a window, then the Session opens on that window in 1 tap [criterion:WINDOW-2].
- Given a window that the Mac does not show, then the person sees the desktop and the reason [criterion:WINDOW-3].
- Given a locked Mac, then the window opens 1 time after the unlock [criterion:WINDOW-4].
- Given a cancelled tap or a second tap, then only the last request has an effect [criterion:WINDOW-5].
- Given a removed Pairing or 5 minutes, then the phone holds 0 titles [criterion:WINDOW-6].
- Given a visible window, then its row shows the app icon or its initials. A late icon from an old list or a locked Mac has no effect [criterion:WINDOW-7].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| WINDOW-1 | `recent-windows-four`, `recent-windows-requests`, `first-screen-search-windows` | `apps/ClientAppleTests/RecentWindowTests.swift` |
| WINDOW-1 | `first-screen-windows` | `apps/ClientAppleUITests/FunctionHomesUITests.swift` |
| WINDOW-2 | `open-window-exact`, `open-window-two-lists`, `open-function-after-connect` | `apps/ClientAppleTests/OpenWindowTests.swift` |
| WINDOW-3 | `open-window-closed`, `open-window-blocked`, `open-window-no-picture`, `open-window-refused-picture`, `open-window-late-picture` | `apps/ClientAppleTests/OpenWindowTests.swift` |
| WINDOW-4 | `open-window-locked`, `open-window-phone-unlock`, `open-window-lost-link`, `open-window-second-drop` | `apps/ClientAppleTests/OpenWindowTests.swift` |
| WINDOW-5 | `open-window-token`, `connect-tap-replaces`, `open-window-other-request`, `open-window-app-lock`, `open-window-lock-display`, `open-window-real-end`, `open-function-one-page` | `apps/ClientAppleTests/OpenWindowTests.swift` |
| WINDOW-6 | `recent-windows-expire`, `recent-windows-other-mac`, `recent-windows-forget`, `recent-windows-other-wait` | `apps/ClientAppleTests/RecentWindowTests.swift` |
| WINDOW-7 | `windows-icons-wire` | `Tests/CoreProtocolTests/WindowsProtocolTests.swift` |
| WINDOW-7 | `host-window-icon` | `apps/HostMacTests/WindowIconTests.swift` |
| WINDOW-7 | `client-window-icons`, `client-window-icon-late`, `client-window-icon-fallback` | `apps/ClientAppleTests/WindowIconTests.swift` |

`formal/OpenWindow.tla` holds the tap, the token, the lock and the list.
