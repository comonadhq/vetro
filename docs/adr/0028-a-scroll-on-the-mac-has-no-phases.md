# 0028. A scroll on the Mac has no phases, except on a map

Status: Accepted
Date: 2026-12-25
Ticket: #293
Supersedes: none
Amends: none

## Context

The phone sends each scroll as steps with a distance, and it makes its own coast after a lift. The Host posted these steps as the scroll of a trackpad, with a phase on each event.

Seven runs of a probe on macOS 27 (`#293`) measured what the Mac does with it:

| Case | Sent | With phases | With no phases |
|---|---|---|---|
| A fast scroll with the coast of the phone, in a list | 508 | 154 to 514 | 508 each time |
| A network pause of 100 ms, then a burst, in a list | 240 | 255 to 2465 | 240 each time |
| A second list, 50 ms after the first one | 120 | 0 each time | 100 to 120 |
| A web page | 508 | 508 each time | 508 each time |
| Maps, and a map view of an app | 120 | moves | zooms, or does nothing |

With phases, a list calculates a speed from the times of the events and adds its own coast. After a scroll, it also keeps the next scroll for approximately 300 ms, also when the pointer is on another list.

## Decisions

### D1. The Host posts each scroll step with no phase, also in the coast

The phone keeps the coast, because the finger is there, and a new touch stops it at once.

### D2. Only a map keeps the phases

A map is an `AXImage` at the pointer with no `AXScrollArea` and no `AXWebArea` above it (`MapRule`). The probe found these roles in Maps, in a Catalyst map, in an AppKit map and in a SwiftUI map.

### D3. The Host asks for the place one time at the start of a scroll

The question has its own queue. After 50 ms with no answer, the scroll has no phases. One scroll never changes its way.

## Domain and effects

Terms. Host, Client, Session

```domain
context Host
agg  Scroll @ Sources/InputEngine/ScrollGate.swift: ScrollGate
inv  SC1 Scroll: the posted steps have the sum of the phone, in the order of the phone
inv  SC2 Scroll: one scroll has one way, with phases or with no phases
inv  SC3 Scroll: only a map has phases
cap  ScrollPlaceReader [clock] @ Sources/AccessibilityReader/ScrollPlaceReader.swift: isMap(read)
law  L1 SC1 whole steps have the sum of the phone            check: prop host-scroll-sum
law  L2 SC2 a late answer changes nothing                    check: tla ExactScroll.OneScrollKeepsItsWay
law  L3 SC3 the table of roles gives the maps                check: prop scroll-map-table
rung R4
```

## Consequences

- A list moves exactly as far as the phone says, also after a network pause.
- A list has no rubber band at its end.
- A picture outside a list, for example in a chat, counts as a map. A scroll there works as before.
- A map that an app draws by itself can have other roles. It then zooms, until `MapRule` knows its roles.

> Amended 2027-01-01: The seven runs of the probe had no board of Freeform and no sideways scroll on a page with an earlier page. D1 gives both no phases, unless `MapRule` finds a map there. macOS uses the phases for the swipe between two pages. So a sideways scroll in Safari possibly goes back no page any more. Nobody tried one of the two on a real Mac yet. Row L4 of `docs/reference/first-day-device-walk.md` does this, and its two results come here.

## Alternatives considered

- **A rest between the steps.** Each length of rest gave other wrong distances.
- **The event times of the phone.** They made the result equal in each run, but still wrong.
- **A list of app names.** It is never complete, and each new map app needs an update.
- **Phases for each view with no list above it.** Catalyst apps name no list, so their lists stay wrong.
