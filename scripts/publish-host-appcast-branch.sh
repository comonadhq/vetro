#!/bin/sh
set -eu

APPCAST_PATH=""
BRANCH="sparkle-appcast"
REMOTE="origin"
REPO_DIR=""
VERSION=""
AUTHOR_NAME="vetro-release-bot"
AUTHOR_EMAIL="release-bot@comonad.co.uk"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --appcast)
      APPCAST_PATH="$2"
      shift 2
      ;;
    --branch)
      BRANCH="$2"
      shift 2
      ;;
    --remote)
      REMOTE="$2"
      shift 2
      ;;
    --repo)
      REPO_DIR="$2"
      shift 2
      ;;
    --version)
      VERSION="$2"
      shift 2
      ;;
    --author-name)
      AUTHOR_NAME="$2"
      shift 2
      ;;
    --author-email)
      AUTHOR_EMAIL="$2"
      shift 2
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if [ -z "$APPCAST_PATH" ] || [ -z "$BRANCH" ] || [ -z "$REMOTE" ] || [ -z "$VERSION" ]; then
  echo "Missing required arguments: --appcast, --branch, --remote, and --version are required" >&2
  exit 1
fi

if [ ! -f "$APPCAST_PATH" ]; then
  echo "Appcast file not found: $APPCAST_PATH" >&2
  exit 1
fi

