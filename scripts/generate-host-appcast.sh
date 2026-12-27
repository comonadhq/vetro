#!/bin/sh
set -eu

ARCHIVE=""
VERSION=""
BUILD_NUMBER=""
DOWNLOAD_URL=""
CHANNEL=""
OUTPUT=""
EXISTING_APPCAST=""
RELEASE_NOTES_JSON=""
PUBLIC_KEY=""
ED_KEY_FILE=""
SIGN_UPDATE_BIN=""
ED_SIGNATURE=""
SIGNED_SNAPSHOT_APPCAST=""
MIN_OS_VERSION="27.0"
MAX_ITEMS_PER_CHANNEL="10"
PUB_DATE=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --archive)
      ARCHIVE="$2"
      shift 2
      ;;
    --version)
      VERSION="$2"
      shift 2
      ;;
    --build-number)
      BUILD_NUMBER="$2"
      shift 2
      ;;
    --download-url)
      DOWNLOAD_URL="$2"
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
    --existing-appcast)
      EXISTING_APPCAST="$2"
      shift 2
      ;;
    --release-notes-json)
      RELEASE_NOTES_JSON="$2"
      shift 2
      ;;
    --public-key)
      PUBLIC_KEY="$2"
      shift 2
      ;;
    --ed-key-file)
      ED_KEY_FILE="$2"
      shift 2
      ;;
    --sign-update-bin)
      SIGN_UPDATE_BIN="$2"
      shift 2
      ;;
    --ed-signature)
      ED_SIGNATURE="$2"
      shift 2
      ;;
    --signed-snapshot-appcast)
      SIGNED_SNAPSHOT_APPCAST="$2"
      shift 2
      ;;
    --min-os)
      MIN_OS_VERSION="$2"
      shift 2
      ;;
    --max-items-per-channel)
      MAX_ITEMS_PER_CHANNEL="$2"
      shift 2
      ;;
    --pub-date)
      PUB_DATE="$2"
      shift 2
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if [ -z "$ARCHIVE" ] || [ -z "$VERSION" ] || [ -z "$BUILD_NUMBER" ] || [ -z "$DOWNLOAD_URL" ] || [ -z "$CHANNEL" ] || [ -z "$OUTPUT" ]; then
  echo "Missing required arguments for generate-host-appcast.sh" >&2
  exit 1
fi

if [ ! -f "$ARCHIVE" ]; then
  echo "Archive not found: $ARCHIVE" >&2
  exit 1
fi

case "$CHANNEL" in
  stable|beta) ;;
  *)
    echo "Invalid channel '$CHANNEL': expected stable or beta" >&2
    exit 1
    ;;
esac

case "$DOWNLOAD_URL" in
  https://*) ;;
  *)
    echo "Download URL must use https://: $DOWNLOAD_URL" >&2
    exit 1
    ;;
esac

SIG_SOURCES=0
if [ -n "$ED_KEY_FILE" ]; then SIG_SOURCES=$((SIG_SOURCES + 1)); fi
if [ -n "$ED_SIGNATURE" ]; then SIG_SOURCES=$((SIG_SOURCES + 1)); fi
if [ -n "$SIGNED_SNAPSHOT_APPCAST" ]; then SIG_SOURCES=$((SIG_SOURCES + 1)); fi
if [ "$SIG_SOURCES" -gt 1 ]; then
  echo "Specify only one of --ed-key-file, --ed-signature, or --signed-snapshot-appcast" >&2
  exit 1
fi

