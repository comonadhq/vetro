# B20/S4 Typing Contract

This document gives the rules for the keyboard of the phone and for the keyboard that opens by itself (`#160`, `#253`).
The plan in `docs/plans/vetro-v1/B20.md` holds the decisions. "Phone keyboard" means the keyboard that iOS or iPadOS provides.

## Two keyboards

- A person has two keyboards for one place on the screen: the Mac keys and the phone keyboard (`KeyboardKind`).
- The Keyboard tool opens and closes the last used one. A round button above the V button changes between them with 1 tap (`KeyboardSwapButton`).
- Each Mac keeps its own last keyboard and its own iOS language. A setup from an older version opens the Mac keys.
- The phone keyboard shows only when the Mac accepts input. With View-Only or a locked Mac, the Mac keys take its place and the banner gives the reason.
- In a password field, the password bar takes the text above the phone keyboard (ADR 0023). Its field is a secure field of iOS, so iOS does not learn the password. An older Mac app gives a block for the field. The Mac keys then take the place of the phone keyboard.
- The hide key of an iPad keyboard closes it for the current field. A keyboard that starts to float stays open. The layout guide of UIKit shows if a keyboard is still on the screen.
- A hardware keyboard sends key presses. The phone keyboard does not show with it.
- A change of the keyboard first sends the open composition. Then each held key goes up.

## Text

- `PhoneKeyboardText` compares the text on the phone with the text that the Mac has. It gives Delete presses, text and Return presses.
- A Delete press on the Mac removes one mark in scripts such as Thai, Hindi and Arabic, and one visible character in the others. `TypedText.deleteUnits` counts in the same way.
- The Deletes and the text of one change are one event. They arrive together or not at all.
- One event removes at most 1024 characters (`InputEvent.maxTypedDeletes`), so that one message cannot hold the Mac for long. The phone sends a longer correction as more events, one directly after the other. First go the events with only a count, and then the text with the rest of the count. Only such a correction can stop in the middle, for example when the connection ends at that moment.
- An address bar can show a selected completion after the text. In a field with one line, a change first puts a thin space over the completion. The thin space is its own event. The change then removes it with one more Delete.
- The same applies when a Korean syllable changes after its pause, and when more than one character goes away with no new text. For these two, the Mac must first say that text is selected. A field that takes no thin space then loses no character. A Delete of one character with no new text stays one key press.
- Marked text goes to the Mac one time, when the person commits it. A bubble above the keys shows it until then.
- The Korean keyboard of iOS replaces letters and does not mark them. The last syllable waits for the next one, for another key or for 0.6 seconds. After a Delete, nothing waits.
- Before a tap on a modifier, the waiting text goes to the Mac. The modifier then changes only the next key. A composition stays open while Shift is active.
- A sheet, a panel for an answer, a menu command, a hardware keyboard and a phone app in the background first send the open composition. App Lock does not drop it.
- Return, a Delete of one character, Tab, Esc and the arrows are key presses. A Delete with a modifier is always one key press. A slide on the Space bar of iOS moves the text cursor of the Mac with arrow presses.
- A tapped Control, Option or Command and one letter, Return or Space make a shortcut. iOS shows Latin letters in that time.
- The text on the phone starts again after a click, an arrow, Return, a shortcut, a paste, dictated text and a new field. A Delete with a modifier does the same. A late correction cannot change text at a new place.
- The start of the text is a comma and a space. The person never sees it. So Delete always works, and iOS adds no capital in the middle of a sentence.
- Correction and capitals follow iOS. They are off in fields with one line, in Terminal, in Xcode and in code editors. Two spaces stay two spaces there.
- Curly quotes, long dashes, grey predictions and Writing Tools are off, because the Mac app decides about them.

## Text on the wire