case "$BRANCH" in
  main|master|refs/*|*[[:space:]]*)
    echo "Refusing unsafe appcast target branch: $BRANCH" >&2
    exit 1
    ;;
esac

if ! git check-ref-format "refs/heads/${BRANCH}" >/dev/null 2>&1; then
  echo "Invalid git branch name: $BRANCH" >&2
  exit 1
fi

case "$VERSION" in
  *"
"*)
    echo "Version label must be a single line" >&2
    exit 1
    ;;
esac

APPCAST_DIR=$(CDPATH= cd -- "$(dirname -- "$APPCAST_PATH")" && pwd)
APPCAST_ABS="${APPCAST_DIR}/$(basename -- "$APPCAST_PATH")"

python3 - "$APPCAST_ABS" <<'PY'
import base64
import os
import re
import sys
import xml.etree.ElementTree as ET

appcast_path = sys.argv[1]
size = os.path.getsize(appcast_path)
if size <= 0 or size > 512 * 1024:
    sys.stderr.write(f"Invalid appcast file size: {size} bytes\n")
    sys.exit(1)

with open(appcast_path, "rb") as handle:
    raw_bytes = handle.read()

try:
    raw_text = raw_bytes.decode("utf-8")
except UnicodeDecodeError as err:
    sys.stderr.write(f"Appcast is not valid UTF-8: {err}\n")
    sys.exit(1)

if re.search(r"<!(?:doctype|entity)\b", raw_text, re.IGNORECASE):
    sys.stderr.write("Appcast must not contain DOCTYPE or ENTITY declarations\n")
    sys.exit(1)

try:
    root = ET.fromstring(raw_text)
except ET.ParseError as err:
    sys.stderr.write(f"Malformed appcast XML: {err}\n")
    sys.exit(1)

if root.tag != "rss" or root.attrib.get("version") != "2.0":
    sys.stderr.write("Appcast root element must be <rss version=\"2.0\">\n")
    sys.exit(1)

channel = root.find("channel")
if channel is None:
    sys.stderr.write("Appcast XML is missing <channel>\n")
    sys.exit(1)

items = channel.findall("item")
if not items:
    sys.stderr.write("Appcast XML must contain at least one <item>\n")
    sys.exit(1)

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
def sp(tag: str) -> str:
    return f"{{{SPARKLE_NS}}}{tag}"

for index, item in enumerate(items, start=1):
    enclosure = item.find("enclosure")
    if enclosure is None:
        sys.stderr.write(f"Appcast item {index} is missing <enclosure>\n")
        sys.exit(1)

    url = (enclosure.attrib.get("url") or "").strip()
    if not url.startswith("https://"):
        sys.stderr.write(f"Appcast item {index} enclosure url must use https://\n")
        sys.exit(1)

    raw_length = (enclosure.attrib.get("length") or "").strip()
    try:
        length = int(raw_length)
    except ValueError:
        length = 0
    if length <= 0:
        sys.stderr.write(f"Appcast item {index} enclosure length must be a positive integer\n")
        sys.exit(1)

    sig_b64 = (enclosure.attrib.get(sp("edSignature")) or "").strip()
    try:
        sig_bytes = base64.b64decode(sig_b64, validate=True)
    except Exception:
        sig_bytes = b""
    if len(sig_bytes) != 64:
        sys.stderr.write(f"Appcast item {index} has missing or invalid 64-byte sparkle:edSignature\n")
        sys.exit(1)

    ver_el = item.find(sp("version"))
    raw_ver = (ver_el.text.strip() if ver_el is not None and ver_el.text else (enclosure.attrib.get(sp("version")) or "").strip())
    try:
        ver_num = int(raw_ver)
    except ValueError:
        ver_num = 0
    if ver_num <= 0:
        sys.stderr.write(f"Appcast item {index} must declare a positive integer sparkle:version\n")
        sys.exit(1)

    short_el = item.find(sp("shortVersionString"))
    raw_short = (short_el.text.strip() if short_el is not None and short_el.text else (enclosure.attrib.get(sp("shortVersionString")) or "").strip())
    if not raw_short:
        sys.stderr.write(f"Appcast item {index} must declare sparkle:shortVersionString\n")
        sys.exit(1)
PY

if [ -z "$REPO_DIR" ]; then
  REPO_DIR=$(git rev-parse --show-toplevel)
fi

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/vetro-appcast-branch.XXXXXX")
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

LS_ERR="$WORK_DIR/ls-remote.err"
LS_STATUS=0
LS_OUT=$(git -C "$REPO_DIR" ls-remote --exit-code --heads "$REMOTE" "refs/heads/${BRANCH}" 2>"$LS_ERR") || LS_STATUS=$?

PARENT_SHA=""
if [ "$LS_STATUS" -eq 0 ]; then
  REMOTE_SHA=$(printf '%s\n' "$LS_OUT" | awk 'NR==1 {print $1}')
  if [ -z "$REMOTE_SHA" ]; then
    echo "Failed to resolve remote SHA for refs/heads/${BRANCH}" >&2
    exit 1
  fi
  git -C "$REPO_DIR" fetch --no-tags --depth=1 "$REMOTE" "refs/heads/${BRANCH}" >/dev/null
  PARENT_SHA=$(git -C "$REPO_DIR" rev-parse FETCH_HEAD)
  if [ "$PARENT_SHA" != "$REMOTE_SHA" ]; then
    echo "Remote ref refs/heads/${BRANCH} changed during fetch (${REMOTE_SHA} -> ${PARENT_SHA})" >&2
    exit 1
  fi
elif [ "$LS_STATUS" -ne 2 ]; then
  cat "$LS_ERR" >&2
  echo "Failed to query remote branch refs/heads/${BRANCH} on ${REMOTE}" >&2
  exit 1
fi

BLOB_SHA=$(git -C "$REPO_DIR" hash-object -w -- "$APPCAST_ABS")
TREE_SHA=$(printf '100644 blob %s\tappcast.xml\n' "$BLOB_SHA" | git -C "$REPO_DIR" mktree)

if [ -n "$PARENT_SHA" ]; then
  PARENT_TREE=$(git -C "$REPO_DIR" rev-parse "${PARENT_SHA}^{tree}")
  if [ "$PARENT_TREE" = "$TREE_SHA" ]; then
    echo "Branch refs/heads/${BRANCH} already matches ${APPCAST_ABS} (${PARENT_SHA})"
    exit 0
  fi
fi

COMMIT_MSG="chore(appcast): publish Sparkle appcast for ${VERSION}"
if [ -n "$PARENT_SHA" ]; then
  COMMIT_SHA=$(
    GIT_AUTHOR_NAME="$AUTHOR_NAME" \
    GIT_AUTHOR_EMAIL="$AUTHOR_EMAIL" \
    GIT_COMMITTER_NAME="$AUTHOR_NAME" \
    GIT_COMMITTER_EMAIL="$AUTHOR_EMAIL" \
    git -C "$REPO_DIR" commit-tree "$TREE_SHA" -p "$PARENT_SHA" -m "$COMMIT_MSG"
  )
else
  COMMIT_SHA=$(
    GIT_AUTHOR_NAME="$AUTHOR_NAME" \
    GIT_AUTHOR_EMAIL="$AUTHOR_EMAIL" \
    GIT_COMMITTER_NAME="$AUTHOR_NAME" \
    GIT_COMMITTER_EMAIL="$AUTHOR_EMAIL" \
    git -C "$REPO_DIR" commit-tree "$TREE_SHA" -m "$COMMIT_MSG"
  )
fi

git -C "$REPO_DIR" push --atomic "$REMOTE" "${COMMIT_SHA}:refs/heads/${BRANCH}"
echo "Published ${APPCAST_ABS} to ${REMOTE} refs/heads/${BRANCH} (${COMMIT_SHA})"