if [ -n "$SIGNED_SNAPSHOT_APPCAST" ]; then
  if [ ! -f "$SIGNED_SNAPSHOT_APPCAST" ]; then
    echo "Signed snapshot appcast not found: $SIGNED_SNAPSHOT_APPCAST" >&2
    exit 1
  fi
  SNAPSHOT_META=$(python3 - "$SIGNED_SNAPSHOT_APPCAST" "$ARCHIVE" "$VERSION" "$BUILD_NUMBER" "$DOWNLOAD_URL" "$CHANNEL" <<'PY'
import os
import sys
import xml.etree.ElementTree as ET

snapshot_path, archive_path, version, build_number, download_url, channel = sys.argv[1:]
archive_size = str(os.path.getsize(archive_path))
SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"

def sp(tag: str) -> str:
    return f"{{{SPARKLE_NS}}}{tag}"

try:
    root = ET.parse(snapshot_path).getroot()
except ET.ParseError as err:
    sys.stderr.write(f"Malformed signed snapshot appcast XML: {err}\n")
    sys.exit(1)

rss_channel = root.find("channel")
if root.tag != "rss" or rss_channel is None:
    sys.stderr.write("Malformed signed snapshot appcast XML: missing rss/channel\n")
    sys.exit(1)

matches = []
for item in rss_channel.findall("item"):
    enclosure = item.find("enclosure")
    if enclosure is None:
        continue
    ver_el = item.find(sp("version"))
    raw_ver = (ver_el.text.strip() if ver_el is not None and ver_el.text else (enclosure.attrib.get(sp("version")) or "").strip())
    short_el = item.find(sp("shortVersionString"))
    raw_short = (short_el.text.strip() if short_el is not None and short_el.text else (enclosure.attrib.get(sp("shortVersionString")) or "").strip())
    chan_el = item.find(sp("channel"))
    raw_chan = chan_el.text.strip() if chan_el is not None and chan_el.text and chan_el.text.strip() else "stable"
    if raw_ver == build_number and raw_short == version and raw_chan == channel:
        matches.append((item, enclosure))

if len(matches) != 1:
    sys.stderr.write(f"Expected exactly 1 item in snapshot for {version} ({build_number}, {channel}), found {len(matches)}\n")
    sys.exit(1)

item, enclosure = matches[0]
if (enclosure.attrib.get("url") or "").strip() != download_url:
    sys.stderr.write("Signed snapshot enclosure URL does not match --download-url\n")
    sys.exit(1)
if (enclosure.attrib.get("length") or "").strip() != archive_size:
    sys.stderr.write("Signed snapshot enclosure length does not match --archive size\n")
    sys.exit(1)

sig = (enclosure.attrib.get(sp("edSignature")) or "").strip()
if not sig or "\n" in sig or "\r" in sig:
    sys.stderr.write("Signed snapshot item is missing valid sparkle:edSignature\n")
    sys.exit(1)

pub_el = item.find("pubDate")
pub_date = (pub_el.text or "").strip() if pub_el is not None else ""
if "\n" in pub_date or "\r" in pub_date:
    sys.stderr.write("Signed snapshot item has multiline pubDate\n")
    sys.exit(1)

print(sig)
print(pub_date)
PY
  )
  ED_SIGNATURE=$(printf '%s\n' "$SNAPSHOT_META" | sed -n '1p')
  if [ -z "$PUB_DATE" ]; then
    PUB_DATE=$(printf '%s\n' "$SNAPSHOT_META" | sed -n '2p')
  fi
fi

if [ -n "$ED_KEY_FILE" ]; then
  if [ -z "$SIGN_UPDATE_BIN" ] || [ ! -x "$SIGN_UPDATE_BIN" ]; then
    echo "Executable --sign-update-bin is required with --ed-key-file" >&2
    exit 1
  fi
  if [ ! -f "$ED_KEY_FILE" ]; then
    echo "EdDSA key file not found: $ED_KEY_FILE" >&2
    exit 1
  fi
  ED_SIGNATURE=$("$SIGN_UPDATE_BIN" --ed-key-file "$ED_KEY_FILE" -p "$ARCHIVE" | tr -d '\r\n')
fi

if [ -z "$ED_SIGNATURE" ]; then
  echo "Missing Sparkle EdDSA signature (--ed-key-file or --ed-signature)" >&2
  exit 1
fi

if [ -n "$PUBLIC_KEY" ]; then
  swift - "$PUBLIC_KEY" "$ARCHIVE" "$ED_SIGNATURE" <<'SWIFT'
import CryptoKit
import Foundation

let publicKeyBase64 = CommandLine.arguments[1].trimmingCharacters(in: .whitespacesAndNewlines)
let archivePath = CommandLine.arguments[2]
let signatureBase64 = CommandLine.arguments[3].trimmingCharacters(in: .whitespacesAndNewlines)

