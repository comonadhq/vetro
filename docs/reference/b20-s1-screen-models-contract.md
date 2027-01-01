# B20/S1 Two Screen Models, Full and Split Views

This contract gives the facts of the Session screen of the Client, each with its file.
It replaces the menu, three-zone and trackpad contract of issues `#115`, `#117` and `#118`.
`docs/plans/vetro-v1/B20.md` holds the decisions.

## State

- `ScreenSetup` holds the model, the view and the keyboard (`apps/ClientApple/State/ScreenModel.swift`). It replaces the input mode, the deck visibility and the full-screen Trackpad mode.
- `ScreenSetup.routing(on:)` is the only gesture table. On the picture, Touch touches the Mac and Pointer moves the pointer. The trackpad always moves the pointer.
- `ScreenSetup.selecting(_:)` changes one thing for each tool. Windows and This Mac change nothing, also in the `Gamepad` form.
- `WorkspaceStore.applyScreenSetup(_:)` cancels scroll momentum, drags and touches when the model or the view changes (`apps/ClientApple/State/WorkspaceStore+Screen.swift`).
- `ScreenSetupPreference` stores the setup for each paired Mac. With no stored setup, an iPad starts in Full with Touch, and an iPhone starts in Split with Pointer.
- On an iPad, a hardware keyboard or pointer opens Full. On an iPhone, a hardware keyboard does the same. The old setup returns when the person removes it, unless they selected Split View or Keyboard in that time. Pointer and Touch also change the old setup. A second keyboard or mouse event changes nothing. `docs/reference/b20-s12-start-contract.md` gives each new Session.

## Layout

- `FoldGeometryAdapter.computeLayout(for:)` gives each region in screen points, with no padding and no gap (`apps/ClientApple/Layout/FoldGeometryAdapter.swift`).
- Full gives the picture the whole screen, also behind the status bar and the home indicator.
- Split on an iPhone gives the picture its natural height at full width. A tall Mac screen gets less height, so that the trackpad stays. The trackpad touches the picture, and the keys are at the bottom.
- Split on an iPad in landscape starts with 60 percent for the picture. A divider at the top edge of the trackpad moves it from 45 to 73 percent, but the keys stay 28 points high or more.
- A control area of 1000 points or more puts the keys in two halves at the sides. The trackpad is in the exact centre between them.
- With the keyboard open in Full, the two halves sit at the lower corners when 100 points stay free between them. A narrower screen shows the same keys as Split. When 160 points or more stay free above the keys, Full with keys has the layout of Split, with a trackpad and the arrow. Else the picture goes above the keys. The saved view stays Full, so the picture gets the whole screen again when the keyboard closes.
- An iPhone in landscape uses Full unless a fold separates the two parts. Vetro keeps the Split setting for portrait.
- A zoomed picture takes the room that Split leaves on an iPhone in portrait. The trackpad keeps 120 points above the keys. With no keyboard, the picture ends at the middle of the screen (`FoldGeometryAdapter.grownWithZoom`).
- The picture region changes after the zoom ends, and never during a pinch. The keys, the V button, the round keyboard button and the zoom pill keep their places. An iPad, a fold and the `Gamepad` form keep the picture region at each zoom.
- An answer takes the same height at each zoom.
- A half-open fold puts the picture above the crease and the controls below it. An open fold with a vertical crease puts them side by side.
- `docs/reference/b20-s2-device-display-contract.md` holds the region that gives the Vetro Display its shape.
- The Shortcut Bar takes its height from the trackpad, or from the picture when there is no trackpad. Between two key halves in Full, it sits above the button. In Full it shows only with the keyboard, because nothing but the buttons stays there.
- The Shortcut Bar is on at first (`b20-s4-own-keys-contract.md`).

## Controls

