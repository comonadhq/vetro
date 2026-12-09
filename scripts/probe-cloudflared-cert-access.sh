#!/usr/bin/env bash
set -euo pipefail

# Opt-in B10 D40 spike: test whether the ephemeral cert.pem token from
# `cloudflared tunnel login` can read Cloudflare Access apps on the signed-in account.
# Deletes cert.pem and its staging directory on every exit path and never prints apiToken.

resolve_cloudflared() {
  if command -v cloudflared >/dev/null 2>&1; then
    command -v cloudflared
    return 0
  fi
  local cached="$HOME/Library/Application Support/VetroHost/bin/2026.11.2/cloudflared"
  if [ -x "$cached" ]; then
    printf '%s\n' "$cached"
    return 0
  fi
  echo "error: cloudflared not found on PATH or at $cached" >&2
  exit 1
}

CLOUDFLARED_BIN=$(resolve_cloudflared)
STAGING_DIR=$(mktemp -d "${TMPDIR:-/tmp}/vetro-d40-probe.XXXXXX")
chmod 700 "$STAGING_DIR"
cleanup() {
  rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

echo "Using cloudflared: $CLOUDFLARED_BIN"
echo "Running cloudflared tunnel login in isolated temporary directory..."
HOME="$STAGING_DIR" "$CLOUDFLARED_BIN" tunnel --no-autoupdate login

CERT_PATH="$STAGING_DIR/.cloudflared/cert.pem"
if [ ! -f "$CERT_PATH" ]; then
  echo "error: cert.pem was not created at $CERT_PATH" >&2
  exit 1
fi

eval "$(python3 - "$CERT_PATH" <<'PY'
import base64, json, re, shlex, sys

pem = open(sys.argv[1], "r", encoding="utf-8").read()
match = re.search(
    r"-----BEGIN ARGO TUNNEL TOKEN-----\s*([A-Za-z0-9+/=\s]+)\s*-----END ARGO TUNNEL TOKEN-----",
    pem,
)
if not match:
    sys.stderr.write("error: ARGO TUNNEL TOKEN block missing from cert.pem\n")
    sys.exit(1)

payload = json.loads(base64.b64decode(re.sub(r"\s+", "", match.group(1))).decode("utf-8"))
for key in ("zoneID", "accountID", "apiToken"):
    val = payload.get(key)
    if not isinstance(val, str) or not val or any(c in val for c in '\r\n"\\'):
        sys.stderr.write(f"error: {key} missing or invalid in cert.pem token\n")
        sys.exit(1)

print(f"CF_ZONE_ID={shlex.quote(payload['zoneID'])}")
print(f"CF_ACCOUNT_ID={shlex.quote(payload['accountID'])}")
print(f"CF_API_TOKEN={shlex.quote(payload['apiToken'])}")
PY
)"

echo "Parsed cert.pem: zoneID=$CF_ZONE_ID accountID=$CF_ACCOUNT_ID (apiToken redacted)"

ZONE_OUT="$STAGING_DIR/zone.json"
ZONE_HTTP=$(printf 'header = "Authorization: Bearer %s"\n' "$CF_API_TOKEN" | \
  curl -sS -K - -o "$ZONE_OUT" -w "%{http_code}" \
  -H "Accept: application/json" \
  "https://api.cloudflare.com/client/v4/zones/$CF_ZONE_ID")
echo "GET /zones/{zoneID} -> HTTP $ZONE_HTTP"

ACCESS_OUT="$STAGING_DIR/access.json"
ACCESS_HTTP=$(printf 'header = "Authorization: Bearer %s"\n' "$CF_API_TOKEN" | \
  curl -sS -K - -o "$ACCESS_OUT" -w "%{http_code}" \
  -H "Accept: application/json" \
  "https://api.cloudflare.com/client/v4/accounts/$CF_ACCOUNT_ID/access/apps?per_page=1")

python3 - "$ZONE_OUT" "$ACCESS_OUT" "$ZONE_HTTP" "$ACCESS_HTTP" <<'PY'
import json, sys

zone_raw, access_raw, zone_http, access_http = sys.argv[1:]
try:
    zone = json.load(open(zone_raw, "r", encoding="utf-8"))
    zone_name = (zone.get("result") or {}).get("name")
except Exception:
    zone_name = None

try:
    access = json.load(open(access_raw, "r", encoding="utf-8"))
    success = bool(access.get("success"))
    errors = access.get("errors") or []
    first_code = errors[0].get("code") if errors else None
    first_msg = errors[0].get("message") if errors else None
except Exception:
    success = False
    first_code = None
    first_msg = "non-JSON response"

print(f"Zone name: {zone_name or 'unavailable'} (HTTP {zone_http})")
print(f"GET /accounts/{{accountID}}/access/apps?per_page=1 -> HTTP {access_http}, success={success}, code={first_code}, message={first_msg}")
if access_http == "200" and success:
    print("D40 RESULT: cert.pem token CAN list Cloudflare Access apps (read-only check; write permission not tested).")
else:
    print("D40 RESULT: cert.pem token CANNOT list Cloudflare Access apps -> B10 D45 Option A dashboard handoff applies.")
PY
