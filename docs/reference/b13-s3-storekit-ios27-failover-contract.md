# B13/S3 StoreKit Tier Tests, iOS 27 Privacy Flush, and Failover Model Contract

This document gives the facts of the B13/S3 code, each with its file.
It maps the criteria of B13/S3 to automated controls.
The plan in `docs/plans/vetro-v1/B13.md` records the decisions of this change.

## StoreKit tier test reliability

- `StoreKitEntitlementAdapter.stopObservingUpdates` cancels `updatesTask` and awaits `task?.value` before returning (`apps/ClientApple/Billing/StoreKitEntitlementAdapter.swift`).
- `LiveStoreKitBillingClient.observeTransactionUpdates` checks `Task.isCancelled` before finishing transactions and notifying callers.
- `withCleanStoreKitSession` resets transactions, subscribes to `Storefront.updates` before changing storefronts back to `"USA"`, and checks `Storefront.current` (`apps/ClientAppleTests/ClientTierAndGroupsTests+StoreKitSession.swift`).
- `storeKitTestSessionCoversAllTierLifecycleScenarios` buffers `onChange` snapshots in an `AsyncStream` and awaits downgrade through `refundTransaction` before Ask-to-Buy (`apps/ClientAppleTests/ClientTierAndGroupsTests.swift`). It awaits the approved snapshot before `restorePurchases()` and awaits `stopObservingUpdates()` before cleanup.
- `waitUntilMainActor` drops the fixed 5 s deadline and waits until the condition holds or the 1 min suite limit cancels the task.
- `stopObservingUpdatesWaitsForInFlightUpdateTaskToExit` uses a gated client to verify `stopObservingUpdates` waits for the update task to exit (`apps/ClientAppleTests/ClientTierAndGroupsTests+StoreKitSession.swift`).

## iOS 27 video layer privacy flush and newest-iOS CI

- `AVSampleBufferDisplaySink` moves into its own file (`apps/ClientApple/Video/AVSampleBufferDisplaySink.swift`).
- `AVSampleBufferDisplaySink.flushAndRemoveDisplayedImage` flushes the previous layer and replaces `displayLayer` synchronously with a new `AVSampleBufferDisplayLayer` in the same superlayer and frame.
- `AVSampleBufferDisplaySink` sends each sample through an `AVSampleBufferVideoRenderer.Receiver`. A decode error arrives as a rendering event, also when no next frame comes.
- `AVSampleBufferDisplaySink` rebinds rendering events, readiness, and `DisplayPresentationObserver` on the replacement layer while preserving `isPresentationTrackingEnabled`.
- `HardwareVideoRenderer` tracks `displayLayerRevision` through `@Observable` so SwiftUI rebinds the replacement layer (`apps/ClientApple/Video/HardwareVideoRenderer.swift`).
- `SampleBufferLayerRepresentable` resolves `renderer.displayLayer` on demand, and `DisplayLayerContainerView` holds `attachedLayer` weakly so SwiftUI does not retain the replaced layer (`apps/ClientApple/UI/VideoDisplaySurfaceView.swift`).
- `privacyFlushReplacesAndReleasesDisplayLayerThenResumesOnUnlock` verifies layer replacement, deallocation, nil `displayedPixelBuffer()`, and post-unlock keyframe rendering (`apps/ClientAppleTests/FaceIDLockTests+PrivacyFlush.swift`).
- `.github/workflows/ci.yml` runs `VetroClient` tests in the job `mac` on `xcode-27`, on the newest iOS simulator with `SKTestSession` priming. It also builds `VetroClientSelfHosted` and runs the 2 suites that depend on the self-build mode.

## Failover formal model

- `formal/TransportFailoverSafety.tla` holds the order of the routes, the end of both lanes, the release of held input and the plan.
- `SessionNeedsPlan` holds that a failover with no plan starts no probe. `scripts/verify-plan-tla.sh` checks it with 2 planted faults.

## Acceptance criteria

- `stopObservingUpdates` awaits its cancelled task, and `ClientTierAndGroupsTests` waits on `onChange` and `Storefront.updates`. Ten strict-pool background runs pass on iOS 26.5 and iOS 27.2 [criterion:STOREKIT-1].
- Privacy flush replaces `AVSampleBufferDisplayLayer` synchronously so `displayedPixelBuffer()` returns nil on iOS 27. Rendering resumes after unlock, and CI tests the newest iOS simulator [criterion:IOS27-FLUSH-1].
- A failover with no plan starts no probe, in `formal/TransportFailoverSafety.tla` and in the Client [criterion:FAILOVER-MODEL-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| STOREKIT-1 | `client-storekit-tiers` | `apps/ClientAppleTests/ClientTierAndGroupsTests.swift` | "StoreKit 2 verifies purchase, offline, downgrade, pending, restore" |
| STOREKIT-1 | `storekit-observer-teardown` | `apps/ClientAppleTests/ClientTierAndGroupsTests+StoreKitSession.swift` | "stopObservingUpdates awaits in-flight transaction update exit" |
| IOS27-FLUSH-1 | `client-privacy-flush-ios27` | `apps/ClientAppleTests/FaceIDLockTests+PrivacyFlush.swift` | "Privacy flush replaces and releases the display layer" |
| FAILOVER-MODEL-1 | `client-plan-access` | `apps/ClientAppleTests/ClientPlanAccessTests.swift` | "With no plan a start path starts nothing and opens the payment page" |

These tests also guard the criteria, with no marker:

- STOREKIT-1: "A GBR test storefront reaches the upgrade sheet as the United Kingdom line" in `apps/ClientAppleTests/ClientTierAndGroupsTests+UpgradeSheet.swift`.
- IOS27-FLUSH-1: "Deactivation installs opaque window cover synchronously and clears displayed video frame" and "Scene background notification alone installs and raises opaque window cover synchronously" in `apps/ClientAppleTests/FaceIDLockTests.swift`.

## Formal model

- `SessionNeedsPlan`, `OrderedRoutePriority`, `SymmetricTeardownAndInputRelease`, `EpochFencedCongestion` and `DroppedInputsEventuallyRelease` pass under TLC with one worker.
