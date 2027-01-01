# Architecture Decision Records

| ADR | Title | Status |
|---|---|---|
| [0001](0001-noise-ikpsk2-crypto.md) | Noise_IKpsk2 on Apple CryptoKit encrypts all application frames | Accepted |
| [0002](0002-three-transport-and-dual-wss.md) | Three-transport failover uses Direct QUIC on LAN and Tailscale and Dual-WSS on tunnels | Accepted |
| [0003](0003-pure-core-swift6-modules.md) | Pure Swift 6 core packages isolate parsing and state from OS adapters | Accepted |
| [0004](0004-storekit-and-self-build.md) | App Store builds use StoreKit 2 while self-builds disable billing with one compile flag | Accepted |
| [0005](0005-pricing-tiers-and-e2ee-relay.md) | Tier limits scale by Device Groups and managed relay instead of locking controls | Accepted |
| [0006](0006-host-sparkle-releases-and-homebrew-tap.md) | Vetro Host ships signed Sparkle 2 updates, SLSA provenance, and a dedicated Homebrew tap | Accepted |
| [0007](0007-virtual-display-and-media-channels.md) | Vetro Host isolates virtual display SPI and upgrades CoreProtocol to v2 media surfaces | Accepted |
| [0008](0008-tailnet-node-and-one-qr-remote-setup.md) | Host and Client run their own Tailnet Node and pair remote access from one QR | Accepted |
| [0009](0009-protocol-v3-client-sign-in-request.md) | CoreProtocol upgrades to version 3 for the Client sign-in request | Accepted |
| [0010](0010-pricing-v2.md) | Pricing v2 gives Free one Mac over Tailscale and replaces Cloud Pro with a Tunnels plan | Superseded by 0014 |
| [0011](0011-protocol-versions-for-v1-features.md) | CoreProtocol upgrades to version 4 and reserves wire numbers for v1.0 features | Accepted |
| [0012](0012-short-noise-power-action.md) | Short authenticated Noise connections run Lock and Sleep without opening a Session | Accepted |
| [0013](0013-opt-in-biometric-lock-screen-unlock.md) | Opt-in iPhone biometric approval unlocks a locked Mac login window | Accepted |
| [0014](0014-one-plan-with-a-trial.md) | One paid plan with a 3-day trial replaces Free and Personal | Accepted |
| [0015](0015-require-version-27.md) | The apps require macOS 27, iOS 27 and iPadOS 27 | Accepted |
| [0016](0016-host-keeper-and-automatic-sharing.md) | Vetro for Mac shares after one setup, and a small helper opens it again | Accepted |
| [0017](0017-unlock-uses-the-biometrics-of-the-pairing.md) | An iPhone unlocks a Mac only with the biometrics of the Pairing | Accepted |
| [0018](0018-host-secrets-move-to-the-data-protection-keychain.md) | The Host moves its secrets to the Data Protection Keychain and keeps no old copy | Proposed |
| [0019](0019-a-phone-learns-addresses-inside-the-session.md) | A phone learns each new address of its Mac inside the Session | Accepted |
| [0020](0020-one-approval-on-the-phone.md) | The Mac asks for one exact action, and a person approves it on the phone with fresh biometrics | Accepted |
| [0021](0021-a-coding-agent-asks-on-the-phone.md) | A coding agent on the Mac asks for its permission on the phone through its official hook | Accepted |
| [0022](0022-ask-finds-one-step-and-a-person-approves-it.md) | Ask finds one step on the screen, and a person approves it on the phone | Accepted |
| [0023](0023-a-password-prompt-of-macos.md) | The phone names the known prompts of macOS, and Vetro types a password there only after a probe | Accepted |
| [0028](0028-a-scroll-on-the-mac-has-no-phases.md) | A scroll on the Mac has no phases, except on a map | Accepted |
| [0029](0029-phone-microphone.md) | The Mac apps get the phone microphone only through an optional audio plug-in | Accepted |
| [0032](0032-the-phone-asks-what-is-under-the-finger.md) | The phone asks what is under the finger, and only the phone presses | Accepted |
| [0033](0033-a-conversation-on-the-mac.md) | A conversation on the Mac keeps its subject, and a skill names its steps | Accepted |
| [0034](0034-a-privacy-level-decides-what-vetro-hides.md) | A privacy level decides what Vetro hides and when it asks for Face ID | Accepted |
| [0035](0035-one-guided-setup-on-the-mac.md) | One guided setup on the Mac asks macOS for one thing at a time | Accepted |
| [0036](0036-the-mac-stays-awake-for-the-phone.md) | The Mac stays awake for the phone only after a yes and only on power | Accepted |
| [0037](0037-a-lent-iphone-sends-only-words.md) | A lent iPhone sends only words, on a line that is not a Session | Accepted |
