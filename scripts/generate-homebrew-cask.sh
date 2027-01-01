#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
VERSION=""
SHA256=""
CHANNEL="stable"
OUTPUT=""
DMG_PATH=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --version)
      VERSION="$2"
      shift 2
      ;;
    --sha256)
      SHA256="$2"
      shift 2
      ;;
    --channel)
      CHANNEL="$2"
      shift 2
      ;;
    --output)
      OUTPUT="$2"
      shift 2
      ;;
    --dmg)
      DMG_PATH="$2"
      shift 2
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if [ -z "$VERSION" ] || [ -z "$SHA256" ] || [ -z "$OUTPUT" ]; then
  echo "Usage: $0 --version <semver> --sha256 <64-hex> --output <path> [--channel stable|beta] [--dmg <path>]" >&2
  exit 1
fi

PARSED=$("$REPO_ROOT/scripts/parse-release-version.sh" "v$VERSION")
PARSED_CHANNEL=$(printf '%s\n' "$PARSED" | awk -F= '$1=="CHANNEL"{print $2}')

case "$CHANNEL" in
  stable|beta) ;;
  *)
    echo "Invalid channel '$CHANNEL': expected stable or beta" >&2
    exit 1
    ;;
esac

if [ "$CHANNEL" = "stable" ] && [ "$PARSED_CHANNEL" != "stable" ]; then
  echo "Refusing to write prerelease version '$VERSION' into stable Cask" >&2
  exit 1
fi

if ! printf '%s' "$SHA256" | grep -Eq '^[0-9a-f]{64}$'; then
  echo "Invalid SHA-256 '$SHA256': expected 64 lowercase hex characters" >&2
  exit 1
fi

if [ -n "$DMG_PATH" ]; then
  if [ ! -f "$DMG_PATH" ]; then
    echo "DMG not found: $DMG_PATH" >&2
    exit 1
  fi
  ACTUAL_SHA=$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')
  if [ "$ACTUAL_SHA" != "$SHA256" ]; then
    echo "DMG SHA-256 mismatch: expected $SHA256, got $ACTUAL_SHA" >&2
    exit 1
  fi
fi

mkdir -p "$(dirname -- "$OUTPUT")"
TMP_CASK=$(mktemp "${TMPDIR:-/tmp}/vetro-cask.XXXXXX")
cleanup() {
  rm -f "$TMP_CASK"
}
trap cleanup EXIT

if [ "$CHANNEL" = "beta" ]; then
  CASK_TOKEN="vetro-host@beta"
  CONFLICTS_LINE='  conflicts_with cask: "vetro-host"'
else
  CASK_TOKEN="vetro-host"
  CONFLICTS_LINE=""
fi

{
  printf 'cask "%s" do\n' "$CASK_TOKEN"
  printf '  version "%s"\n' "$VERSION"
  printf '  sha256 "%s"\n\n' "$SHA256"
  printf '  url "https://github.com/comonadhq/vetro/releases/download/v#{version}/VetroHost-#{version}.dmg",\n'
  printf '      verified: "github.com/comonadhq/vetro/"\n'
  printf '  name "Vetro for Mac"\n'
  printf '  desc "End-to-end encrypted host for Vetro remote control"\n'
  printf '  homepage "https://github.com/comonadhq/vetro"\n\n'
  printf '  auto_updates true\n'
  if [ -n "$CONFLICTS_LINE" ]; then
    printf '%s\n' "$CONFLICTS_LINE"
  fi
  printf '  depends_on macos: ">= :golden_gate"\n\n'
  printf '  app "Vetro for Mac.app"\n\n'
  printf '  zap trash: [\n'
  printf '    "~/Library/Application Support/uk.co.comonad.vetro.host",\n'
  printf '    "~/Library/Application Support/Vetro",\n'
  printf '    "~/Library/Application Support/VetroHost",\n'
  printf '    "~/Library/Caches/uk.co.comonad.vetro.host",\n'
  printf '    "~/Library/Preferences/uk.co.comonad.vetro.host.plist",\n'
  printf '  ]\n'
  printf 'end\n'
} > "$TMP_CASK"

RUBY_BIN="/usr/bin/ruby"
if [ ! -x "$RUBY_BIN" ]; then
  RUBY_BIN="ruby"
fi
"$RUBY_BIN" -c "$TMP_CASK" >/dev/null
mv "$TMP_CASK" "$OUTPUT"
echo "Generated $OUTPUT"
