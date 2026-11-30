# Self-Building Vetro (With Billing Disabled)

Vetro is MIT-licensed open-source software.

The macOS host app is always free. The official iOS and iPadOS App Store build includes an optional subscription handled on-device by StoreKit 2 to fund ongoing development, notarization, and maintenance.

You can compile Vetro yourself from this repository with billing disabled. Self-built binaries unlock all features locally with zero StoreKit prompts, zero license servers, and zero telemetry.

## Prerequisites

- macOS 15 or later on Apple Silicon or Intel.
- Xcode 16 or later (Swift 6.0+).
- An Apple ID for Xcode signing. A free Apple Developer account signs personal builds for 7 days. A paid Apple Developer Program account signs for 1 year.

## 1. Clone and Verify Core Packages

```sh
git clone https://github.com/comonadhq/vetro.git
cd vetro
swift test -Xswiftc -warnings-as-errors
```

## 2. Disable Billing via the Compile-Time Flag

Vetro isolates entitlement checks behind a single Swift compilation condition: `VETRO_DISABLE_BILLING`.

When `VETRO_DISABLE_BILLING` is set:

- `EntitlementMode.current` resolves to `.selfBuilt` at compile time.
- StoreKit 2 purchase flows and paywall views do not compile into the binary.
- All remote control features stay unlocked on your devices.

### SwiftPM Build Flag (Core and CLI Targets)

```sh
swift build -c release -Xswiftc -DVETRO_DISABLE_BILLING
```

### Xcode Build Configuration (iOS, iPadOS, and macOS App Targets, M1+)

1. Open the Xcode workspace or project in `apps/`.
2. Select your personal Signing Team and change the bundle identifier prefix (for example, `com.yourname.vetro.client` and `com.yourname.vetro.host`).
3. Open **Build Settings** -> **Swift Compiler - Custom Flags** -> **Active Compilation Conditions**.
4. Add `VETRO_DISABLE_BILLING` to both `Debug` and `Release` configurations, or select the provided `SelfHosted.xcconfig` file.
5. Build and run on your iPhone, iPad, or Mac (`Cmd+R`).

### Command-Line `xcodebuild` Example (M1+)

```sh
xcodebuild \
  -scheme VetroClient \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) VETRO_DISABLE_BILLING' \
  DEVELOPMENT_TEAM='<YOUR_TEAM_ID>' \
  PRODUCT_BUNDLE_IDENTIFIER='com.yourname.vetro.client' \
  build
```

## 3. Keep Your Self-Build Up to Date

```sh
git pull --ff-only origin main
swift test -Xswiftc -warnings-as-errors
```

Then rebuild the app targets in Xcode using the same `VETRO_DISABLE_BILLING` flag.