guard let publicKeyData = Data(base64Encoded: publicKeyBase64),
      publicKeyData.count == 32,
      let signatureData = Data(base64Encoded: signatureBase64),
      signatureData.count == 64
else {
    fputs("Invalid Ed25519 public key or signature format\n", stderr)
    exit(1)
}

do {
    let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData)
    let archiveData = try Data(contentsOf: URL(fileURLWithPath: archivePath))
    guard publicKey.isValidSignature(signatureData, for: archiveData) else {
        fputs("Sparkle EdDSA signature does not match SUPublicEDKey\n", stderr)
        exit(1)
    }
} catch {
    fputs("Failed to verify Sparkle EdDSA signature: \(error)\n", stderr)
    exit(1)
}
SWIFT
fi

mkdir -p "$(dirname -- "$OUTPUT")"
TMP_OUTPUT=$(mktemp "${TMPDIR:-/tmp}/vetro-appcast.XXXXXX")
cleanup() {
  rm -f "$TMP_OUTPUT"
}
trap cleanup EXIT

python3 - "$ARCHIVE" "$VERSION" "$BUILD_NUMBER" "$DOWNLOAD_URL" "$CHANNEL" "$ED_SIGNATURE" "$MIN_OS_VERSION" "$MAX_ITEMS_PER_CHANNEL" "$EXISTING_APPCAST" "$RELEASE_NOTES_JSON" "$PUB_DATE" "$TMP_OUTPUT" <<'PY'
import base64
import email.utils
import json
import os
import sys
import xml.etree.ElementTree as ET

(
    archive_path,
    version,
    build_number_raw,
    download_url,
    channel,
    ed_signature,
    min_os,
    max_items_raw,
    existing_path,
    notes_path,
    pub_date,
    output_path,
) = sys.argv[1:]

try:
    build_number = int(build_number_raw)
    max_items = int(max_items_raw)
except ValueError:
    sys.stderr.write("Build number and max-items-per-channel must be integers\n")
    sys.exit(1)

if build_number <= 0 or max_items <= 0:
    sys.stderr.write("Build number and max-items-per-channel must be positive\n")
    sys.exit(1)

try:
    sig_bytes = base64.b64decode(ed_signature.strip(), validate=True)
except Exception:
    sys.stderr.write("Invalid base64 EdDSA signature\n")
    sys.exit(1)
if len(sig_bytes) != 64:
    sys.stderr.write(f"Invalid EdDSA signature byte length: {len(sig_bytes)}\n")
    sys.exit(1)

archive_length = os.path.getsize(archive_path)
if archive_length <= 0:
    sys.stderr.write("Archive file is empty\n")
    sys.exit(1)

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC_NS = "http://purl.org/dc/elements/1.1/"
ET.register_namespace("sparkle", SPARKLE_NS)
ET.register_namespace("dc", DC_NS)

def sp(tag: str) -> str:
    return f"{{{SPARKLE_NS}}}{tag}"

def item_channel(item: ET.Element) -> str:
    chan_el = item.find(sp("channel"))
    if chan_el is not None and chan_el.text and chan_el.text.strip():
        return chan_el.text.strip()
    return "stable"

def item_version_key(item: ET.Element) -> tuple[int, str]:
    enclosure = item.find("enclosure")
    ver_el = item.find(sp("version"))
    raw_ver = None
    if ver_el is not None and ver_el.text:
        raw_ver = ver_el.text.strip()
    elif enclosure is not None:
        raw_ver = enclosure.attrib.get(sp("version"))
    short_el = item.find(sp("shortVersionString"))
    raw_short = None
    if short_el is not None and short_el.text:
        raw_short = short_el.text.strip()
    elif enclosure is not None:
        raw_short = enclosure.attrib.get(sp("shortVersionString"))
    try:
        num_ver = int(raw_ver) if raw_ver else 0
    except ValueError:
        num_ver = 0
    return (num_ver, raw_short or "")

