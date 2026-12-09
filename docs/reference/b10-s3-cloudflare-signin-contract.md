# B10/S3 Cloudflare Tunnel Sign-In Contract

This document records the B10/S3 code contracts and maps each criterion to its automated control.
It also holds the owner live spike and device walk script for B10/S3 step 6.

## Pure sign-in validation and credentials

- `parseCloudflaredSignInURL` accepts only `https://dash.cloudflare.com/argotunnel` with no user info, no port and no fragment (`Sources/TransportCore/CloudflareSignIn.swift`).
- `parseOriginCertPEM` decodes the `ARGO TUNNEL TOKEN` block into `EphemeralCloudflareOriginCert`.
- `EphemeralCloudflareOriginCert` does not conform to `Codable` and redacts `apiToken` from `description` and `debugDescription`.
- `CloudflareTunnelCredentials` holds only `AccountTag`, `TunnelSecret` and `TunnelID` (`Sources/TransportCore/CloudflareTunnelCredentials.swift`).
- `CloudflareSignInFuzz` exercises URL, certificate PEM, tunnel JSON and ingress YAML parsers across deterministic fuzz inputs (`Sources/VetroFuzz/CloudflareSignInFuzz.swift`).

## Provisioner, local tunnel and Access enforcement

- `CloudflaredSignInProvisioner` runs `cloudflared tunnel login`, `create` and `route dns` inside an isolated `0o700` staging directory (`Sources/NetworkAdapters/CloudflaredSignInProvisioner.swift`).
- A `defer` block removes that staging directory and its `cert.pem` on success, failure and cancellation.
- The provisioner runs a read-only `GET /accounts/{id}/access/apps?per_page=1` check with the ephemeral token during sign-in.
- `CloudflaredSupervisor.startLocallyManagedNamedTunnel` writes a non-secret `config.yml` and passes tunnel credentials only through `TUNNEL_CRED_CONTENTS` (`Sources/NetworkAdapters/CloudflaredSupervisor+LocalNamedTunnel.swift`).
- `HostDualWebSocketServer.setRouteMode` disconnects active `cloudflareNamedTunnel` Sessions and invalidates pending pre-policy handshakes when a non-nil Access validator applies (`Sources/NetworkAdapters/HostDualWebSocketServer.swift`).

## Host Remote Setup and Client Settings

- `HostCloudflareConfigStore` persists `HostCloudflareNamedConfig` and `CloudflareTunnelCredentials` as one atomic Keychain record and stores 0 Cloudflare API tokens (`apps/HostMac/Security/HostCloudflareConfigStore.swift`).
- `HostSessionController+CloudflareSignIn` runs browser sign-in, starts or resumes the local tunnel, includes `cf://` in the Pairing QR and preserves Pairings on Sign Out (`apps/HostMac/State/HostSessionController+CloudflareSignIn.swift`).
- `HostSessionController+CloudflareAccess` validates and applies pasted Access policies live (`apps/HostMac/State/HostSessionController+CloudflareAccess.swift`).
- `HostCloudflareSectionView` shows Sign in to Cloudflare, browser progress, Access dashboard guidance, Pair and Sign Out (`apps/HostMac/UI/HostCloudflareSectionView.swift`).
- `SettingsIndex` places the Cloudflare row after Tailscale in the connections group (`apps/ClientApple/UI/Settings/SettingsIndex.swift`).
- `CloudflareSettingsView` shows paired Cloudflare tunnels, Access credential status, Connection Check, and a Personal prompt on the Free tier (`apps/ClientApple/UI/Settings/CloudflareSettingsView.swift`).

## Live spike and device walk script

The owner runs this script in B10/S3 step 6 with a Cloudflare account, a zone and a physical Mac and iPhone.

1. Run `./scripts/probe-cloudflared-cert-access.sh` on the owner Mac.
2. Complete browser sign-in for the Cloudflare zone and record whether `cert.pem` can list Access apps.
3. Open Vetro for Mac Settings, open Remote Access, and click "Sign in to Cloudflare".
4. Make sure the `cf://` route starts, then open the Cloudflare dashboard.
5. Create a Self-hosted Access app and paste Team Domain and AUD into Vetro for Mac.
6. Click "Apply Access Policy", open Pair, and scan the QR from the iPhone on cellular.
7. Run Connection Check with no Access credentials and make sure it reports an Access auth failure.
8. Save a Service Token or complete Access sign-in on the iPhone.
9. Start a Session over cellular and record click latency under 100 ms on issue #27.

## Acceptance criteria

- Sign-in URL validation accepts only `https://dash.cloudflare.com/argotunnel`. `EphemeralCloudflareOriginCert` redacts `apiToken`. `CloudflareTunnelCredentials` stores 0 API tokens, and `CloudflareSignInFuzz` passes [criterion:CF-SIGNIN-1].
- `CloudflaredSignInProvisioner` deletes `cert.pem` on success, failure and cancel. Locally-managed tunnels pass credentials through `TUNNEL_CRED_CONTENTS`, and Access apply disconnects pre-policy Named Tunnel Sessions [criterion:CF-SIGNIN-2].
- Host signs in to Cloudflare from Remote Access and starts `cf://`. Pair Device QR includes `cf://`. Access values apply live, Sign Out keeps Pairings and 0 API tokens stay [criterion:CF-HOST-SIGNIN-1].
- Client Settings places Cloudflare after Tailscale and matches Cloudflare search queries. The page shows paired tunnel states, prompts Personal on Free and surfaces Access errors in Connection Check [criterion:CF-CLIENT-SETTINGS-1].