- `ToolFanView` shows one button. In Split it stays on the trackpad. In Full it floats at the lower right corner, or between the two key halves, and it fades after 3 seconds (`apps/ClientApple/UI/Deck/ToolFanView.swift`).
- A choice and a switch look different. Pointer or Touch is one choice, and Split View or Full Picture is the other one (`FanSegments`). The selected part is filled. Keyboard is a switch with a check mark. A tap on the selected part changes nothing.
- One sentence below Pointer and Touch says what the finger does. When the screen is too low for Split View, one line gives the next step.
- Commands, Windows and This Mac have one row each, with one short line. Dictation has a row above them while no keyboard shows (`voice-phone-contract.md`).
- The panel sits above the button or beside it in a short window. Large text and narrow windows put the tools in one column. On a phone on its side, the panel has two columns, so it does not scroll there with no keyboard. The panel scrolls when space is short.
- The display buttons show above the tools. The keyboard of the device can open directly from Controls when the Mac accepts text.
- An open panel is modal. Assistive tools cannot reach the picture, the keyboard or the trackpad behind it. When the panel closes, its tools leave the screen. No new key goes to the Mac, also not from the keyboard of the device or a hardware keyboard. An open composition goes out before that. A Mac key that a finger already holds still completes.
- `MacPanelView` replaces the top strip, the deck bar and both More menus (`apps/ClientApple/UI/Deck/MacPanelView.swift`). `docs/reference/b20-s8-function-homes-contract.md` gives its content and the place of each function.
- End Session is the last row of the V menu, behind a line. It does not scroll. Its second line gives the name of the Mac and the way to it.
- End Session needs 2 taps: the V button and the row. It asks no question. It has the color of the text, because red shows an open microphone or a step that deletes something. The panel of a blocked Mac has the same button. `WorkspaceRootView.endSession()` is the one call of both.
- `MacPanelView` opens as high as its content.

## Zoom pill

- The zoom pill stands beside the V button on the side away from the edge (`FoldGeometryAdapter.pillRow`). On an iPad with two key halves, it stands at the lower edge of the trackpad. It is 54 x 44 points.
- A tap goes to 2x, and from each other zoom back to 1x. A drag to the side sets a fine zoom to 8x (`ClientZoomPolicy`). VoiceOver changes the zoom in steps of 0.1.
- At 1x the pill shows a magnifying glass. At each other zoom it shows the number.
- Over the picture, the pill fades after 3 seconds, as the V button does.
- The pill goes away while the V menu, an answer, the card of Tracking Speed, a composed text or the password bar is open. In the `Gamepad` form and between two key halves with no room, there is no pill. A pinch on the picture still zooms.
- The practice card comes first. The pill stays with the card when 76 points are free above it, and not at an accessibility text size.
- The pill stays in View-Only while the panel leaves room for it, because the zoom sends nothing to the Mac. The panel of each other block has no pill.

## Fit pill

- The pill Fit to iPhone takes the rest of the row of the zoom pill, with 8 points between them (`FoldGeometryAdapter.fitPill`). It needs 120 points. `b20-s2-device-display-contract.md` says when it shows.
- It goes away with the zoom pill. A message on the picture ends above both pills.

## Free place of the buttons

- `SessionPlaces` is the only place that gives a frame to a part of the Session screen (`apps/ClientApple/Layout/SessionPlaces.swift`). A view asks for its place with `placed(_:in:)`. A new part needs a case of `SessionSurface` or `SessionOverlay`. `SessionPlacesTests` then needs a row for it.
- The strips of an approval, of Ask and of a followed window are messages, so they stand in the place of a message. A panel for an answer takes the place of all controls, and no button is below it. The frame for a step of Ask is a part of the picture and takes no touch.
- The `Gamepad` form and the red badge of the microphone are parts too. The question for the microphone is a message, so it uses the place of the messages.
- The V button and the round keyboard button are always free. No message, card, key, bar or composed text covers them.
- The round keyboard button sits in line with the V button. It sits beside it when the line has no room, for example on a low trackpad.
- In Split with a trackpad, a message starts at the top of the trackpad, beside the V button (`SessionPlaces.messageSpot`). A message that needs more height grows up over the picture, only as far as it needs. On a fold, it does not cross the crease. The strip of a step for the finger never covers the picture.
- The picture keeps the messages in Full, in the `Gamepad` form and with the phone keyboard. The same holds for the card of Tracking Speed and for a blocked Mac.
- On the picture, a message uses the full width of its area. It ends above each control that lies over the picture, such as the trackpad of an open phone keyboard. When less than 70 points stay there, it lies in front of that control. When the V button stands in that area, the message ends above it, or beside it when the space above is lower than 160 points.
- A message on the trackpad ends above the row of the pills. When the row leaves too little room, the pills go away until the message ends.
- The answers of a message have the color of an action. At an accessibility text size, they stand 8 points below the message.
- A message that is higher than its area scrolls there, and a message with a timer then stays for 20 seconds. The practice card never scrolls, because a touch on it must reach the picture. The open tools are in front of each message.
- The V button, the round button, the open tools and the composed text stay on one side of a fold. In Full with a vertical fold, the V button goes to the side where its tools open.
- The label of a locked drag goes beside the V button when they meet.
- iOS owns a floating iPad keyboard. A person can drag it over the V button, and the app cannot prevent that.