- `InputEvent` tag 8 (`typedText`) holds a delete count of 2 bytes and at most 4096 bytes of text. It keeps line breaks. The Host removes each hidden key character (`TypedText.clean`).
- An empty text is valid only with a count above 0. The codec refuses it with a count of 0, and it refuses a count above 1024.
- The Host checks one time if it accepts input. Then it posts all Delete presses and the text. When a text needs more than one event, only the first event with text has a count.
- One Mac text event holds at most 20 UTF-16 units. It never cuts a visible character.
- A line break is never at the start of a longer event, because macOS drops the text after it. A line break behind a letter is text and not a Return press.
- A blank line or a tab at the end of an event moves to the next event with the letter before it. Only a run of more than 19 line breaks still gives Return presses.
- `ControlMessage` tag 56 (`textFocus`) gives a field number and the place of the text cursor. It also has one bit for a field with one line and one bit for selected text. It has no text, no name and no length.
- Both use `ProtocolFeatureSet` bit 15 (`textEntry`). With an older Host, only the Mac keys show.

## Drawn keys and the layout of the Mac

- A drawn key gives the sign on its label. This is so for the Mac keys, the keys of the Shortcut Bar and a shortcut from the phone keyboard. The Client sends the US position of the sign with a mark (`InputEvent` tag 9, `ProtocolFeatureSet` bit 50).
- The Host looks for that sign on the layout that the Mac uses now (`MacKeyLayout`). It presses the key of the sign and adds Shift or Option when the layout needs it. A French 1 needs Shift, and a German `[` needs Option.
- A hardware keyboard and the gamepad send positions (tag 4). A hardware keyboard has the same positions as the layout that the person selected on the Mac, and games read positions.
- A key with no sign keeps its position: Return, Space, Tab, Esc, Delete, the arrows, the function keys and the modifiers. So does a sign that the layout does not have.
- Some layouts give a sign such as `^` or `~` only with a dead key. The Host then presses the dead key and Space.
- A password goes through a different map (`ASCIICapableLayoutMap`), because macOS uses a layout with Latin letters in a password field. There too, a dead key gets a Space, so `^` does not join the next letter. This holds for a password that the person types on the phone, and for the saved password of an unlock or a password prompt.
- When the virtual keyboard fails at the press of a sign, the Host sends that sign as text. When it fails only at the release, the sign is already in the field. The Host then lifts the key and does not send the sign again.
- A shortcut with Command takes the letter that the layout gives with Command. So Command and A is Command-A in French, in Russian and in Dvorak - QWERTY ⌘.
- In a shortcut, Shift with a letter or a digit stays Shift. Shift with a mark gives the second mark of the key. When that mark needs Option, the Host presses the first mark and Shift. Control with a digit gets no added Shift, because macOS finds the numbers of its spaces by their position.
- A layout with no Latin letters keeps all positions while no Command or Control is down. Its own letters also sit on the keys for marks: the Russian letters `б` and `ю` are on the comma and the period. With labels there, a person cannot write these letters.
- A release lifts the key that the press pressed, also when the layout changes between the two. An added modifier is only in the press. The virtual keyboard leaves out a held Shift while a sign needs none, and then it presses Shift again.
- A drawn key and a hardware key can hold the same key of the Mac. That key goes up when the last of the two ends, and at a disconnect it goes up one time.
- An older Host gets the positions of before.

## Text focus on the Mac

- The Host watches only the front app, and only while the phone shows the Session (`HostSessionController+TextFocus.swift`). It does not poll.
- A focus change, a click, a key and a new display each start one read. The Host sends a report only when it is different from the last one.
- The own windows of Vetro for Mac give no field, because macOS answers their reads outside the main thread.
- A field counts when a person can type in it. The text area of a terminal app counts too.
- An app that gives no answer is read again after 0.3, 1 and 3 seconds. The Host does the same while a new window or display has no picture yet, and each of them starts with all three reads. The field of the app before goes away at once.
- A password field gives a report with its number, its place and a mark for a password. It gives no text. During secure input with no known field, the Host reports a password field with no place.
- A phone app with no bit 46 (`passwordTextFocus`) gets the block reason `passwordField` and no field.
- When secure input starts or ends later than the focus, the Host reads again, 3 times at most.
- The end of each block starts one read. So a field from the time of the block is not lost.
- A field that a web page makes again at the same place of the same window keeps its number.
- A field with no visible part on the shown display gives no report. The window of the field cuts its visible part.
- When the phone shows one window, only a field of that window gives a report.
- A text cursor outside the picture gives a report with no place, and the keyboard stays.
- The Host never turns on the screen reader mode of an app.

## Automatic keyboard

