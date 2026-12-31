# Sample Mac Contract

This document gives the rules for the drawn Mac inside the Client. The plan `docs/plans/first-day-journey.md` holds the decision (D28).

## What it is

- The sample Mac is a drawing that answers input. It is no Host. It has no key, no Transport Route and no Session.
- `SampleDesktop` draws three windows, the menu bar and the Dock (`apps/ClientApple/Sample/SampleDesktop.swift`). The same drawing gives the Mac picture of the test screens and of the release pictures.
- `SampleMac` is the pure step from one input to the next desktop (`apps/ClientApple/Sample/SampleMac.swift`). It has no clock, no network and no saved state.

## Input

- A click brings a window to the front. A click on a task turns its tick.
- A drag moves the window under the pointer. The title bar stays on the desktop, and 80 points of it stay reachable.
- A scroll over Trip Plan moves its page inside its range.
- Keys and spoken words write into the last line of Trip Plan. Return makes a task of it, with 6 tasks at most. The line keeps its last 400 characters.
- A place or a key that the drawing cannot serve adds 1 to `refusals` and changes nothing else. A page can then say that this works with the own Mac of the person.

## Picture

- `HardwareVideoRenderer.present` shows a drawn picture in the same layer as a real one. The input opens only when the layer shows it.
- After the background, the renderer asks for one new picture.

## Acceptance criteria

- Given any order of inputs, also with wrong numbers, then each window stays reachable and the page stays inside its range [criterion:SAMPLE-STEP-1].
- Given a drawn picture, then the input opens only for its own surface [criterion:SAMPLE-PICTURE-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| SAMPLE-STEP-1 | `sample-mac-click`, `sample-mac-drag`, `sample-mac-refusal`, `sample-mac-text`, `sample-mac-scroll`, `sample-mac-kind`, `sample-mac-undo`, `sample-mac-law` | `apps/ClientAppleTests/SampleMacTests.swift` |
| SAMPLE-PICTURE-1 | `sample-mac-picture`, `sample-mac-picture-old`, `sample-mac-picture-time` | `apps/ClientAppleTests/SampleMacPictureTests.swift` |
