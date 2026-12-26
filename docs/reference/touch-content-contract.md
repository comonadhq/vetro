# Touch the Mac Content Contract

This document gives the rules for one finger on the Mac picture in the Touch model (`#260`). ADR 0032 gives the decision. `docs/reference/b20-s1-screen-models-contract.md` gives all other rules of the two models.

## Who decides

- At the touch down, the phone asks the Mac for the kind of thing at the point (`TouchMessage.kindQuestion`). The Mac answers with one byte (`PointKind`).
- Only the phone decides and presses (`DirectPictureTouchEngine`). The Mac injects nothing for a question.
- The rules need bit 38 (`touchContent`) on both sides. With an older Mac or an older phone, each touch works as before.
- A touch of a Pencil, the trackpad, a mouse and the Pointer model ask nothing.

## Kinds

| Kind | What it is |
|---|---|
| `unknown` | Nothing known |
| `page` | A page, a list or a control on them |
| `text` | A text field or an editor |
| `selected` | Text in a field that the person already selected |
| `handle` | A thing that a scroll cannot move away: a window title or a divider |
| `movable` | Each other thing that a finger moves: a slider, the thumb of a scroll bar, a canvas |

`PointKindRules` gives the kind from the roles of the element and its parents. It is a pure function. Text of a web page is `page`, because a press there can open a link.

## Gestures

| Kind | Tap | Slide of more than 10 points before 0.5 seconds | Hold of 0.5 seconds, then a lift | Hold, then a slide of more than 10 points |
|---|---|---|---|---|
| `unknown`, `page`, `selected` or no answer | Click | Scrolls, with a coast | Opens the context menu | Moves from the start point |
| `text` | Click | Scrolls, with a coast | Selects the word at 0.5 seconds. The lift opens the menu | Selects more, by words |
| `handle`, `movable` | Click | Moves from the start point | Opens the context menu | Moves from the start point |

- A tap is a lift before 0.5 seconds, 10 points at most from the start.
- A second tap in 0.5 seconds and 24 points hits the Mac point of the first tap.
- After a slide on selected text, the phone asks for the kind of the start point again. With the answer `selected` in 0.5 seconds, the menu opens. In each other case it does not open, because a click can lose the selection.

## Beside the picture

- The picture does not always fill the screen. A finger that lands beside it asks no question.
- A hold there shows no ring, gives no haptic and sends nothing. A slide from there does nothing.
- A tap there clicks at the nearest edge, as before. So a finger reaches the menu bar and the Dock.

## Scroll

- The page follows the finger 1 to 1 at each zoom. `ScrollSteps` changes finger points into whole Mac points and keeps the rest, because the Mac rounds each step. Two fingers and the coast use the same scale.
- For a shared window, the Mac sends the size that the full picture covers (`surfaceInfo(ofPicture:)`). So the scale is right also for a window that is larger than the video, or that changes its size.
- The scroll starts 10 points from the start, so nothing jumps. The first step holds the way of a wait.
- A touch that stops a fast coast does not click. Its slide and its hold work.
- Some touches stop a coast, or land in 1 second and 44 points of the last scroll and its coast. For them, a `movable` thing counts as `page`. So an overlay scroll bar that shows after a scroll does not catch the finger.

## Time

- The phone waits for an answer until 50 ms after the touch down. When the last answer took longer, it does not wait. With VoiceOver it never waits.
- With no answer in that time, a slide scrolls.
- When the answer `handle` arrives in 0.5 seconds after the touch down, the scroll ends and the thing moves. Each other late answer changes nothing.
- A later answer with a known kind replaces `unknown` for the same touch. So a hold finds the text field of a page that was not ready.
- A late timer loses no hold, because each touch event first counts the time that passed.

## More fingers

- A second finger before a start uses the two-finger rules. After a wait or a hold it opens no menu.
- A second thumb that lands more than 0.3 seconds after the first one opens no menu. It ends the hold and the ring of the first one. On a text, the word stays selected and the button goes up.
- One hold belongs to one engine. In Touch, a finger on the picture shows the ring. On the trackpad and in Pointer, it locks a drag.
- A touch on the picture drops an item that the trackpad locked. While the lock holds the button, a ring presses nothing.
- During a scroll, a second finger changes nothing, but a pinch can start. A third finger ends the scroll and starts a swipe.
- After a slide of a selection or of a thing, a second finger does nothing.
- The first engine that presses owns the left button. While the picture holds it, no other hand presses. `docs/reference/touch-owner-contract.md` has the rule for each hand.
- When the keys change the size of the picture, one finger ends its touch. Two fingers and a rest of two thumbs go on.
- After the first finger lifts, each finger that stays does nothing.

## Held button

- The engine is the one owner of a press on the picture. Each end of a touch lifts the button one time.
- The ends are a lift, a cancel, a new model or view, a turn, a lost focus and the end of a Session.
- When the trackpad, Space, a mouse or a controller holds the left button, the picture does not press.
- Before a scroll changes into a move, the phone cancels the scroll. So the Mac never has both.

## Privacy

