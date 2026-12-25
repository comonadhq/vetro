#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT="${CI_PRIMARY_REPOSITORY_PATH:-$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)}"
cd "$REPO_ROOT"

if [ -n "${CI_BUILD_NUMBER:-}" ]; then
  case "$CI_BUILD_NUMBER" in
    ''|*[!0-9]*|0*)
      echo "Invalid CI_BUILD_NUMBER: $CI_BUILD_NUMBER" >&2
      exit 1
      ;;
  esac
  printf 'CURRENT_PROJECT_VERSION = %s\n' "$CI_BUILD_NUMBER" > "$REPO_ROOT/Config/XcodeCloud.xcconfig"
fi

GO_VERSION=1.27.4
if ! command -v go >/dev/null 2>&1; then
  case "$(uname -m)" in
    arm64)
      GO_ARCH=arm64
      GO_SHA256=91a44a2b8a716600ad94a4f143e156116620db8828086a6e3602291be9bd0bb4
      ;;
    x86_64)
      GO_ARCH=amd64
      GO_SHA256=2b799377704ef12db39bd254995d5c348c9cc8d86562ca817724390e56c38f43
      ;;
    *)
      echo "Unsupported architecture for Go: $(uname -m)" >&2
      exit 1
      ;;
  esac
  GO_TARBALL="go$GO_VERSION.darwin-$GO_ARCH.tar.gz"
  GO_INSTALL_DIR=$(mktemp -d)
  curl -fsSL "https://go.dev/dl/$GO_TARBALL" -o "$GO_INSTALL_DIR/$GO_TARBALL"
  printf '%s  %s\n' "$GO_SHA256" "$GO_INSTALL_DIR/$GO_TARBALL" | shasum -a 256 -c -
  tar -xzf "$GO_INSTALL_DIR/$GO_TARBALL" -C "$GO_INSTALL_DIR"
  PATH="$GO_INSTALL_DIR/go/bin:$PATH"
  export PATH
fi

if ! "$REPO_ROOT/scripts/build-tailnet-xcframework.sh" --check 2>/dev/null; then
  "$REPO_ROOT/scripts/build-tailnet-xcframework.sh"
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  HOMEBREW_NO_AUTO_UPDATE=1 brew install xcodegen
fi

xcodegen generate --project apps

LOCKFILE_SRC="$REPO_ROOT/Config/Package.resolved"
if [ ! -f "$LOCKFILE_SRC" ]; then
  echo "Missing pinned SwiftPM lockfile: $LOCKFILE_SRC" >&2
  exit 1
fi

SWIFTPM_DIR="$REPO_ROOT/apps/Vetro.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
mkdir -p "$SWIFTPM_DIR"
cp "$LOCKFILE_SRC" "$SWIFTPM_DIR/Package.resolved"
