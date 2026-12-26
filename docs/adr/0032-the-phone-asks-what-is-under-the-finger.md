# 0032. The phone asks what is under the finger, and only the phone presses

Status: Accepted
Date: 2026-12-25
Ticket: #260
Supersedes: none
Amends: none

## Context

In the Touch model, one finger that slides holds the left button. So a page selects text and does not scroll. An iPad user expects a scroll on a page and a move on a window title.

Only the Mac knows what is at a point. Its accessibility service gives the role of each element. An answer needs one trip over the network, and the ticket permits 50 ms. On a cellular network the trip can take longer.

The phone owns each held button today. Each way that ends a touch lifts the button one time, and the tests prove it.

## Decisions

### D1. The phone asks, the Mac answers with one byte, and the phone presses

At the touch down, the phone sends the point. The Mac answers with a kind: unknown, page, text, selected text, handle or movable. The phone then sends the scroll and button events that exist today. The Mac never injects an event for a question.

### D2. The phone waits 50 ms at most

With no answer in that time, a slide scrolls. After an answer that took longer, the next touch does not wait. A late answer changes a scroll into a move only for a handle, because a scroll cannot move a handle away.

### D3. A hold is the same in each app

A hold of 0.5 seconds shows a ring. A lift then opens the context menu, and a slide moves the thing. In a text field the hold selects the word, and a slide extends the selection. So a person can always move a thing, also with no answer.

### D4. The answer holds no content

The Mac sends no role, no name, no text, no frame and no app. It logs none of them. It sends nothing while input is blocked, for a password field and for a window that the person does not share.

> Amended 2026-12-26: If input becomes blocked while the Mac sends the answer, it sends `unknown` instead of the kind. The Session stays open.

## Domain and effects

Terms. Host, Client, Session

```domain
context Client
agg  PictureTouch @ apps/ClientApple/Input/DirectPictureTouchEngine.swift: DirectPictureTouchEngine
inv  TC1 PictureTouch: a press needs an answer handle or movable for this touch, or a hold, or a tap
inv  TC2 PictureTouch: an answer with another number changes nothing
inv  TC3 PictureTouch: the picture never holds a button and an open scroll together
step answer : PointKind -> Eff<never, never, TrackpadGestureOutput>
law  L1 TC1 each kind gives one row of the gesture table    check: prop content-move-table
law  L2 TC2 each other number gives no event                 check: tla TouchContent.OldAnswerChangesNothing
law  L3 TC3 the cancel of a scroll goes before the press     check: tla TouchContent.NeverBoth
rung R4
```

## Consequences

- One finger scrolls a page, a list and text with momentum. A title, a slider and a divider move at once.
- On a network that is slower than 50 ms, a canvas or a slider needs a hold before the slide.
- An older Mac or an older phone keeps the behavior of today, byte for byte.
- The Mac needs the accessibility permission for the answer. It already needs the permission for input.
- The present ways that lift a button also cover the new moves, because the phone still owns the button.

## Alternatives considered

- The Mac decides, and the phone sends the finger. Rejected because the Mac then injects from its own clock and owns a second held button. It is better on a slow network, so a later decision can add it with its own bit.
- The phone starts a scroll at once, and the Mac corrects it. Rejected because the Mac then replays a press after the finger left the glass.
- The Mac sends a map of all things on the screen. Rejected because the map tells more about the screen than one question, and it is old after each scroll.
- One switch for the old drag. Rejected because a hold and a slide moves in each app.