- The Mac sends the kind and the number of the question. It sends no role, no name, no text, no frame and no app, and it logs none of them.
- It does not answer for a password field, for a covered window or for an older picture.
- It does not answer while input is blocked. `makeLiveMenuSendAuthorization()` looks again at the moment of the send.
- `PointKindReader` has its own queue and one question at a time. It stops at the first part that decides the kind. After 50 ms it starts no new call and answers `unknown`.
- A web page builds its parts at the first question. On a test Mac, this took 404 ms in a new browser and 44 ms in a new view. So the Mac answers `unknown` at once and asks again each 20 ms, for 450 ms at most. It sends a better kind one time, with the same number.
- macOS does not hold the time limit of a call. On a test Mac, a limit of 50 ms took 119 ms, and a limit of 250 ms took 330 ms. So no rule depends on that limit. The phone has its own clock, and input does not wait for a question. Only the next questions wait.
- It never asks a window of Vetro itself, also not a shared one. For such a question, macOS runs the accessibility code of the window in the wrong thread (`PointOwner`). A click passes through the sharing badge, so the reader asks the app below it.

## Sign of a hold

- `HoldRingView` shows one ring around the finger when a hold counts. The phone gives one light haptic at the same time. An iPad gives no haptic.
- The ring goes away when the finger slides, lifts or ends. It does not show while the Mac refuses input.
- With Reduce Motion, the ring only fades. With VoiceOver, no ring shows, and one sentence says what a slide and a lift do.

## The Mac

- `InputEngine` closes an open scroll one time when input stops, and it drops the rest of that scroll (`OpenScroll`). Only a map gets this end, because only a map has phases (ADR 0028).
- `TouchMessage.newClick` goes before each press of the phone. The Mac then counts this press as a first click, so a tap before a hold selects no paragraph.

## Screens

| Screen | State |
|---|---|
| `workspace-hold` | The ring over the picture, with the practice step for a drag. |
| `workspace-hold-corner` | The ring at the corner of the picture, with the practice step for a scroll. |

## Report of 10 apps

The owner runs this command and rests the pointer on things in 10 apps. Each 2 seconds, one line gives the front app, the kind and the time. The report holds no role and no name.

```sh
VETRO_LIVE_POINTS=1 swift test --filter LivePointKindReport
```

## Limits

- On a network that is slower than 50 ms, a canvas or a slider needs a hold before the slide.
- A map or a game that names nothing needs a hold for each stroke.
- A web page names a canvas as a part of the page. So a web app for drawing needs a hold for each stroke, or the Pointer model.
- On an iPhone with no zoom, a window title is approximately 7 points high for the finger. The person zooms in or uses Pointer.
- The list of the gestures in the app describes a Mac with bit 38. The practice and the VoiceOver hint also fit an older Mac.
- The first slide on a slider of a new web page scrolls, because the page is not ready yet. A hold before the slide moves the slider.
- When the phone loses the focus during a coast on a map, the map gets no end of that coast. The next scroll starts again.
- An app can draw text and name no role for it. The hold then opens the menu and selects no word.

## Acceptance criteria

