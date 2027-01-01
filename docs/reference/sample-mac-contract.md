# Sample Mac Contract

This document gives the rules for the drawn Mac inside the Client. The plan `docs/plans/first-day-journey.md` holds the decision (D28). ADR 0014 says why the sample needs no plan.

## What it is

- The sample Mac is a drawing that answers input. It is no Host. It has no key, no Transport Route and no Session.
- `SampleDesktop` draws three windows, the menu bar and the Dock (`apps/ClientApple/Sample/SampleDesktop.swift`). The same drawing gives the Mac picture of the test screens and of the release pictures.
- `SampleMac` is the pure step from one input to the next desktop (`apps/ClientApple/Sample/SampleMac.swift`). It has no clock, no network and no saved state.
- `SampleVisit` holds one visit: the drawing, the renderer and an own `WorkspaceStore` (`apps/ClientApple/Sample/SampleVisit.swift`). The store of the app never becomes connected.

## Input

- A click brings a window to the front. A click on a task turns its tick.
- A drag moves the window under the pointer. The title bar stays on the desktop, and 80 points of it stay reachable.
- A scroll moves the page of Trip Plan inside its range, wherever the pointer is. So each scroll has an effect that a person sees.
- Keys and spoken words write into the last line of Trip Plan. Return makes a task of it, with 6 tasks at most. After that, Return is a refused key, and the gray line goes away. The line keeps its last 400 characters.
- After each word, the picture moves so that the line stays above a floating keyboard, as with a text field of a real Mac.
- A hardware keyboard writes the letter that iOS gives for its key. The drawn Mac has no keyboard layout of its own.
- A place or a key that the drawing cannot serve adds 1 to `refusals` and changes nothing else. The Client then says "This works with your own Mac." for 6 seconds, or 20 seconds with VoiceOver.
- The input takes the present path of the Client up to the transport. There, `playSample` gives the event to the drawing and to the practice cards. No frame and no ping exist.

## Visit

- With no paired Mac, the first screen has the button Try a Sample Mac below Scan the Code. At the largest text sizes, the button is at the end of the page.
- The sample opens at once and asks for nothing. The practice cards lead the person. The badge Sample Mac stays above the picture, and a tap on it ends the sample.
- Pointer, Touch, Split View, Keyboard, zoom and dictation work. The first tap on the microphone key brings the question of iOS. Commands, Windows and This Mac open one page that names the functions of a real Mac.
- A start of a real Session and each open page of Vetro end the sample. A pairing link is one example.
- After the end, the headline of the first screen says that it was a sample. The headline comes back at the next start of Vetro.
- The Client draws each word of the desktop in the language of the person.

## Picture

- `HardwareVideoRenderer.present` shows a drawn picture in the same layer as a real one. The input opens only when the layer shows it.
- The drawing runs away from the main actor, one picture at a time. Each picture starts from the newest desktop, and the last picture always shows it.
- A finished picture also shows when the desktop changed in the meantime. So a window follows a long drag and does not stand still until the finger rests.
- After the background, the renderer asks for one new picture. No picture goes to the layer while Vetro is not active.

## Cover and App Lock

- The sample gets the cover of a real Mac, also with no paired Mac. The store of the app installs it and uses the zoom and the picture of the sample.
- App Lock takes the sample off the screen and closes its open page. After the match, the same windows and the same text are there, and the input works.
- The microphone question of the sample counts as a question of Vetro (`docs/reference/privacy-level-contract.md`).

## What stays untouched

- The visit makes no transport, reads no plan and starts no free day. Its store refuses each start of a Session.
- Its Macs, keys, groups and choices stay in memory. The size of the split has a place of its own. The Client empties it at the start and at the end of the visit.
- Widgets, Siri, the Live Activity, the history and the alerts see nothing.
- Vetro opens no connection. A missing speech file is the one possible download. It comes from Apple, and only after a question.
- The rule `sample_mac_stays_a_drawing` of `.swiftlint.yml` keeps stores and networks out of the drawing.

## Limits

- The iPhone Keyboard, sound, files, the clipboard, Ask, the game pad and Face ID are not a part of the sample.
- VoiceOver does not read the drawn windows, as with the picture of a real Mac.
- Nobody tried the sample on a real iPhone or a real iPad yet. This try comes before the release (D27): the first microphone question, VoiceOver, a hardware keyboard, Airplane Mode and the time of one picture.

## Acceptance criteria

- Given any order of inputs, also with wrong numbers, then each window stays reachable and the page stays inside its range [criterion:SAMPLE-STEP-1].
- Given a drawn picture, then the input opens only for its own surface [criterion:SAMPLE-PICTURE-1].
- Given a person with no Mac, then 1 tap opens the sample. Keys, words, clicks, slides and a long hold change it, and a refused thing says so [criterion:SAMPLE-VISIT-1].
- Given a start of a real Session, End Session or an open page of Vetro, then the sample ends and its store goes away. The sample itself starts no Session [criterion:SAMPLE-END-1].
- Given an inactive moment, then the cover hides the sample. Given App Lock, then the match brings back the same text [criterion:SAMPLE-COVER-1].
- Given a full visit, then no saved value, history entry, widget, transport or StoreKit call of the app changes [criterion:SAMPLE-ALONE-1].
- Given each of the 9 languages, then each drawn word fits its place [criterion:SAMPLE-WORDS-1].
- Given each direction and the largest text, then the badge stays in reach and covers no control [criterion:SAMPLE-BADGE-1].
- Given the Release archive, then it has the button of the sample and no picture of a test [criterion:SAMPLE-ARCHIVE-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| SAMPLE-STEP-1 | `sample-mac-click`, `sample-mac-drag`, `sample-mac-refusal`, `sample-mac-text`, `sample-mac-scroll`, `sample-mac-kind`, `sample-mac-undo`, `sample-mac-law` | `apps/ClientAppleTests/SampleMacTests.swift` |
| SAMPLE-PICTURE-1 | `sample-mac-picture`, `sample-mac-picture-old`, `sample-mac-picture-time` | `apps/ClientAppleTests/SampleMacPictureTests.swift` |
| SAMPLE-VISIT-1 | `sample-visit-input`, `sample-visit-hold`, `sample-visit-touch`, `sample-visit-slide`, `sample-visit-notice`, `sample-visit-own-mac`, `sample-visit-line`, `sample-visit-hardware` | `apps/ClientAppleTests/SampleVisitTests.swift` |
| SAMPLE-VISIT-1 | `sample-journey` | `apps/ClientAppleUITests/SampleMacUITests.swift` |
| SAMPLE-END-1 | `sample-visit-end`, `sample-visit-end-session`, `sample-visit-no-session` | `apps/ClientAppleTests/SampleVisitTests.swift` |
| SAMPLE-END-1 | `sample-page-ends-it` | `apps/ClientAppleTests/SampleCoverTests.swift` |
| SAMPLE-COVER-1 | `sample-cover`, `sample-cover-picture`, `sample-microphone`, `sample-lock` | `apps/ClientAppleTests/SampleCoverTests.swift` |
| SAMPLE-ALONE-1 | `sample-isolation`, `sample-split-place` | `apps/ClientAppleTests/SampleIsolationTests.swift` |
| SAMPLE-WORDS-1 | `sample-words-fit` | `apps/ClientAppleTests/SampleWordsTests.swift` |
| SAMPLE-BADGE-1 | `sample-badge-stays`, `sample-voiceover` | `apps/ClientAppleUITests/SampleMacUITests.swift` |
| SAMPLE-ARCHIVE-1 | `client-release-archive` | `scripts/verify-client-release-archive.sh` |
