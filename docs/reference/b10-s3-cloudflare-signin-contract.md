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
- A `defer` block removes that staging directory and its `cert.pem` on success, failure and cancellation, after the exit of `cloudflared`.
- The provisioner runs a read-only `GET /accounts/{id}/access/apps?per_page=1` check with the ephemeral token during sign-in.
- `CloudflaredSupervisor.startLocallyManagedNamedTunnel` writes a non-secret `config.yml` and passes tunnel credentials only through `TUNNEL_CRED_CONTENTS` (`Sources/NetworkAdapters/CloudflaredSupervisor+LocalNamedTunnel.swift`).
- `HostDualWebSocketServer.setRouteMode` disconnects active `cloudflareNamedTunnel` Sessions and invalidates pending pre-policy handshakes when a non-nil Access validator applies (`Sources/NetworkAdapters/HostDualWebSocketServer.swift`).

## Sign-in callback

- The phone signs in with a private browser session. Safari keeps no cookie, so a page in Safari cannot use the callback. A person signs in again when the token ends.
- The return from the login page is a request from another site. The Host accepts it, and a check of `Sec-Fetch-Site` would break each sign-in that shows a login page.
- The Host refuses a callback when `Sec-Fetch-Dest` names another purpose than `document`. This stops an image, a frame or a script. It does not stop a page of an attacker that opens the callback itself. The private session stops that case.
- The Host compares its policy number after the token check. After a policy change or a stop, it closes the connection and sends no redirect.
- The phone reads the token only from the fragment, and it always compares the nonce.

## `cloudflared` process

- Each start passes only its own variables. The Quick Tunnel gets none, the token tunnel gets `TUNNEL_TOKEN`, and the sign-in gets `HOME` and `PATH=/usr/bin:/bin` (`Sources/NetworkAdapters/CloudflaredProcess.swift`).
- Each start names a settings file. The local tunnel has its own file, and all others name `/dev/null`. So a file of the user has no effect.
- `cloudflared` writes the certificate and the tunnel file in a folder with mode `0700`. After each exit, the Host sets mode `0600` on the file before it reads it.
- The launch of the Mac app removes each sign-in folder that no running sign-in uses.
- `terminate()` returns after the exit of the program. After 500 ms, the Host ends it by force.
- Each sign-in locks its staging folder. When the Host starts, it removes each `vetro-cf-signin-` folder that has no lock. It skips links and other names.
- A stop closes the tunnel connection and the local connection of the phone at the same time as `cloudflared`.
- A quit has 750 ms. With an open Session, it first sends the reason, for 150 ms at most (`docs/reference/session-end-contract.md`). Then it stops `cloudflared` before all other steps, so the end by force after 500 ms comes in time. It also waits for the cleanup of each sign-in, also after a cancel. A new sign-in waits for the cleanup of the last one, at most 750 ms.
- After a crash of the Host, a sign-in program can live on for some time and write its file one more time. The next start of the Host removes that file.
- `formal/CloudflareSignInCleanup.tla` models the folder, the lock, a crash and a second copy of the app.

## Requests to Cloudflare

- `BoundedHTTPSLoader` uses a private web session with no cookie and no cache. It has a limit for the bytes and for the time.
- The request for the signing keys stops at 64 KiB, and the API request stops at 1 MiB. Both refuse a redirect.
- The download of `cloudflared` stops at 64 MiB. It follows a redirect only to HTTPS, because GitHub sends the file from another server. The fixed checksums protect the content.
- The team domain must be a plain host name. The zone ID and the account ID have only letters, digits, `-` and `_`.
- Two token headers whose names differ only in case give no token. The Host measures an RSA key without its leading zeros. The 503 answer has one fixed text.

## Host Remote Setup and Client Settings

- `HostCloudflareConfigStore` persists `HostCloudflareNamedConfig` and `CloudflareTunnelCredentials` as one atomic Keychain record and stores 0 Cloudflare API tokens (`apps/HostMac/Security/HostCloudflareConfigStore.swift`).
- `HostSessionController+CloudflareSignIn` runs browser sign-in, starts or resumes the local tunnel, includes `cf://` in the Pairing QR and preserves Pairings on Sign Out (`apps/HostMac/State/HostSessionController+CloudflareSignIn.swift`).
- `HostSessionController+CloudflareAccess` validates and applies pasted Access policies live (`apps/HostMac/State/HostSessionController+CloudflareAccess.swift`).
- `HostCloudflareSectionView` shows Sign in to Cloudflare, browser progress, Access dashboard guidance and Sign Out (`apps/HostMac/UI/HostCloudflareSectionView.swift`).
- `MacDetailsSheetView` is the one place of Cloudflare Sign-In and Connection Check. It says if this device is signed in, and it needs no plan (`apps/ClientApple/UI/Macs/MacDetailsSheetView.swift`).

