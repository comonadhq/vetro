# B02/S2 Client Foldable Poses, Device Groups, Face ID, and StoreKit Contract

This document maps the criteria of B02/S2 to automated Swift Testing controls.

## Acceptance criteria

- Given iOS 27.1+ fold geometry states through the fold adapter, then tabletop, compact, and vertical poses render without overlap [criterion:CLI-POSE-1].
- Given `SKTestSession` `.storekit` scenarios (purchase, offline LAN check, end of a plan, `.pending`, restore) and `VETRO_DISABLE_BILLING`, then the plan rules pass [criterion:CLI-TIER-1].
- Given App Lock on, then an inactive moment covers the window and keeps the video. The background blanks the video before the snapshot and locks. A cancelled check draws no frame [criterion:CLI-FACE-1].