## Pointer

- The picture and the trackpad use one gesture engine and one finger counter, so a finger on each surface counts as two fingers (`WorkspaceStore.makeTouchID()`).
- `PointerSurface` gives one pointer speed for each surface. One finger point moves the pointer 0.6 points on the shown picture below 40 points in a second. The factor rises to 2.4 at 600 points in a second (`apps/ClientApple/Input/PointerSurface.swift`).
- The pointer stops when the finger leaves the surface where it started. The button of a drag stays down until the finger lifts.
- A tapped Shift, Control, Option or Command holds for the next key, click or drag (`apps/ClientApple/Input/PhysicalKeyboardForwarder.swift`).
- The Host counts the presses of one button inside the double-click time of the Mac, so a double click opens a file (`Sources/InputEngine/ClickCounter.swift`).
- In Touch, a second tap inside 0.5 seconds and 24 points hits the Mac point of the first tap (`apps/ClientApple/Input/DirectPictureTouchEngine.swift`).
- In Touch, the Mac cursor is not in the picture. The Client tells the Host after each welcome and after each change of the model (`setMacCursorShown`, tag 88). The Host changes the running picture with `SCStream.updateConfiguration` and starts each next one with the same value (`Sources/CapturePipeline/CaptureSessionCoordinator+Cursor.swift`).
- A Session with feature bit 23 starts with no Mac cursor, so a Touch Session never shows one. In Pointer, the Mac cursor arrives about one round trip after the welcome.
- In Split with Touch, the Client draws its arrow only while the trackpad or a mouse was the last thing that moved the pointer. A finger on the picture hides it. With no trackpad on the screen, no arrow shows in Touch.
- The text cursor stays, because the Mac app draws it. The other shapes of the Mac cursor, such as the wait cursor and the resize arrows, go away with it in Touch.
- When macOS refuses the change, the picture continues, and the Mac app shows one error. The next picture has the right value. The error goes away with the next picture, the next choice or the end of the Session.
- A Host without feature bit 23 keeps its cursor in the picture, also in Touch.

- While floating keys cover the Mac, the picture moves up or down so that the pointer stays above them. `PredictedCursorState.shownPictureRect(videoSize:in:)` gives one place to the picture, the pointer and each tap (`apps/ClientApple/Video/PredictedCursorState.swift`). A zoomed picture fills its region first, and only then it hides a part of the Mac. So each direction has its own visible part. In Touch, the picture moves when the person types, and it comes back 0.5 seconds after the next touch on the Mac. A finger that lands while the picture moves stops it, so the tap hits the drawn place. A pointer that moves in that time changes only the end of the motion. A hardware mouse does not move the picture, and the picture stays still while a Pencil is near.

## Keyboard