- Given a page, a list or text, then one finger scrolls it with a coast. The error is less than 1 Mac point at zoom 1, 3 and 8 [criterion:CONTENT-1].
- Given an answer in time for a title, a slider or a canvas, then one finger moves it from the start point [criterion:CONTENT-2].
- Given a hold of 0.5 seconds and a lift, then 1 right click goes to the start point [criterion:CONTENT-3].
- Given a text field, then the hold selects the word and a slide extends it. The menu opens only on a selection [criterion:CONTENT-4].
- Given no answer, then a slide scrolls at 50 ms, and a hold and a slide move [criterion:CONTENT-5].
- Given more fingers, a pinch or a touch that stops a coast, then the rules above hold [criterion:CONTENT-6].
- Given each end of a touch, then 1 release goes out and nothing stays held [criterion:CONTENT-7].
- Given an answer for another touch, then nothing changes [criterion:CONTENT-8].
- Given a blocked, locked or covered Mac, then it sends 0 answers [criterion:CONTENT-9].
- Given an app that does not answer, then other messages pass at once [criterion:CONTENT-10].
- Given a chain of roles, then the table gives 1 kind [criterion:CONTENT-11].
- Given an older Mac or a Pencil, then the events are the same as before [criterion:CONTENT-12].
- Given tags 160 to 162, then the bytes, the direction and the bit hold [criterion:CONTENT-13].
- Given a page that is not ready, then a better kind follows with the same number, and a hold uses it [criterion:CONTENT-14].
- Given a stop of the input during a scroll, then the Mac drops the rest. A map gets 1 end, and a list gets 0 [criterion:CONTENT-15].
- Given a hold or a slide from beside the picture, then there is no ring and the Mac gets 0 messages [criterion:CONTENT-16].
- Given a hold with VoiceOver, then one sentence says what a slide and a lift do. It is different on a text [criterion:CONTENT-17].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| CONTENT-1 | `content-scroll-table`, `content-scroll-scale`, `content-scroll-start`, `content-coast-scale` | `apps/ClientAppleTests/ContentTouchEngineTests.swift` |
| CONTENT-1 | `content-window-size`, `content-window-grows` | `Tests/CapturePipelineTests/WindowPictureSizeTests.swift` |
| CONTENT-2 | `content-move-table`, `content-late-handle` | `apps/ClientAppleTests/ContentTouchEngineTests.swift` |
| CONTENT-3 | `content-hold-menu`, `content-hold-late-timer` | `apps/ClientAppleTests/ContentTouchEngineTests.swift` |
| CONTENT-4 | `content-word`, `content-menu-question` | `apps/ClientAppleTests/ContentTouchEngineTests.swift` |
| CONTENT-4 | `content-menu-forgotten` | `apps/ClientAppleTests/ContentTouchFingerTests.swift` |
| CONTENT-4 | `content-word-count` | `Tests/InputEngineTests/PointKindInputTests.swift` |
| CONTENT-5 | `content-no-answer` | `apps/ClientAppleTests/ContentTouchEngineTests.swift` |
| CONTENT-5 | `content-wait-clock`, `content-voiceover` | `apps/ClientAppleTests/ContentTouchWireTests.swift` |
| CONTENT-6 | `content-coast-stop`, `content-bar-guard` | `apps/ClientAppleTests/ContentTouchEngineTests.swift` |
| CONTENT-6 | `content-fingers`, `content-second-finger`, `content-third-finger`, `content-second-tap` | `apps/ClientAppleTests/ContentTouchFingerTests.swift` |
| CONTENT-6 | `content-two-thumbs`, `content-thumb-on-text` | `apps/ClientAppleTests/ContentTouchOutsideTests.swift` |
| CONTENT-6 | `thumb-rest-late`, `thumb-rest-new-place`, `thumb-rest-third-finger` | `apps/ClientAppleTests/ThumbRestSessionTests+Hold.swift` |
| CONTENT-7 | `content-one-hold`, `content-locked-item`, `content-one-button` | `apps/ClientAppleTests/ThumbRestSessionTests+Hold.swift` |
| CONTENT-6 | `content-touch-memory`, `content-coast-wire` | `apps/ClientAppleTests/ContentTouchWireTests.swift` |
| CONTENT-7 | `content-lift-once`, `content-one-left-owner` | `apps/ClientAppleTests/ContentTouchFingerTests.swift` |
| CONTENT-7 | `content-scroll-end`, `content-size-change`, `content-closed-gate`, `content-mouse-holds` | `apps/ClientAppleTests/ContentTouchWireTests.swift` |
| CONTENT-8 | `content-old-answer` | `apps/ClientAppleTests/ContentTouchFingerTests.swift` |
| CONTENT-8 | `content-wire-order`, `content-touch-number` | `apps/ClientAppleTests/ContentTouchWireTests.swift` |
| CONTENT-9 | `host-kind-answer`, `host-kind-blocked`, `host-kind-late-block`, `host-kind-surface` | `apps/HostMacTests/HostPointKindTests.swift` |
| CONTENT-9 | `content-after-block`, `content-block-ring` | `apps/ClientAppleTests/ContentTouchWireTests.swift` |
| CONTENT-9 | `point-kind-owner` | `Tests/AccessibilityReaderTests/PointKindReaderTests.swift` |
| CONTENT-10 | `host-kind-slow` | `apps/HostMacTests/HostPointKindTests.swift` |
| CONTENT-10 | `point-kind-slow`, `point-kind-cancel` | `Tests/AccessibilityReaderTests/PointKindReaderTests.swift` |
| CONTENT-11 | `point-kind-table`, `point-kind-title`, `point-kind-limits`, `point-kind-numbers` | `Tests/AccessibilityReaderTests/PointKindRulesTests.swift` |
| CONTENT-11 | `point-kind-walk` | `Tests/AccessibilityReaderTests/PointKindReaderTests.swift` |
| CONTENT-12 | `content-older-mac`, `content-practice-text` | `apps/ClientAppleTests/ContentTouchWireTests.swift` |
| CONTENT-13 | `touch-wire`, `touch-question-range`, `touch-direction` | `Tests/CoreProtocolTests/TouchMessageTests.swift` |
| CONTENT-14 | `host-kind-ready` | `apps/HostMacTests/HostPointKindTests.swift` |
| CONTENT-14 | `point-kind-ready` | `Tests/AccessibilityReaderTests/PointKindReaderTests.swift` |
| CONTENT-15 | `host-scroll-closed` | `Tests/InputEngineTests/PointKindInputTests.swift` |
| CONTENT-15 | `host-scroll-map-closed` | `Tests/InputEngineTests/ExactScrollTests.swift` |
| CONTENT-16 | `content-outside`, `content-outside-tap` | `apps/ClientAppleTests/ContentTouchOutsideTests.swift` |
| CONTENT-17 | `content-spoken-hold` | `apps/ClientAppleTests/ContentTouchWireTests.swift` |

`formal/TouchContent.tla` holds the button, the scroll, the order of the events and the number of the answer.