notes_by_version: dict[str, str] = {}
if notes_path:
    with open(notes_path, encoding="utf-8") as source:
        entries = json.load(source)
    if not isinstance(entries, dict):
        sys.exit("Expected release notes indexed by version")
    for key, paragraphs in entries.items():
        if not isinstance(paragraphs, list) or not paragraphs or not all(
            isinstance(p, str) and p.strip() for p in paragraphs
        ):
            sys.exit(f"Expected non-empty release notes for {key}")
        notes_by_version[key] = "\n\n".join(p.strip() for p in paragraphs)

def release_notes(short_version: str, minimum: str) -> ET.Element:
    notes = notes_by_version.get(short_version)
    if not notes:
        requirement = f" requires macOS {minimum} or later" if minimum else ""
        notes = (
            f"Vetro for Mac {short_version}{requirement}. "
            "Installing this update restarts Vetro and ends any active session."
        )
    description = ET.Element("description", {sp("format"): "plain-text"})
    description.text = notes
    return description

existing_items: list[ET.Element] = []
if existing_path:
    if not os.path.isfile(existing_path):
        sys.stderr.write(f"Existing appcast not found: {existing_path}\n")
        sys.exit(1)
    try:
        existing_tree = ET.parse(existing_path)
    except ET.ParseError as err:
        sys.stderr.write(f"Malformed existing appcast XML: {err}\n")
        sys.exit(1)
    existing_root = existing_tree.getroot()
    existing_channel = existing_root.find("channel")
    if existing_root.tag != "rss" or existing_channel is None:
        sys.stderr.write("Malformed existing appcast XML: missing rss/channel\n")
        sys.exit(1)
    existing_items = list(existing_channel.findall("item"))

if not pub_date:
    pub_date = email.utils.formatdate(usegmt=True)

new_item = ET.Element("item")
ET.SubElement(new_item, "title").text = f"Version {version}"
ET.SubElement(new_item, "pubDate").text = pub_date
ET.SubElement(new_item, sp("version")).text = str(build_number)
ET.SubElement(new_item, sp("shortVersionString")).text = version
ET.SubElement(new_item, sp("minimumSystemVersion")).text = min_os
if channel == "beta":
    ET.SubElement(new_item, sp("channel")).text = "beta"
new_item.append(release_notes(version, min_os))
ET.SubElement(
    new_item,
    "enclosure",
    {
        "url": download_url,
        "length": str(archive_length),
        "type": "application/octet-stream",
        sp("edSignature"): ed_signature.strip(),
    },
)

by_channel: dict[str, list[ET.Element]] = {}
for item in existing_items:
    num_ver, short_ver = item_version_key(item)
    chan = item_channel(item)
    if num_ver == build_number or (short_ver == version and chan == channel):
        continue
    for link in item.findall(sp("releaseNotesLink")):
        url = (link.text or "").strip()
        if chan != channel or not url.startswith("https://github.com/comonadhq/vetro/releases/tag/"):
            continue
        if item.find("description") is None:
            minimum = item.findtext(sp("minimumSystemVersion"), "")
            item.insert(list(item).index(link), release_notes(short_ver, minimum))
        item.remove(link)
    by_channel.setdefault(chan, []).append(item)

by_channel.setdefault(channel, []).append(new_item)

merged_items: list[ET.Element] = []
for chan_name in sorted(by_channel.keys(), key=lambda c: (0 if c == "stable" else 1, c)):
    items = sorted(by_channel[chan_name], key=lambda el: item_version_key(el)[0], reverse=True)
    merged_items.extend(items[:max_items])

rss = ET.Element("rss", {"version": "2.0"})
rss_channel = ET.SubElement(rss, "channel")
ET.SubElement(rss_channel, "title").text = "Vetro for Mac Updates"
ET.SubElement(rss_channel, "link").text = "https://github.com/comonadhq/vetro"
ET.SubElement(rss_channel, "description").text = "Signed releases for Vetro for Mac on macOS 27."
ET.SubElement(rss_channel, "language").text = "en"
for item in merged_items:
    rss_channel.append(item)

ET.indent(rss, space="  ")
tree = ET.ElementTree(rss)
tree.write(output_path, encoding="utf-8", xml_declaration=True)

ET.parse(output_path)
PY

mv "$TMP_OUTPUT" "$OUTPUT"
echo "Generated $OUTPUT"
