# Self-Building Vetro With Billing Disabled

Vetro is MIT-licensed open-source software.

The macOS `Host` application is always free. The App Store `Client` build uses on-device `StoreKit` 2 subscriptions to fund development, notarization, and maintenance.

You can compile Vetro from source with billing disabled. Self-built binaries unlock all local, BYO transport, and self-hosted relay features with zero `StoreKit` prompts and zero telemetry. Managed relays hosted by Comonad still require a Cloud Pro subscription.

## Prerequisites

- macOS 26 or later.
- iOS 26 or iPadOS 26 or later for the `Client`.
- Xcode 26 or later with Swift 6.2.
- `XcodeGen` installed with Homebrew (`brew install xcodegen`).
- An Apple ID for Xcode code signatures. A free account signs personal builds for 7 days. A paid Developer account from Apple signs builds for 1 year.

## 1. Clone and test core packages

```sh
git clone https://github.com/comonadhq/vetro.git
cd vetro
swift test -Xswiftc -warnings-as-errors
```

## 2. Disable billing at compile time

Vetro controls billing policy through one Swift compilation condition named `VETRO_DISABLE_BILLING`.

When you set `VETRO_DISABLE_BILLING`:

- `EntitlementMode.buildDefault` resolves to `.selfBuilt` at compile time.
- `StoreKit` 2 purchase flows stay inactive.
- Local, Tailscale, BYO `Cloudflare` Tunnel, and self-hosted relay features stay unlocked.

### Build Swift packages with billing disabled

```sh
swift test -Xswiftc -warnings-as-errors -Xswiftc -DVETRO_DISABLE_BILLING
swift build -c release -Xswiftc -DVETRO_DISABLE_BILLING
```

### Generate the Xcode project

Run `XcodeGen` from the repository root to generate `apps/Vetro.xcodeproj`.

```sh
xcodegen generate --project apps
```

The generated project includes `SelfHostedDebug` and `SelfHostedRelease` build configurations wired to `Config/SelfHosted.xcconfig`. That file appends `VETRO_DISABLE_BILLING` to `SWIFT_ACTIVE_COMPILATION_CONDITIONS`.

### Build in Xcode

1. Open `apps/Vetro.xcodeproj` in Xcode.
2. Select your Apple Developer team on `VetroHost` and `VetroClient`.
3. Set your own bundle identifier prefix such as `com.yourname.vetro.host` and `com.yourname.vetro.client`.
4. Choose the `VetroHostSelfHosted` or `VetroClientSelfHosted` scheme.
5. Build the app on your Mac, iPhone, or iPad.
6. Run the app on your target device.

### Build with `xcodebuild`

```sh
xcodebuild \
  -project apps/Vetro.xcodeproj \
  -scheme VetroClientSelfHosted \
  -configuration SelfHostedRelease \
  -destination 'generic/platform=iOS' \
  DEVELOPMENT_TEAM='<YOUR_TEAM_ID>' \
  PRODUCT_BUNDLE_IDENTIFIER='com.yourname.vetro.client' \
  build
```

## 3. Update your self-build

```sh
git pull --ff-only origin main
xcodegen generate --project apps
swift test -Xswiftc -warnings-as-errors -Xswiftc -DVETRO_DISABLE_BILLING
```

Rebuild `VetroHostSelfHosted` and `VetroClientSelfHosted` after each pull.