- `MacKeyboardView.layout(_:layer:toolbar:)` gives the keys of three arrangements: a block of 10 columns, a joined block of 12 columns, and two halves of 6 columns (`apps/ClientApple/UI/Deck/MacKeyboardLayout.swift`).
- `KeyboardPlan` gives the frame of each key from the panel size. A touch in a gap goes to the nearest key inside 12 points (`apps/ClientApple/Layout/KeyboardPlan.swift`).
- The base layer has letters, digits, comma, period, Esc, Tab, dictation, the modifiers and the arrows. No key moves in a pose.
- The `fn` layer has F1 to F12, the other marks, and the system, media, brightness and volume keys. The arrows change to Home, End, Page Up and Page Down, and Delete changes to Forward Delete.
- A tap on `fn` or a modifier is for one key. A hold keeps it, and a second thumb can use it with no wait, for a key or for a click. An assistive tool locks `fn` until it selects `fn` again.
- Command is on the right half, because the left half has Tab and the letters of the common shortcuts.
- `KeyTouchEngine` changes touches into key presses (`apps/ClientApple/Input/KeyTouchEngine.swift`). A letter goes out when the finger lifts, or when the next finger lands. Delete and the arrows repeat after 0.4 seconds.
- Space is the mouse button while exactly one finger moves the pointer and no key was typed after it landed. The key shows Click. A press clicks, and a hold drags.
- While Space holds the button, one finger moves the pointer, and a second finger does nothing.
- A slide on a key has no meaning. In each other state, Space types a space. An assistive tool always types a space.

## Blocked input

- `HostSessionController.currentInputBlock` is the only place that decides why the Host refuses input (`apps/HostMac/State/HostSessionController+InputBlock.swift`). A locked screen comes first, then a stop on the Mac, the permissions and View-Only. A Mac that still waits for its first picture gives the reason of the missing screen (`docs/reference/screen-access-contract.md`). Only an older phone app also gets an open password field as a reason.
- The Host sends `ControlMessage.inputBlock` only when the reason changes. The Host looks again each half second while a Session is open, so the phone learns of a password field with no touch.
- One reason is only about the front app. `docs/reference/accessibility-permission-contract.md` gives it.
- In an open password field, the Host takes the keys, the clicks and the pointer moves of the person (ADR 0023). The phone opens the password bar above its keyboard. With an older Host or an older phone app, the field blocks the input. The person then leaves the field with the button of its message. `leave-field-contract.md` has the rules (`#257`).
- When someone stops sharing on the Mac, the Host refuses input at once (`suppressCaptureAfterUserStop` in `apps/HostMac/State/HostSessionController+UnlockCaptureRecovery.swift`). It starts no picture by itself, also after a display change. The picture starts again when the phone chooses a display or a window. A new Session does not end the stop, and the return of an earlier Vetro Display does not end it. A stop and a new start of the sharing on the Mac do.
- The same stop ends the sound, the copies of the clipboard and the name of the front app. They come back with the picture (`reconcileStreamsBesideThePicture` in `apps/HostMac/State/HostSessionController+Audio.swift`). A copy from the time of the stop does not go out later. The stop also holds for the lists of names, and the next Session keeps it.
- When the Mac takes no input at all, one panel takes the place of the trackpad, the keys, the Shortcut Bar and the gamepad (`BlockedPanel`, `BlockedPanelView`). It gives the state, 1 next step and End Session. It stays until the block ends. In Full it is a low card, and the picture stays.
- In Split, the picture does not move when the panel comes or goes. The Vetro Display keeps its size.
- The panel offers Unlock only on a Mac that this iPhone can unlock. After a stop of the sharing, it offers Choose a Display, which opens Windows. No button of the panel sends input to the Mac.
- The place of the panel rests for 0.7 seconds when it comes, when its words change and when it goes. So a finger on the trackpad presses no button, and no touch reaches the Mac right after the block.
- After an unlock, a late report of the lock shows no panel. While the Mac asks its owner to confirm Face ID, the phone does not say View-Only.
- A Mac that refuses only the front app, or an open password field with an older app, keeps the controls. A message then gives the state and 1 next step for 6 seconds, or for 20 seconds with VoiceOver (`apps/ClientApple/UI/Messages/MessageLife.swift`). A new touch or key press shows it again.
- The open V menu gives the same state and next step in its first row.
- `docs/reference/session-end-contract.md` holds the step for a locked Mac, and the texts for an ended Session.
- The button keeps an orange mark while the block lasts, and VoiceOver reads the state as its value.
- A Host without feature bit 13 gives no reason. The Client then names View-Only or the locked screen from the older messages.

