# 0035. One guided setup on the Mac asks macOS for one thing at a time

Status: Accepted
Date: 2026-12-31
Ticket: none
Supersedes: none
Amends: 0016

## Context

A new person first saw two switches about sharing and restarts. Then a code, a warning about a permission and a blue Done competed on one page. macOS restarts an app after a change of Screen Recording, and Vetro then often showed no window.

These facts come from macOS 27.3:

- macOS asks one time about Screen Recording. A later request is silent, so only the list in System Settings helps.
- macOS gives Screen Recording only to a new start of the app.
- For the control of all apps, macOS shows no question. A request only puts Vetro below `Recently Requested` in its list.
- macOS has no call that reads the permission for the local network. A refusal looks the same as an open question.

## Decisions

### D1. Facts select the page

`hostSetupPage` is a pure total function from facts to one page. The facts are the place of the app, the two permissions, the skipped permissions, Sharing, the paired devices and the open Session. Vetro saves no page number. So a restart, a crash or a removed permission always gives the correct page.

### D2. Only Done ends the setup

The Host saves one more value: open or finished. A Mac with a saved sharing choice and no such value counts as finished, so present owners never see the setup. A saved sharing choice alone never ends an open setup.

### D3. The click on Show the Code turns Sharing on

This replaces the setup screen of ADR 0016 D1. The button tells the person that macOS can ask about the local network. Then the Host listens for the first time. When a phone is already paired, Done or the sign-in button does the same, but only when the person made no choice before.

### D4. Only a click asks macOS

The first click for Screen Recording only asks. A later click asks and opens the list. After that click and the restart, Vetro takes one tiny picture one time, because the person started this step. The step ends only when the picture worked (`docs/reference/screen-access-contract.md`). The click for control asks and opens the list together, because macOS shows no question there. A look at a switch never opens a question. A picture can open one, so each other picture check needs its own click. A click on the menu bar icon counts as this click when no picture worked on this day. The person is then at the Mac.

While the list is open, the window of Vetro moves to the right edge of the screen. It never comes in front of System Settings by itself.

### D5. Vetro does not make a warning of macOS smaller

Vetro says that a strong warning comes and what Vetro does with the access. It does not say that the warning is normal, and it tells nobody to ignore it. Each permission has a quiet button to go on without it.

### D6. Short jobs of `VetroKeeper` go on when Vetro ends

- `screen-access` reads if a new start of Vetro has the screen, and it ends. Vetro starts it each second, but only on a visible page that waits for this answer. After the setup, these pages are Permissions, the guide of Ask and the menu.
- `reopen <path>` waits until its own Mac app has ended. Then it opens the app in front. It does nothing when another copy of Vetro runs already.
- `clear-copy` waits for the end of a copied pairing link, 10 minutes at most. Then it clears the clipboard, but only when the clipboard still holds this link (D8). So a forced end of Vetro leaves no old link there.

### D7. An app outside Applications moves itself only after a check of its signature

The copy must have the same signature as the running app. Only then does Vetro remove the download mark of the copy. When a copy with the same signature is already in Applications, Vetro opens that copy and changes nothing.

### D8. The pairing link exists only for the manual ticket

Copy Pairing Link gives the link of the ticket that asks for the 6 digits on both screens. The code for the camera gets no link. The link leaves the clipboard when its ticket ends, unless the clipboard holds something else by then.

### D9. Vetro stays inside the public screen permission

Vetro does not use the window picker of macOS. A person at the Mac must choose there, and the choice ends with the capture. A phone from outside could thus never start. Apple gives no public way to save that choice. Vetro also asks Apple for no special entitlement, and it uses no hidden setting. macOS can ask again from time to time, and Vetro tells people so with no number of days.

## Domain and effects

Terms. Host, Client, Pairing, Session, Sharing

```domain
context Host
agg  HostSetup @ apps/HostMac/State/HostSessionController+Setup.swift: HostSetupState
inv  GS1 HostSetup: only Done ends an open setup
inv  GS2 HostSetup: a restart shows the page of the saved facts
step hostSetupPage : HostSetupFacts -> HostSetupPage
law  L1 GS1 no other event ends an open setup   check: tla HostSelfStart.OnlyDoneEndsTheSetup
law  L2 GS2 each restart keeps the page   check: tla HostSelfStart.ARestartKeepsThePage
```

## Consequences

- A new owner makes four clicks in Vetro: two permissions, Show the Code and Done.
- While the setup is open, Vetro has a Dock icon. It has none after that.
- A person can close the setup window and go on later from the menu bar.
- The login item comes at Done and not at the start. A person who never clicks Done gets none.
- Nobody walked the setup on a clean Mac yet. The contract lists the open tries.

## Alternatives considered

- Save the number of the page. Rejected because a removed permission then shows the wrong page.
- Turn Sharing on when the code page opens. Rejected because a page that opens by itself is not a choice of the person.
- Bring Vetro to the front when a permission changes. Rejected because the window can then cover System Settings.
- Mark the clipboard for this Mac only. Rejected because the link must reach the phone.
