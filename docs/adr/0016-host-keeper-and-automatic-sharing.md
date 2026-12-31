# 0016. Vetro for Mac shares after one setup, and a small helper opens it again

Status: Accepted
Date: 2026-12-24
Ticket: #261
Supersedes: none
Amends: none
Amended by: 0035

## Context

Vetro for Mac did not share after a launch, and macOS did not open it after a fault. A person who was away could not reach the Mac until someone clicked on it.

`SMAppService.h` in the macOS 27 SDK gives these rules:

- The main application starts at each login. It gets no new start after a fault.
- A login item helper starts at once and at each login. macOS starts it again when it crashes or ends with an error.
- A changed LaunchAgent must be registered again, or it may not launch.

## Decisions

### D1. One saved choice says if the Mac shares

The Host saves one value: not set, on or off. A setup screen sets it one time. Start Sharing and Stop Sharing change it, and nothing else does. A quit and an update do not change it.

### D2. The Mac listens only for a paired phone or an open setup step

One pass compares that choice, the paired devices and the open setup work with the listener. With no paired phone, the Mac listens only while Pair Device or Remote Access is open, or while a sign-in is in progress.

> Amended 2026-12-24: With no paired phone, a Quick Tunnel and a tunnel with a token also keep the listener until they end. The Mac cannot restore such a tunnel, and Pair Device needs its address.

### D3. A login item helper opens Vetro for Mac

`VetroKeeper` lives in `Contents/Library/LoginItems` and replaces the main application as the login item. It waits on a lock file that the Mac app holds. A free lock with no quit mark means a fault, and the helper then opens the Mac app. After a quit, the app stays closed until the owner opens it or signs in again.

### D4. The first line says if a phone can connect

One pure function gives one line and at most one step. The menu bar panel and the window show it first. It replaces the permission banners and the other status texts.

## Domain and effects

Terms. Host, Client, Pairing, Session

```domain
context Host
agg  HostSharing @ apps/HostMac/State/HostSharingState.swift: HostSharingState
inv  SS1 HostSharing: a stop by the owner closes the listener and stays off after each later launch
inv  SS2 HostSharing: with no paired device and no open setup step, the Host has no listener
cap  LoginItemPort [env] @ apps/HostMac/Updates/HostLaunchAtStartupController.swift: setEnabled(write)
law  L1 SS1 a stop during a start leaves no listener   check: tla HostSelfStart.NoListenerWithoutTheOwner
law  L2 SS2 a pass with no device and no setup work stops the listener   check: tla HostSelfStart.NoListenerForNobody
```

## Consequences

- The owner sees the setup one time after this update, also when the Mac already shares.
- System Settings lists one more background item, with the name Vetro for Mac.
- A Mac with a paired phone has an open port on the local network. Noise still refuses each device that is not paired.
- The Mac cannot share before sign-in, and the setup says so.
- A hang gets no new start, because the Mac app still holds the lock.

## Alternatives considered

- Keep the main application as the login item. Rejected because macOS does not open it after a fault.
- Run the Mac app from a LaunchAgent. Rejected because each update changes the program, and macOS may not launch it before a new registration.
- Two saved values, one for the present and one for the next launch. Rejected because the owner then has two switches for one thing.
- Open the listener always. Rejected because a Mac with no paired phone has no reason to listen.

> Amended 2026-12-24: `VetroKeeper` has a second job (`B20/S5`). The Mac app starts it as a child process with the arguments `only-this-display <displayID>`. It then holds the mirror of the Mac screens and does not watch the Mac app. The login item starts it with no argument, so that job does not change.

> Amended 2026-12-25: `VetroKeeper` has a third job (`B22/S4`). The Mac app starts it as a child process with the arguments `black-screens <displayID>`. It then shows a black window on each Mac screen and ends when its pipe closes. The two other jobs do not change.

> Amended 2026-12-31: While the Host shares on the local network, Bonjour advertises the Mac's name and identifier so nearby devices can discover it (`docs/reference/b06-s6-release-security-audit.md` finding 10). Other devices on the same local network can see that name and identifier, while Noise still refuses every unpaired device and pairing requires local approval on the Mac.

> Amended 2026-12-31: ADR 0035 replaces the setup screen of D1. The click on Show the Code turns sharing on, and only Done ends the setup. `VetroKeeper` has two more jobs: `screen-access` reads the screen permission of a new start, and `reopen <path>` opens the Mac app after its own restart. The login item starts the helper with no argument, so its watch does not change.