- A new field opens the last used keyboard. When no field has the focus for 0.3 seconds, the form from before returns.
- It waits until no finger, no Pencil, no mouse button, no Click key and no Mac key is down. A drag keeps its item. It waits for the open tools too.
- It waits until 0.25 seconds passed after the last touch, and 0.5 seconds after its start. A new touch starts both times again. The second tap of a double tap then does not hit a key.
- A new field can come before the picture of its display or window. The keyboard then opens with the picture.
- A keyboard that the person opened stays. A keyboard that the person closed stays closed until the next field.
- With a hardware keyboard, the Keyboard tool opens the Mac keys, also when the phone keyboard was the last one.
- For a text field, nothing changes by itself with the setting off, with a hardware keyboard or during dictation. No keyboard opens by itself during a block, behind a sheet or in the `Gamepad` form.
- A password field opens the password bar and the phone keyboard by itself, also with the setting off. The setting is only for text fields. The bar keeps the password out of the text keyboard of iOS, and it offers AutoFill.
- With a hardware keyboard, a password field opens only the bar. The bar does not open during a block or in the `Gamepad` form.
- The password bar does not change the saved form. When the field loses the focus, the bar closes.
- A change of the dictation language does not end dictation here. When dictation ends, the keyboard follows the last report. So it closes when no field has the focus, and it opens for a new field.
- After the form, a field with the focus opens the keyboard. A keyboard that opened by itself closes when its field loses the focus, also in the form.
- After a mouse or a hardware keyboard, only a keyboard of the person comes back. A field with the focus opens it again.
- When the person connects, the first report opens nothing. An automatic reconnect brings back a keyboard that opened by itself. It also opens the keyboard of a field that still waited for it. It stays closed when no field has the focus then.
- The setting is Automatic Keyboard in Settings, Keyboard & Trackpad. It is on for a new person. The phone does not save a keyboard that opened by itself.

## Place of the keys and the picture

- In Split, the picture keeps its size and place at 1x. A zoomed one can be higher (`b20-s1-screen-models-contract.md`). The trackpad is below it, then one row of 10 Mac keys, then the phone keyboard.
- An iPad in landscape has no room for that. There, a trackpad of 120 points sits in the middle of the Mac keys, above the iPad keyboard. It covers the lower part of the picture.
- On a closed foldable, no key, no practice card and no banner is in the covered side.
- The Shortcut Bar keeps its 48 points above the trackpad. When there is no room, it covers the lower part of the picture, and the picture moves. On a phone that is open like a laptop, it stays above the key row when the trackpad does not fit.
- In Full on an iPhone in portrait, the layout is that of Split when 160 points or more stay free above the row of keys. Else only the row of keys shows. A picture that fits above the keys sits there. A larger one keeps its size and moves.
- On a phone that is open like a book, the row of keys goes over the lower part of the picture. The picture then moves as in Full.
- The bubble of an open composition sits 8 points above the keys. The picture leaves room for it.
- While a person types, the picture moves so that the text cursor of the Mac stays visible. It makes the smallest move that shows the cursor. After a pointer move, it follows the pointer again. With no place from the Mac, it follows the pointer.
- After a touch on the picture, the picture stays until the next key or the next field. A pinch does not jump back.
- While one finger moves the pointer, the arrows become one Click key. It clicks and drags in the same way as Space on the Mac keys.
- VoiceOver finds the text input only while the phone keyboard is open. It reads the text with no hidden start.
- No keyboard changes the size of the Vetro Display. The size always leaves room for the Mac keys, also when they are closed.

## Limits

- Dictation in the phone keyboard, the time to open and the feel of the 120-point trackpad need a real device.
- A simulator always has a hardware keyboard. The hide key and a floating keyboard of an iPad need a real iPad with no keyboard.
- No test shows a real address bar with the Vietnamese keyboard of iOS.
- A completion that shows later than the report after a key is not known on the phone. A slow syllable then removes only the completion.
- In a field with one line that takes no thin space, a correction with new text can remove one more character.
- Apps that draw their own text give no text cursor. A selection that is out of range also gives none, and it does not count as selected text. The picture then follows the pointer.
- Spotlight and other panels that do not come to the front give no report.
- Fields at the same place in two tabs of one browser window count as one field.
- On a layout with no Latin letters, the drawn keys type by their position. The phone keyboard types each letter there.
- With Option, a sign that needs Option on the Mac gives the sign alone.
- The Host reads the signs of a layout with Caps Lock off. On the layout `French – Numerical`, Caps Lock gives the digits, and Caps Lock with Shift gives the marks. With Caps Lock on there, a drawn `1` types `&`. With Caps Lock off, it types `1`.
- With a Chinese or Japanese input source active on the Mac, that source can take Latin text first.