## Live spike and device walk script

The owner runs this script in B10/S3 step 6 with a Cloudflare account, a zone and a physical Mac and iPhone.

1. Run `./scripts/probe-cloudflared-cert-access.sh` on the owner Mac.
2. Complete browser sign-in for the Cloudflare zone and record whether `cert.pem` can list Access apps.
3. Open Vetro for Mac Settings, open Remote Access, and click "Sign in to Cloudflare".
4. Make sure the `cf://` route starts, then open the Cloudflare dashboard.
5. Create a Self-hosted Access app and paste Team Domain and AUD into Vetro for Mac.
6. Click "Save Protection", open Pair Device, and scan the QR from the iPhone on cellular.
7. Run Connection Check with no Access credentials and make sure it reports an Access auth failure.
8. Save a Service Token or complete Access sign-in on the iPhone.
9. Start a Session over cellular and record click latency under 100 ms on issue #27.
10. Complete the Access sign-in on the iPhone with an email code, clear the credentials and sign in again. Make sure that the login page appears again.
11. Sign out of Cloudflare on the Mac and sign in again. Make sure that the browser opens.

## Acceptance criteria

- Sign-in URL validation accepts only `https://dash.cloudflare.com/argotunnel`. `EphemeralCloudflareOriginCert` redacts `apiToken`. `CloudflareTunnelCredentials` stores 0 API tokens, and `CloudflareSignInFuzz` passes [criterion:CF-SIGNIN-1].
- `CloudflaredSignInProvisioner` deletes `cert.pem` on success, failure and cancel. Locally-managed tunnels pass credentials through `TUNNEL_CRED_CONTENTS`, and Access apply disconnects pre-policy Named Tunnel Sessions [criterion:CF-SIGNIN-2].
- Host signs in to Cloudflare from Remote Access and starts `cf://`. Pair Device QR includes `cf://`. Access values apply live, Sign Out keeps Pairings and 0 API tokens stay [criterion:CF-HOST-SIGNIN-1].
- Mac Details shows if this device is signed in to the Cloudflare address of this Mac, with no plan. Connection Check shows each Access error [criterion:CF-CLIENT-SETTINGS-1].
- A callback gives no redirect after a policy change, after a stop or for a request that is no page load. The return from the login page gets the redirect. The phone uses a private session and only the fragment [criterion:CF-CALLBACK-1].
- `cloudflared` gets only its own variables and no settings of the user. No secret file and no program stay after a cancel or a quit. A new start of the Host removes each abandoned folder [criterion:CF-PROCESS-1].
- A request to Cloudflare has a limit, refuses an unsafe redirect and refuses an unsafe name, ID, header or key [criterion:CF-REQUEST-1].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| CF-CALLBACK-1 | `cf-callback-policy-change`, `cf-callback-stop`, `cf-callback-page-load`, `cf-callback-503` | `Tests/NetworkAdaptersTests/CloudflareAuthCallbackTests.swift` |
| CF-CALLBACK-1 | `client-cf-fragment-token`, `client-cf-private-session` | `apps/ClientAppleTests/CloudflareAccessWebSignInTests.swift` |
| CF-PROCESS-1 | `cfd-exact-environment`, `cfd-exit-wait`, `cfd-cancel-leaves-nothing`, `cfd-stale-folders`, `cfd-secret-mode` | `Tests/NetworkAdaptersTests/CloudflaredProcessTests.swift` |
| CF-PROCESS-1 | `host-cf-stop-order`, `host-cf-quit-cleanup`, `host-cf-quit-order`, `host-cf-quit-retry`, `host-cf-launch-sweep` | `apps/HostMacTests/HostCloudflareTeardownTests.swift` |
| CF-REQUEST-1 | `cf-jwks-bounds`, `cf-api-bounds`, `cfd-download-redirect`, `cf-team-domain`, `cf-duplicate-headers`, `cf-rsa-length` | `Tests/NetworkAdaptersTests/CloudflareRequestTests.swift` |
