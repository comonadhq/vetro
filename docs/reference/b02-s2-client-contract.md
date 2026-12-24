# B02/S2 Client Foldable Poses, Device Groups, Face ID, and StoreKit Contract

This document maps the criteria of B02/S2 to automated Swift Testing controls.

## Acceptance criteria

- Given iOS 27.1+ fold geometry states through the fold adapter, then tabletop, compact, and vertical poses render without overlap [criterion:CLI-POSE-1].
- Given `SKTestSession` `.storekit` scenarios (purchase, offline LAN check, non-destructive downgrade, `.pending`, restore) and `VETRO_DISABLE_BILLING`, then tier rules pass [criterion:CLI-TIER-1].
- Given Face ID lock enabled, on `.inactive` or background, then `ClientApple` blanks video before snapshot capture and blocks frames on cancel [criterion:CLI-FACE-1].