## Removed criteria

| Criterion | Reason |
|---|---|
| WS-MENU-1 | The More menu is gone. A sheet with tiles replaces it, and a poll cannot close it |
| WS-LAYOUT-1 | The top strip and the deck bar are gone. SM-LAYOUT-1 and SM-TOOL-1 replace it |
| WS-TRACKPAD-1 | The Pointer model replaces the mode. SM-MODEL-1 holds its tests |
| DECK-1 | The deck bar is gone. SM-TOOL-1 replaces it |

## Acceptance criteria

- Given each model, surface and view, then one gesture has one result, and Pointer handles move, click, drag, right-click, scroll and swipes [criterion:SM-MODEL-1].
- Given a model or view change, then each held drag and scroll ends and 0 buttons stay pressed [criterion:SM-RELEASE-1].
- Given each Mac, then its last setup returns. A hardware keyboard opens Full, and the old setup returns without it. `docs/reference/b20-s12-start-contract.md` gives the choices of the person [criterion:SM-SETUP-1].
- Given 5 iPhone and 3 iPad sizes, then Full gives the picture the whole screen. Split shows picture, keyboard and trackpad with no empty band [criterion:SM-LAYOUT-1].
- Given a zoomed picture, then it fills its region, and each touch and the arrow name the Mac point that is drawn there. An upright iPhone gives it free trackpad height after the zoom ends. The keys, the buttons and the Mac display stay [criterion:SM-ZOOM-1].
- Given each tool, then it changes one thing. The button stays on screen, clear of the menu bar, the keyboard and each banner [criterion:SM-TOOL-1].
- Given each size, direction, hand, keyboard and fold, then no part covers the V button or the round keyboard button. A part with no row fails the test [criterion:SM-FREE-1].
- Given a message, then in Split it starts on the trackpad and leaves the picture free while it fits. At the largest text it scrolls in its area and leaves the keys free. The V button and each tool take their tap [criterion:SM-FREE-2].
- Given a fold, then the V button, its tools and the composed text stay on one side of it [criterion:SM-FREE-3].
- Given open tools, then 0 new keys go to the Mac. An open composition goes out first, and a held key completes [criterion:SM-FREE-4].
- Given one finger path, then each surface gives one pointer path, and a diagonal stays a diagonal. The pointer stops at the edge of the surface. Two fingers on two surfaces count as two [criterion:SM-POINTER-1].
- Given a tapped modifier, then the next click or drag has it, and then it is free. Given a second click in one place, then the Mac gets a double click [criterion:SM-CLICK-1].
- Given two fast thumbs, then the letters keep their order. Given a chord, a repeat or `fn`, then each touch gives one result. A cancel leaves 0 keys down [criterion:SM-KEYS-1].
- Given one moving finger, then Space clicks and drags. Given each other state, then Space types. Given a model, view, keyboard, focus or View-Only change, then the button goes up one time [criterion:SM-SPACE-1].
- Given floating keys, then a low pointer comes above them, and the menu bar comes back. A tap hits the drawn Mac point at each zoom [criterion:SM-LIFT-1].
- Given Touch, then the Mac cursor is in no picture, also after a new display, window or Session. In Split View, one arrow shows only while the trackpad or a mouse moves the pointer [criterion:SM-CURSOR-1].
- Given the arrow of the Client, then its tip is on the place that Vetro clicks [criterion:SM-ARROW-1].
- Given a locked, View-Only, stopped or refused Mac, then the Host sends 1 reason and injects 0 events. The Client names the state and 1 next step until the block ends. A password field does the same only with an older app [criterion:SM-BLOCK-1].
- Given a password field that opens or closes with no touch on the phone, then the phone learns it in 1 second [criterion:SM-BLOCK-2].
- Given a person stops sharing on the Mac, then the Host injects 0 later events and starts 0 pictures. It sends no sound, no copy and no app name. A choice of a display or a window on the phone starts all of them again [criterion:SM-STOP-1].