## Acceptance criteria

- Given the phone keyboard, when a person types "naïve café 😀", then the Mac text field holds exactly that text [criterion:TYPE-TEXT-1].
- Given a composition in Chinese, Japanese or Korean, then the Mac gets the committed characters one time [criterion:TYPE-MARKED-1].
- Given a Mac that refuses input, then the phone sends 0 text, and it gives the reason. The Mac posts no part of a change [criterion:TYPE-REFUSED-1].
- Given a change to the Mac keys, then the phone keyboard hides and 0 keys stay held [criterion:TYPE-SWAP-1].
- Given a text longer than one chunk, then it arrives complete, in order and with its line breaks [criterion:TYPE-LONG-1].
- Given Return, Delete, an arrow or a shortcut, then the Mac gets a key press. Given a drawn sign, then the Mac gets that sign on each layout with Latin letters, and no key stays down. Given a hardware key, then the Mac gets its position. Given a password, then each of its signs arrives alone [criterion:TYPE-KEYS-1].
- Given a focused field, then the Host reports its number and place and no text [criterion:FOCUS-REPORT-1].
- Given a new field, then the last keyboard opens, and at the end of the focus the old form returns [criterion:FOCUS-KEYBOARD-1].
- Given a keyboard that the person closed, then it stays closed until the next field [criterion:FOCUS-KEYBOARD-2].
- Given the setting off, a hardware keyboard or a block, then nothing opens by itself for a text field. A password field with no block opens the password bar in each case [criterion:FOCUS-KEYBOARD-3].
- Given the phone keyboard in each view, then it covers no key and no tool. The text cursor of the Mac stays visible [criterion:TYPE-PLACE-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| TYPE-TEXT-1 | `typed-text-wire`, `typed-text-deletes`, `typed-text-refused` | `Tests/CoreProtocolTests/TextEntryProtocolTests.swift` |
| TYPE-TEXT-1 | `typed-text-clean` | `Tests/CoreProtocolTests/TypedTextTests.swift` |
| TYPE-TEXT-1 | `host-typed-text-exact`, `host-typed-text-one-event`, `host-delete-units` | `apps/HostMacTests/HostTypedTextTests.swift` |
| TYPE-TEXT-1 | `phone-text-change`, `phone-text-marks` | `apps/ClientAppleTests/PhoneKeyboardTextTests.swift` |
| TYPE-TEXT-1 | `phone-keyboard-exact-text`, `phone-keyboard-correction`, `phone-keyboard-two-spaces`, `phone-keyboard-completion` | `apps/ClientAppleTests/PhoneKeyboardInputTests.swift` |
| TYPE-TEXT-1 | `phone-keyboard-whole-correction`, `phone-keyboard-one-event`, `phone-keyboard-dictated-text`, `phone-keyboard-delete-word` | `apps/ClientAppleTests/PhoneKeyboardInputTests+Compositions.swift` |
| TYPE-MARKED-1 | `phone-text-korean`, `phone-text-korean-delete` | `apps/ClientAppleTests/PhoneKeyboardTextTests.swift` |
| TYPE-MARKED-1 | `phone-keyboard-marked-text`, `phone-keyboard-commit-before-click`, `phone-keyboard-new-field` | `apps/ClientAppleTests/PhoneKeyboardInputTests.swift` |
| TYPE-MARKED-1 | `phone-keyboard-slow-syllable`, `phone-keyboard-old-text`, `phone-keyboard-commit-on-leave`, `phone-keyboard-old-text-click`, `phone-keyboard-old-text-shift`, `phone-keyboard-gamepad`, `phone-keyboard-shift-composition`, `phone-keyboard-app-lock` | `apps/ClientAppleTests/PhoneKeyboardInputTests+Compositions.swift` |
| TYPE-MARKED-1 | `phone-keyboard-composition-place` | `apps/ClientAppleTests/PhoneKeyboardMountedTests.swift` |
| TYPE-REFUSED-1 | `phone-keyboard-refused` | `apps/ClientAppleTests/PhoneKeyboardInputTests.swift` |
| TYPE-REFUSED-1 | `phone-keyboard-fallback` | `apps/ClientAppleTests/PhoneKeyboardMountedTests.swift` |
| TYPE-REFUSED-1 | `host-typed-text-refused` | `apps/HostMacTests/HostTypedTextTests.swift` |
| TYPE-SWAP-1 | `phone-keyboard-swap-back`, `phone-keyboard-hide-key` | `apps/ClientAppleTests/PhoneKeyboardInputTests.swift` |
| TYPE-SWAP-1 | `phone-keyboard-floating` | `apps/ClientAppleTests/PhoneKeyboardMountedTests.swift` |
| TYPE-SWAP-1 | `hardware-keyboard-tool`, `search-dictation-keys` | `apps/ClientAppleTests/FunctionSearchKeyboardTests.swift` |
| TYPE-SWAP-1 | `keyboard-choice-with-mouse` | `apps/ClientAppleTests/ScreenModelTests.swift` |
| TYPE-LONG-1 | `typed-text-pieces`, `typed-text-blank-line` | `Tests/CoreProtocolTests/TypedTextTests.swift` |
| TYPE-LONG-1 | `phone-keyboard-long-text` | `apps/ClientAppleTests/PhoneKeyboardInputTests.swift` |
| TYPE-LONG-1 | `phone-keyboard-long-correction` | `apps/ClientAppleTests/PhoneKeyboardInputTests+Compositions.swift` |
| TYPE-LONG-1 | `host-typed-text-no-return` | `apps/HostMacTests/HostTypedTextTests.swift` |
| TYPE-KEYS-1 | `phone-text-delete-start` | `apps/ClientAppleTests/PhoneKeyboardTextTests.swift` |
| TYPE-KEYS-1 | `phone-keyboard-key-presses`, `phone-keyboard-shortcut`, `phone-keyboard-shortcut-space`, `phone-keyboard-word-delete` | `apps/ClientAppleTests/PhoneKeyboardInputTests.swift` |
| TYPE-KEYS-1 | `phone-keyboard-click`, `phone-keyboard-fn` | `apps/ClientAppleTests/FoldablePoseLayoutTests+PhoneKeyboard.swift` |
| TYPE-KEYS-1 | `key-label-wire`, `key-label-refused`, `key-label-negotiated` | `Tests/CoreProtocolTests/KeyLabelProtocolTests.swift` |
| TYPE-KEYS-1 | `key-label-table`, `drawn-key-types-label`, `drawn-shortcut-letter`, `drawn-shortcut-marks`, `drawn-key-us`, `drawn-key-own-alphabet` | `Tests/InputEngineTests/MacKeyLayoutTests.swift` |
| TYPE-KEYS-1 | `hardware-key-position`, `drawn-key-layout-change`, `drawn-key-output-paths`, `drawn-key-held-shift`, `drawn-key-live-layout`, `drawn-key-shared-hold`, `drawn-key-dead-hold` | `Tests/InputEngineTests/DrawnKeyInputTests.swift` |
| TYPE-KEYS-1 | `password-dead-key`, `password-sign-law`, `password-dead-key-space`, `password-failed-release` | `Tests/InputEngineTests/PasswordLayoutTests.swift` |
| TYPE-KEYS-1 | `client-key-label-table`, `client-key-label`, `client-key-label-older-mac` | `apps/ClientAppleTests/DrawnKeyTests.swift` |
| FOCUS-REPORT-1 | `text-focus-wire`, `text-focus-negotiation` | `Tests/CoreProtocolTests/TextEntryProtocolTests.swift` |
| FOCUS-REPORT-1 | `text-focus-rules`, `text-focus-watch-limit`, `text-focus-same-field`, `text-focus-other-window`, `text-focus-bad-selection`, `text-focus-selected-text` | `Tests/AccessibilityReaderTests/TextFocusTests.swift` |
| FOCUS-REPORT-1 | `host-text-focus`, `host-text-focus-hidden-field`, `host-text-focus-watch`, `host-text-focus-after-input`, `host-text-focus-own-window`, `host-text-focus-hidden-cursor`, `host-text-focus-window`, `host-text-focus-selection`, `host-text-focus-silent-app`, `host-text-focus-new-window` | `apps/HostMacTests/HostTextFocusTests.swift` |
| FOCUS-REPORT-1 | `text-cursor-place`, `text-cursor-place-window`, `text-field-shown` | `Tests/InputEngineTests/CursorPlaceTests.swift` |
| FOCUS-KEYBOARD-1 | `keyboard-follow-field`, `keyboard-follow-person` | `apps/ClientAppleTests/KeyboardFollowTests.swift` |
| FOCUS-KEYBOARD-1 | `auto-keyboard-open`, `auto-keyboard-finger`, `auto-keyboard-not-saved`, `auto-keyboard-busy-hand`, `auto-keyboard-second-tap`, `auto-keyboard-gamepad`, `auto-keyboard-second-touch` | `apps/ClientAppleTests/AutomaticKeyboardTests.swift` |
| FOCUS-KEYBOARD-1 | `auto-keyboard-dictation`, `auto-keyboard-language-change`, `auto-keyboard-late-picture`, `auto-keyboard-late-answer`, `auto-keyboard-reconnect`, `auto-keyboard-reconnect-waiting`, `auto-keyboard-reconnect-no-field` | `apps/ClientAppleTests/AutomaticKeyboardWaitTests.swift` |
| FOCUS-KEYBOARD-2 | `keyboard-follow-closed` | `apps/ClientAppleTests/KeyboardFollowTests.swift` |
| FOCUS-KEYBOARD-2 | `auto-keyboard-closed-by-hand` | `apps/ClientAppleTests/AutomaticKeyboardTests.swift` |
| FOCUS-KEYBOARD-3 | `host-text-focus-password`, `host-text-focus-password-legacy`, `host-text-focus-after-block`, `host-text-focus-late-end` | `apps/HostMacTests/HostTextFocusTests.swift` |
| FOCUS-KEYBOARD-3 | `auto-keyboard-off`, `auto-keyboard-refused`, `auto-keyboard-after-hardware`, `auto-keyboard-old-field` | `apps/ClientAppleTests/AutomaticKeyboardTests.swift` |
| FOCUS-KEYBOARD-3 | `auto-keyboard-new-connection` | `apps/ClientAppleTests/AutomaticKeyboardWaitTests.swift` |
| FOCUS-KEYBOARD-3 | `password-bar-no-setting` | `apps/ClientAppleTests/ClientPasswordInputTests.swift` |
| TYPE-PLACE-1 | `phone-keyboard-split-place`, `phone-keyboard-ipad-sides`, `phone-keyboard-full-place`, `phone-keyboard-display-size`, `phone-keyboard-book`, `phone-keyboard-side-inset`, `phone-keyboard-shortcut-bar`, `phone-keyboard-card-place` | `apps/ClientAppleTests/FoldablePoseLayoutTests+PhoneKeyboard.swift` |
| TYPE-PLACE-1 | `text-cursor-visible` | `apps/ClientAppleTests/AutomaticKeyboardTests.swift` |
| TYPE-PLACE-1 | `phone-keyboard-banner-place`, `phone-keyboard-square-window` | `apps/ClientAppleTests/PhoneKeyboardMountedTests.swift` |
| TYPE-PLACE-1 | `picture-lift-text-cursor`, `picture-zoom-text-cursor` | `apps/ClientAppleTests/PictureLiftTests+TextCursor.swift` |
| TYPE-PLACE-1 | `phone-keyboard-voiceover`, `keyboard-focus-after-update` | `apps/ClientAppleTests/PhoneKeyboardInputTests.swift` |
| TYPE-PLACE-1 | `mac-keys-covered-side`, `banner-covered-side`, `phone-keyboard-laptop-bar` | `apps/ClientAppleTests/FoldablePoseLayoutTests+CoveredSides.swift` |
