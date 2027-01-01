# B20/S4 Own Keys Contract

This document gives the rules for the keys that a person puts in the Shortcut Bar (`#252`).
The plan in `docs/plans/vetro-v1/B20.md` holds the decision.

## Lists

- A key is a preset, a Menu Command or an own shortcut (`ShortcutBarKey`).
- There is one ordered list for each Mac app and one list for other apps (`ShortcutBarKeys`).
- An app with its own list shows it. A known app shows its default keys. Each other app shows the list for other apps.
- The first change for an app copies the shown keys into its own list. A new key goes first, and no key is there two times.
- An empty list stays empty. Reset Keys asks one question and then brings the default keys back.
- The lists belong to one paired Mac. They stay on the device, and Remove Mac deletes them.
- The kept commands of an older app version move into the lists one time, before the keys of their app.
- One damaged entry drops out alone.

## Bar

- The keys come first, and Copy is the first default key. Passwords comes before the keys only while a password field asks, and after them at other times. The last item shows the name of the keys and a pencil. One tap opens the editor. Commands finds Edit Shortcut Bar too.
- The bar and its keys are there before the Mac names its front app. The bar is on for a person who made no choice. A saved choice stays, also after an update.
- An older Mac app has no Menu Commands. Then the bar hides these keys, and they stay saved.
- With View Only, a key sends nothing, and the reason shows.
- A key does what its signs say on each layout of the Mac. Undo is Command-Z in French and in German too (`b20-s4-typing-contract.md`).

## Editor

- The editor is a sheet with This App and Other Apps. It stays with its app when another app comes to the front. When it opens before the Mac names an app, it takes the first one.
- The minus removes a key. A long press moves it. VoiceOver has Move Up and Move Down.
- A tap on an own shortcut opens it for a change. New Shortcut and the missing presets are under Add a Key.
- A pin in Commands puts a Menu Command into the list of its app. The editor says so only for This App, and only when the Mac knows menu search.
- App Lock and the end of the Session close the editor.
- The two lists have one row height. The space between the cards is the same as on the other pages.

## New shortcut

- A person builds the shortcut on the Mac keys of the sheet, or presses it on a hardware keyboard. No key reaches the Mac.
- A modifier turns on and off. Another key replaces the one before. A key that needs Shift adds Shift, and this Shift goes away with the key.
- Keys with no Mac key code are off. Caps Lock is not part of a shortcut.
- A hardware key with a letter or a mark records that sign. The key A of a French keyboard records A. A digit key records its digit.
- Shift with a mark records the second mark of the key. Command, Shift and the comma key record `⌘?` on a French keyboard and `⌘;` on a German one. Shift stays with a letter, a digit and a key with Option.
- The name is optional and has 40 characters or fewer. With no name, the bar shows the signs of the keys.
- Save Key also turns the bar on.

## Limits

- iPadOS keeps some shortcuts of a hardware keyboard for itself. The Mac keys of the sheet can record each of them.
- An earlier pre-release saved the position of a hardware key, and this version reads the saved key as a sign. So a shortcut from a hardware keyboard with a different layout can now send a different letter. `⌘Z` of a French keyboard from that time sends `⌘W`, which can close a tab or a window. The key in the Shortcut Bar shows the signs that it sends, here `⌘W`, also below a name. When the signs are wrong, remove the shortcut and record it again.
- Control with an arrow and Command Tab need a test on a real Mac, because the modifiers go with the key.
- A hardware key with a sign that the Mac keys do not have, such as `ö`, records the US sign of its position. The sheet shows this sign, and the key sends it. A sign that a US keyboard has above a digit, such as `$`, does the same.
- Some layouts give only the first mark of a key while Command and Shift are down. The tables of iOS for Spanish, Swedish and Swiss keyboards do this. The recorder then keeps Shift with the first mark, so the sheet can show a different sign. The German table has `/` for Command, Shift and `ß`, and the recorder then records `⌘/`. The Mac keys of the sheet record the correct sign. This needs a test with a real keyboard.

## Acceptance criteria

- Given a front app, then its own keys show, and the keys for other apps show when it has none. The first key needs no scroll [criterion:OWN-KEYS-1].
- Given the editor, then a person adds, removes, moves and resets the keys of one list only [criterion:OWN-KEYS-2].
- Given a recorded shortcut with a name, then the key sends that shortcut to the Mac one time. Given a hardware key of a different layout, then the shortcut has the sign of that key [criterion:OWN-KEYS-3].
- Given no choice, then the bar is on. Given the next Session, then the bar and its keys are the same [criterion:OWN-KEYS-4].
- Given the editor over a Session, then the Mac gets no key [criterion:OWN-KEYS-5].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| OWN-KEYS-1 | `shortcut-keys-for-app` | `apps/ClientAppleTests/ShortcutBarKeysTests.swift` |
| OWN-KEYS-1 | `shortcut-pin-one-list`, `shortcut-bar-older-mac`, `shortcut-bar-first-key` | `apps/ClientAppleTests/ShortcutBarSessionTests.swift` |
| OWN-KEYS-1 | `shortcut-bar-first-key-hit` | `apps/ClientAppleUITests/SessionPlacesUITests.swift` |
| OWN-KEYS-2 | `shortcut-keys-edit`, `shortcut-keys-no-change`, `shortcut-keys-reset` | `apps/ClientAppleTests/ShortcutBarKeysTests.swift` |
| OWN-KEYS-2 | `shortcut-editor-shown`, `shortcut-recorder-landscape`, `shortcut-editor-first-app`, `shortcut-editor-pin-sentence` | `apps/ClientAppleTests/ShortcutBarSessionTests.swift` |
| OWN-KEYS-2 | `shortcut-editor-spacing` | `apps/ClientAppleTests/KitListTests.swift` |
| OWN-KEYS-2 | `shortcut-editor-spoken` | `apps/ClientAppleUITests/ShortcutBarUITests.swift` |
| OWN-KEYS-3 | `shortcut-recording-screen-keys`, `shortcut-recording-hardware`, `shortcut-recording-layout`, `shortcut-recording-shifted-mark`, `shortcut-recording-shift-stays`, `shortcut-legend` | `apps/ClientAppleTests/ShortcutBarKeysTests.swift` |
| OWN-KEYS-3 | `recorded-mark-layout` | `Tests/InputEngineTests/MacKeyLayoutTests.swift` |
| OWN-KEYS-3 | `own-shortcut-sends` | `apps/ClientAppleTests/ShortcutBarSessionTests.swift` |
| OWN-KEYS-3 | `shortcut-recorder-saves` | `apps/ClientAppleUITests/ShortcutBarUITests.swift` |
| OWN-KEYS-4 | `shortcut-keys-saved`, `shortcut-keys-from-pins`, `shortcut-keys-damaged-entry` | `apps/ClientAppleTests/ShortcutBarKeysTests.swift` |
| OWN-KEYS-4 | `shortcut-bar-next-session`, `shortcut-bar-on-at-first` | `apps/ClientAppleTests/ShortcutBarSessionTests.swift` |
| OWN-KEYS-5 | `shortcut-editor-over-session`, `shortcut-editor-surface-launch` | `apps/ClientAppleTests/ShortcutBarSessionTests.swift` |
