# B20/S15 First Screen on iPad Contract

This document gives the first screen on an iPad and an open iPhone Duo (`#262`).

## Two columns

- A wide iPad window and the open iPhone Duo show a sidebar beside the selected Mac. The sidebar is always at the left, and the page of the Mac is at the right. Left-Handed Controls does not move them.
- A vertical fold separates the columns, and the sidebar has the left half. With a horizontal fold, the Mac is above the fold and the controls are below it.
- Narrow windows, the cover and other iPhones show one list. In landscape, Settings, Notifications and Add Mac stay beside the list.
- The sidebar holds the Macs with their states, Settings, Notifications, Add Mac and the search. It also holds the filter of the groups and the Macs that this device found on the network.
- With no paired Mac, a wide iPad window shows the first steps and Scan the Code together in the middle. A window that is wider than high shows them in two columns. The open iPhone Duo, a narrow window and the largest text sizes keep one column with the button at the bottom.
- The selected Mac stays the same when the person closes and opens the phone.
- VoiceOver reads the sidebar before the page of the Mac.

## The Mac that shows

- `WorkspaceStore.shownMac` is the one rule. The Mac that the person tapped shows. At the start of the app, the Mac of the last Session shows.
- Each connection selects its Mac at once, also from a widget or from a window in the search. The progress, Cancel and an error thus show on the page of this Mac. After the end of a Session, the page of its Mac shows.
- A removed Mac gives its place to the Mac of the last Session, and then to the first Mac of the list.
- A group filters only the list. The selected Mac stays on the page, also after a change of its group. A widget of a group selects the last used Mac of this group.
- A tap in the sidebar selects a Mac. It never connects, and it does not stop a connection that waits. It deletes an error text, but not a card.
- A tap on a Mac wins over the start of `docs/reference/b20-s12-start-contract.md`.
- When a narrow window becomes wide, an open Mac Details sheet stays, and the page behind it shows the same Mac.

## The page of a Mac

- The top holds the icon, the name and the state at the left, and Connect at the right in the same row. It stays at the top while the page scrolls. At the largest text sizes, it scrolls with the page. When the name and the button do not fit in one row, the button goes below the name.
- When the Mac needs Cloudflare, the button is Cloudflare Sign-In.
- The last windows are large cards below the top. A tap opens the window, as on the iPhone.
- The other parts are the same as in Mac Details, because both use `MacDetailsSections`. A wide page has two columns.
- The ways to the Mac are on the page, and the check starts when the page shows. Cloudflare Sign-In and Use This Mac from Anywhere open as sheets over the page. `WorkspacePage` names them, so App Lock closes them. After the unlock, the page opens again (`docs/reference/privacy-level-contract.md`).
- Some pages open over another page, for example Gestures over Settings. App Lock closes them together with the lower page, also while they still open. So they keep the plain form of iOS. Only the lower page opens again after the unlock.
- During a Session, Mac Details opens as a sheet, as on the iPhone.

## Cards

- `FirstScreenNotice` names each card, and `WorkspaceStore.notices(onPageOf:)` gives its place. A card that names a paired Mac shows only on the page of this Mac. Each other card shows on the page that is open.
- The card is below Connect and above the windows. It has no Connect Again, because Connect is there. When Connect is Cloudflare Sign-In, the card has no second Cloudflare Sign-In. Each other button and the close button stay.
- The row and the page of a Mac say Waking or Connecting during this work, also in the results of the search.
- When the card is on a page that does not show, the row of its Mac has an orange mark. VoiceOver reads "Has a message" with the row. When a Session ends for such a Mac, VoiceOver reads the sentence once, with the name of the Mac.
- A group keeps the row of a Mac with a card in the list (`macsInTheSidebar`).
- A tap on another Mac keeps the card. A tap on the marked row shows it.
- In one column, the card of an ended Session is in the card of its Mac (`noticesInCard(of:)`). Cancel of a wake or of a connection is there too. Each other card shows above the list (`noticesAboveTheList(of:)`).
- When the search or a group hides the Mac, its card shows above the list. So each card shows one time.

## Search

- The results show in the sidebar. A tap on a Mac selects it.
- A tap on a function of one Mac selects this Mac and marks the row on the page. No sheet opens.
- The iPhone and the iPad use `KitSearchField`. The search of iOS needs half a second to open. When App Lock takes its screen away in this time, iOS stops the app. A lint rule keeps it out of the app.
- Escape leaves the search, and the word stays.

