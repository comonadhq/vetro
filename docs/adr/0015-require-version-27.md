# 0015. The apps require macOS 27, iOS 27 and iPadOS 27

Status: Accepted
Date: 2026-12-23
Ticket: #268
Supersedes: none
Amends: 0005 D3

## Context

ADR 0005 D3 set macOS 26 and iOS 26 as the first supported versions. No stable release exists, and version 27 is public since September 2026.

The owner wants the best interface for version 27 and later. Each older version needs its own simulator run, its own screen check and often its own code path. The build machines on GitHub run macOS 27.0.1 with Xcode 27.2.

macOS 27 runs only on Apple silicon. An Intel Mac stops at macOS 26.

## Decisions

### D1. Each app target and each Swift package requires version 27.0

`VetroHost` requires macOS 27.0. `VetroClient` and its extensions require iOS 27.0 and iPadOS 27.0. Fold layouts keep their check for iOS 27.1, because the fold interface came with that version.

### D2. Our Mac programs have only the Apple silicon part

`project.yml` builds the Mac targets for `arm64`. The Sparkle framework comes ready built and keeps its two parts. No Mac that runs macOS 27 can use an Intel part.

### D3. A Mac on macOS 26 keeps the last beta

The Sparkle feed gives `minimumSystemVersion` 27.0 to each new release, so an older Mac gets no update that it cannot open. The last pre-release for macOS 26 and Intel is 1.0.0-rc.5, or a later one from before this change. When a phone checks such a Mac for updates, it says that the Mac cannot run the newest version. The website names version 27 from the first release that requires it.

## Domain and effects

Terms. none

None. A minimum version changes no domain rule, and `scripts/verify-host-dmg-packaging.sh` checks it in the feed, the cask and the build settings.

## Consequences

- Owners of Intel Macs cannot use Vetro v1.0. The last pre-release stays available for them on GitHub with no new functions. The next beta replaces it in the Homebrew cask.
- The Mac app is smaller and builds in less time, because it has one part.
- New interfaces of version 27 need no second code path.
- Dictation, the Mac sound and the picture use the interfaces of version 27, because the older interfaces are deprecated.
- The picture uses the video receiver of iOS 27. In the simulator it shows a frame in 3 ms, and the older interface needed 15 ms.

## Alternatives considered

- Keep version 26. Rejected by the owner, because each screen then needs a second check and a second look.
- Require 27.1 for the fold interface on each device. Rejected because one check in two files is enough.