## Tests

| Criterion | Control | Test file |
|---|---|---|
| SM-MODEL-1 | `screen-model-gesture-table` | `apps/ClientAppleTests/ScreenModelTests.swift` |
| SM-MODEL-1 | `fullscreen-trackpad-default-direct`, `fullscreen-trackpad-relative-move-click`, `fullscreen-trackpad-gestures`, `fullscreen-trackpad-view-only`, `fullscreen-trackpad-indirect-and-exit` | `apps/ClientAppleTests/FullScreenTrackpadModeTests.swift` |
| SM-MODEL-1 | `fullscreen-pinch-yields-to-swipes` | `apps/ClientAppleTests/FullScreenTrackpadModeTests+Pinch.swift` |
| SM-RELEASE-1 | `screen-model-release` | `apps/ClientAppleTests/ScreenModelTests.swift` |
| SM-RELEASE-1 | `fullscreen-trackpad-mode-switch-cancel` | `apps/ClientAppleTests/FullScreenTrackpadModeTests.swift` |
| SM-SETUP-1 | `screen-setup-per-mac`, `screen-hardware-input`, `screen-hardware-keeps-choice`, `screen-hardware-keeps-split` | `apps/ClientAppleTests/ScreenModelTests.swift` |
| SM-LAYOUT-1 | `split-phone-no-bands`, `full-edge-to-edge`, `split-ipad-share` | `apps/ClientAppleTests/FoldablePoseLayoutTests.swift` |
| SM-LAYOUT-1 | `full-keyboard-place`, `full-keyboard-fits`, `shortcut-bar-place`, `split-keeps-trackpad`, `split-divider-stays`, `full-in-phone-landscape`, `split-divider-start`, `split-divider-cancel`, `split-divider-area`, `layout-reduce-motion`, `split-divider-limited` | `apps/ClientAppleTests/FoldablePoseLayoutTests+Keyboard.swift` |
| SM-LAYOUT-1 | `full-keyboard-is-split` | `apps/ClientAppleTests/FoldablePoseLayoutTests+Zoom.swift` |
| SM-ZOOM-1 | `picture-fills-region`, `picture-other-mac`, `picture-region-shrinks`, `picture-region-grows`, `picture-point-round-trip`, `picture-pinch-point` | `apps/ClientAppleTests/PictureRoomTests.swift` |
| SM-ZOOM-1 | `split-grows-with-zoom`, `split-zoom-answer`, `split-zoom-kept`, `split-zoom-heights` | `apps/ClientAppleTests/FoldablePoseLayoutTests+Zoom.swift` |
| SM-ZOOM-1 | `zoom-moves-after-the-pinch`, `zoom-pill-tap` | `apps/ClientAppleTests/ClientZoomControlsTests.swift` |
| SM-ZOOM-1 | `session-places-zoom-pill`, `session-places-pill-hides`, `session-places-pill-shown`, `zoom-pill-guide` | `apps/ClientAppleTests/SessionPlacesTests+Pills.swift` |
| SM-ZOOM-1 | `zoom-pill-hit` | `apps/ClientAppleUITests/SessionPlacesUITests.swift` |
| SM-TOOL-1 | `screen-tool-changes-one-thing` | `apps/ClientAppleTests/ScreenModelTests.swift` |
| SM-TOOL-1 | `tool-button-place` | `apps/ClientAppleTests/FoldablePoseLayoutTests.swift` |
| SM-TOOL-1 | `tool-list-fits`, `tool-fan-short-window`, `tool-fan-names` | `apps/ClientAppleTests/FoldablePoseLayoutTests+Keyboard.swift` |
| SM-TOOL-1 | `fan-options` | `apps/ClientAppleTests/ToolFanTests.swift` |
| SM-TOOL-1 | `banner-clear-of-controls`, `banner-clear-of-crease`, `banner-target`, `banner-buttons-below` | `apps/ClientAppleTests/WorkspaceBannerLayoutTests.swift` |
| SM-FREE-1 | `session-places-table`, `session-places-free`, `session-places-room`, `session-places-drop-label` | `apps/ClientAppleTests/SessionPlacesTests.swift` |
| SM-FREE-2 | `banner-largest-text`, `banner-long-time`, `practice-full-touch` | `apps/ClientAppleTests/SessionMessageTests.swift` |
| SM-FREE-2 | `session-places-message` | `apps/ClientAppleTests/SessionPlacesTests.swift` |
| SM-FREE-2 | `message-spot`, `message-spot-picture`, `message-spot-finger`, `message-pill`, `message-start` | `apps/ClientAppleTests/SessionPlacesTests+Messages.swift` |
| SM-FREE-2 | `message-picture-free` | `apps/ClientAppleTests/WorkspaceBannerLayoutTests.swift` |
| SM-FREE-2 | `session-message-hit` | `apps/ClientAppleUITests/SessionPlacesUITests.swift` |
| SM-FREE-3 | `session-places-tools` | `apps/ClientAppleTests/SessionPlacesTests.swift` |
| SM-FREE-4 | `tools-open-no-key` | `apps/ClientAppleTests/PhoneKeyboardInputTests+Compositions.swift` |
| SM-FREE-4 | `tools-open-held-key` | `apps/ClientAppleTests/SpaceMouseButtonTests+Keys.swift` |
| SM-POINTER-1 | `pointer-speed-curve`, `pointer-speed-one-path`, `pointer-speed-zoom`, `pointer-stops-at-edge`, `pointer-survives-second-touch`, `pointer-one-finger-counter`, `pointer-speed-own-finger` | `apps/ClientAppleTests/PointerSpeedTests.swift` |
| SM-CLICK-1 | `tapped-modifier-click`, `tapped-modifier-drag`, `modifier-holders`, `keyboard-repeat-own-modifiers`, `keyboard-repeat-late-modifier`, `modifier-own-button` | `apps/ClientAppleTests/KeyboardToolbarTests+Pointer.swift` |
| SM-CLICK-1 | `modifier-quick-click` | `apps/ClientAppleTests/SpaceMouseButtonTests+Keys.swift` |
| SM-CLICK-1 | `picture-double-tap` | `apps/ClientAppleTests/DirectPictureTouchTests.swift` |
| SM-CLICK-1 | `host-click-count` | `Tests/InputEngineTests/DoubleClickTests.swift` |
| SM-KEYS-1 | `keyboard-letter-order`, `keyboard-key-repeat`, `keyboard-chord`, `keyboard-fn-tap-and-hold`, `keyboard-fn-lock`, `keyboard-cancel`, `keyboard-modifier-frees`, `keyboard-fn-look`, `keyboard-fn-hold-action`, `keyboard-chord-hold-action`, `keyboard-fn-slow-close` | `apps/ClientAppleTests/KeyTouchEngineTests.swift` |
| SM-KEYS-1 | `keyboard-nearest-key` | `apps/ClientAppleTests/MacKeyboardLayoutTests.swift` |
| SM-SPACE-1 | `space-blocks-pinch`, `space-no-late-click` | `apps/ClientAppleTests/SpaceMouseButtonTests+Keys.swift` |
| SM-KEYS-1 | `keyboard-fn-lifts-first`, `keyboard-fast-rolls`, `keyboard-repeat-modifier`, `keyboard-chord-one-event` | `apps/ClientAppleTests/SpaceMouseButtonTests+Keys.swift` |
| SM-SPACE-1 | `keyboard-space-button` | `apps/ClientAppleTests/KeyTouchEngineTests.swift` |
| SM-SPACE-1 | `space-click-and-drag`, `space-types-else`, `space-button-release`, `space-with-modifier`, `space-owns-the-button`, `space-one-finger`, `space-assistive` | `apps/ClientAppleTests/SpaceMouseButtonTests.swift` |
| SM-POINTER-1 | `pointer-old-finger` | `apps/ClientAppleTests/SpaceMouseButtonTests.swift` |
| SM-LIFT-1 | `picture-lift-typing` | `apps/ClientAppleTests/SpaceMouseButtonTests.swift` |
| SM-LIFT-1 | `picture-lift-follows-pointer`, `picture-lift-tap`, `picture-lift-mouse`, `picture-lift-zoom`, `picture-lift-pinch-cancel`, `picture-lift-resting-finger`, `picture-lift-new-display`, `picture-lift-rotation`, `picture-lift-stops-for-finger`, `picture-lift-pencil`, `picture-lift-stops-for-pencil`, `picture-lift-moving-pointer`, `picture-lift-mouse-click` | `apps/ClientAppleTests/PictureLiftTests.swift` |
| SM-CURSOR-1 | `mac-cursor-wire` | `Tests/CoreProtocolTests/MacCursorChoiceTests.swift` |
| SM-CURSOR-1 | `capture-cursor-config`, `capture-cursor-live`, `capture-cursor-next-start`, `capture-cursor-during-start`, `capture-cursor-latest`, `capture-cursor-refused`, `capture-cursor-held` | `Tests/CapturePipelineTests/CaptureCursorTests.swift` |
| SM-CURSOR-1 | `host-cursor-start`, `host-cursor-live`, `host-cursor-input`, `host-cursor-refused`, `host-cursor-notice-ends`, `host-cursor-window` | `apps/HostMacTests/HostMacCursorTests.swift` |
| SM-CURSOR-1 | `client-mac-cursor`, `client-mac-cursor-older`, `client-mac-cursor-failover`, `client-arrow-view-only` | `apps/ClientAppleTests/MacCursorChoiceTests.swift` |
| SM-CURSOR-1 | `split-touch-arrow`, `full-keys-touch-arrow` | `apps/ClientAppleTests/PointerArrowTests.swift` |
| SM-ARROW-1 | `client-arrow-tip` | `apps/ClientAppleTests/ArrowTipTests.swift` |
| SM-BLOCK-1 | `input-block-wire` | `Tests/CoreProtocolTests/InputBlockReasonTests.swift` |
| SM-BLOCK-1 | `host-input-block-reasons` | `apps/HostMacTests/HostInputBlockTests.swift` |
| SM-BLOCK-1 | `client-input-block-notice`, `client-view-only-modifier` | `apps/ClientAppleTests/ClientInputBlockTests.swift` |
| SM-BLOCK-1 | `blocked-panel-texts`, `blocked-panel-unlock`, `blocked-panel-stays`, `blocked-panel-old-news`, `blocked-panel-mac-asks`, `blocked-panel-new-field`, `controls-block-reason` | `apps/ClientAppleTests/BlockedPanelTests.swift` |
| SM-BLOCK-1 | `blocked-panel-places`, `blocked-panel-message`, `blocked-panel-zoom` | `apps/ClientAppleTests/SessionPlacesTests+Blocked.swift` |
| SM-BLOCK-1 | `blocked-panel-keyboard` | `apps/ClientAppleTests/PhoneKeyboardMountedTests.swift` |
| SM-BLOCK-1 | `password-bar-shows`, `client-password-autofill`, `password-sent-truthful` | `apps/ClientAppleTests/ClientPasswordInputTests.swift` |
| SM-BLOCK-1 | `blocked-panel-audit` | `apps/ClientAppleUITests/AnswerVoiceOverUITests.swift` |
| SM-BLOCK-2 | `host-input-block-watch` | `apps/HostMacTests/HostInputBlockTests.swift` |
| SM-STOP-1 | `host-user-stop-input`, `host-user-stop-display-change`, `host-user-stop-reconnect`, `host-user-stop-new-surface`, `host-stop-ends-picture` | `apps/HostMacTests/HostInputBlockTests.swift` |
| SM-STOP-1 | `host-user-stop-streams`, `host-user-stop-next-session` | `apps/HostMacTests/HostSharingStopTests.swift` |
| SM-STOP-1 | `capture-user-stop-first` | `Tests/CapturePipelineTests/CaptureUserStopPropagationTests.swift` |
| SM-STOP-1 | `client-stop-reason-stays` | `apps/ClientAppleTests/ClientInputBlockTests.swift` |
