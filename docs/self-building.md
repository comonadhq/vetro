# Self-Building Vetro With Billing Disabled

Vetro is MIT-licensed open-source software.

The macOS `Host` application is always free. The App Store `Client` build sells one plan through on-device `StoreKit` 2 to fund development, notarization, and maintenance.

You can compile Vetro from source with billing disabled. Self-built binaries unlock all local, BYO transport, and self-hosted relay features with zero `StoreKit` prompts and zero telemetry. Comonad Limited hosts no relay servers today, so a self-build uses the same local, Tailscale, and Cloudflare routes as the apps we distribute.

## Prerequisites

- macOS 27 or later, on Apple silicon.
- iOS 27 or iPadOS 27 or later for the `Client`.
- Xcode 27 or later.
- `XcodeGen` installed with Homebrew (`brew install xcodegen`).
- Go 1.27.4, the version on the `go` line of `Packages/VetroTailnet/go/go.mod`.
- An Apple ID for Xcode code signatures. A free account signs personal builds for 7 days. A paid Developer account from Apple signs builds for 1 year.

## 1. Clone and test core packages

```sh
git clone https://github.com/comonadhq/vetro.git
cd vetro
swift test -Xswiftc -warnings-as-errors
```

The root Swift packages use a fake tailnet driver, so these tests do not need Go.

## 2. Build the tailnet library

`VetroHost` and `VetroClient` link the Go library `VetroTailnetGo.xcframework`. Its Go module is in `Packages/VetroTailnet/go`.

Build the library, then generate the Xcode project:

```sh
scripts/build-tailnet-xcframework.sh
xcodegen generate --project apps
```

The script builds one slice each for macOS, iOS and iOS Simulator into `Packages/VetroTailnet/build/VetroTailnetGo.xcframework`. Each slice is for Apple silicon and requires version 27.0. Then the script prints the SHA-256 of the xcframework.

`project.yml` links that path into both apps. So the xcframework must exist before you run `xcodegen generate --project apps`. The package tests (`swift test --package-path Packages/VetroTailnet`) also need it.

The script builds with the Go build tags in `Packages/VetroTailnet/go/build-tags`. That file holds one comma-separated line, `ts_omit_logtail,ts_omit_cachenetmap,ts_omit_favorites,ts_omit_serviceclientprefs,ts_omit_webclient`. The first four tags remove features that write plaintext to the state directory, such as the node log buffer and the netmap cache. When the build does not have those four tags, the node does not start. The `ts_omit_webclient` tag removes the unused prebuilt Tailscale web client assets.

The build keeps Tailnet Lock, so on a locked tailnet the node examines the key signature of each peer. On such a tailnet, `tsnet` writes public Tailnet Lock data in plaintext under `tka-profiles/` in the state directory. That data holds the public lock keys, the disablement values and the state IDs. It holds no node name and no tailnet address.

Run the Go tests with the same tags:

```sh
go -C Packages/VetroTailnet/go test -tags "$(tr -d '[:space:]' < Packages/VetroTailnet/go/build-tags)" ./...
```

The script runs Go in a fixed environment, so two builds give the same bytes:

- It sets `umask 022`, because `ar` writes the file mode of each object into its archive member header.
- It sets `GOTOOLCHAIN` to the version on the `go` line of `go.mod`.
- It builds with `-trimpath`, `-buildvcs=false`, an empty build ID, `ZERO_AR_DATE=1` and `SOURCE_DATE_EPOCH=0`.

### Compare your build with the published checksum

```sh
scripts/build-tailnet-xcframework.sh --verify
```

The `--verify` mode builds the library twice, at two paths with new Go build caches. It passes only when both hashes are equal to the `sha256` line of `Packages/VetroTailnet/VetroTailnetGo.xcframework.sha256`.

The `xcode-build` line of that file names the Xcode build that made the checksum, `27B52` (Xcode 27.2). The `--verify` mode stops when `xcodebuild -version` shows a different build. Select the pinned Xcode with `xcode-select` or `DEVELOPER_DIR` before you run it.

When both hashes are equal but the committed one is different, the script writes the new checksum file to `Packages/VetroTailnet/build/VetroTailnetGo.xcframework.sha256` and stops.

### Write a new checksum

```sh
scripts/build-tailnet-xcframework.sh --write-checksum
```

The `--write-checksum` mode builds the library once. Then it writes the checksum file again with the Xcode build, the hash of the xcframework and the hash of each file. Use it only after you change the Go module or the pinned Xcode build.

The library has no billing code. Self-builds keep `VETRO_DISABLE_BILLING`, as the next section shows.

## 3. Disable billing at compile time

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
2. Select your Apple Developer team on `VetroHost`, `VetroKeeper` and `VetroClient`.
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

## 4. Update your self-build

```sh
git pull --ff-only origin main
scripts/build-tailnet-xcframework.sh
xcodegen generate --project apps
swift test -Xswiftc -warnings-as-errors -Xswiftc -DVETRO_DISABLE_BILLING
```

Rebuild `VetroHostSelfHosted` and `VetroClientSelfHosted` after each pull.
