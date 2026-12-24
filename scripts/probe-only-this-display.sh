#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -j 4 --product VetroDisplayProbe
exec "$(swift build --show-bin-path)/VetroDisplayProbe" "$@"