## Keyboard

- The Return key connects to the Mac that shows.
- Return does nothing in the search, below an open sheet and during a question on the page (`WorkspaceStore.takesReturn(isTyping:isAsking:)`).

## Limits

- The interface tests of the sidebar need an iPad simulator. The gates use an iPhone simulator, so they skip these tests.
- No person used the screen on a real iPad with a keyboard yet. The test tool cannot press Escape, so no test holds it.

## Acceptance criteria

- Given two Macs, then the list is left of the page, for each hand. The Mac of the last Session shows at the start, and 1 tap shows the other Mac. The text of its row has a contrast of 4.5 or more [criterion:PAD-1].
- Given a narrow window, then the list of the iPhone shows [criterion:PAD-2].
- Given the Return key, then Vetro connects only to the Mac that shows [criterion:PAD-3].
- Given a function of one Mac in the search, then its Mac shows, and 0 sheets open [criterion:PAD-4].
- Given the largest text size, then the name, Connect and each window keep whole words. The dot of a state is on its first line [criterion:PAD-5].
- Given VoiceOver, then the sidebar and the page have 0 audit issues at 2 text sizes [criterion:PAD-6].

- Given a card of one Mac, then it shows only on the page of this Mac, and another tap keeps it. The row of this Mac has a mark while the card is on another page. In one column, the card is in the card of its Mac, and it shows 1 time [criterion:PAD-7].
- Given a Mac that gives no answer, is out of reach or has no network, then its page says Ready 0 times. Only an answer makes a way work [criterion:PAD-8].
- Given a wait for the network, then no request for this Mac ends the wait or starts a try. Its button, row and windows are off. When the network returns, 1 try starts. The blurred page of a lost Session has no row and no Connect button [criterion:PAD-9].
- Given an unfinished file or a Mac to return to, then the page of each Mac shows it [criterion:PAD-10].
- Given a page that still opens, when it closes or App Lock starts, then it is gone at the end of its opening. The person can be in the search at the same time. A page over that page is gone too [criterion:PAD-11].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| PAD-1 | `ipad-shown-mac`, `ipad-help-mac`, `ipad-problem-place`, `ipad-group`, `ipad-icon`, `ipad-widget-mac`, `ipad-list-left`, `ipad-list-fold` | `apps/ClientAppleTests/SidebarTests.swift` |
| PAD-1 | `ipad-selected-row` | `apps/ClientAppleUITests/SidebarUITests.swift` |
| PAD-2 | `ipad-narrow-window` | `apps/ClientAppleTests/SidebarTests.swift` |
| PAD-3 | `ipad-return-rule` | `apps/ClientAppleTests/SidebarTests.swift` |
| PAD-3 | `ipad-return` | `apps/ClientAppleTests/ReturnKeyTests.swift` |
| PAD-3 | `ipad-tap-selects` | `apps/ClientAppleUITests/SidebarUITests.swift` |
| PAD-4 | `ipad-search-shows-mac` | `apps/ClientAppleUITests/SidebarUITests.swift` |
| PAD-5 | `ipad-page-words` | `apps/ClientAppleTests/SidebarTests.swift` |
| PAD-6 | `ipad-voiceover` | `apps/ClientAppleUITests/SidebarUITests.swift` |
| PAD-7 | `ipad-card-place`, `ipad-card-kept` | `apps/ClientAppleTests/SidebarTests.swift` |
| PAD-7 | `ipad-card-mark`, `ipad-card-connect` | `apps/ClientAppleUITests/SidebarUITests.swift` |
| PAD-7 | `card-in-its-mac`, `ipad-card-sign-in` | `apps/ClientAppleTests/EndCardTests.swift` |
| PAD-8 | `mac-reach-state` | `apps/ClientAppleTests/MacPageStateTests.swift` |
| PAD-5 | `mac-state-dot` | `apps/ClientAppleTests/MacPageStateTests.swift` |
| PAD-9 | `mac-connect-waits`, `mac-connect-other` | `apps/ClientAppleTests/MacPageStateTests.swift` |
| PAD-10 | `ipad-any-page` | `apps/ClientAppleTests/MacPageStateTests.swift` |
| PAD-11 | `lock-closes-opening-page`, `opening-page-closes`, `lock-closes-upper-page` | `apps/ClientAppleTests/OpeningPageTests.swift` |

`formal/ShownMac.tla` holds the tap, the widget, the Return key, the removal and the card.
