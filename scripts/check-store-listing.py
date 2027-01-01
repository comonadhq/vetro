#!/usr/bin/env python3
# [control:store-listing]
"""Checks the App Store listing of each language and the notes for App Review, and first its own planted faults."""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LISTING = ROOT / "scripts/release-media/store-listing"
CATALOG = ROOT / "apps/ClientApple/Localizable.xcstrings"
LINKS = ROOT / "apps/ClientApple/UI/ClientLegalLinks.swift"
NOTES = ROOT / "docs/reference/app-review-notes.md"
NOTES_BYTES = 4000
CHARACTERS = {"name": 30, "subtitle": 30, "description": 4000}
KEYWORD_BYTES = 100
OTHER_COMPANIES = ("tailscale", "cloudflare", "openai", "chatgpt")
SELF_BUILD = ("github", "self-build", "/guides", "homebrew")
SPACED = re.compile(r"[a-z\u00c0-\u024f\uac00-\ud7a3]")
PRICE = re.compile(r"[$€£¥₩]|\d+[.,]\d\d\b")


def links() -> dict[str, str]:
    source = LINKS.read_text()
    found = re.findall(r'case \.(termsOfUse|privacyPolicy):\s+"(https://[^"]+)"', source)
    return dict(found)


def problems(listing: dict[str, str], urls: dict[str, str]) -> list[str]:
    found = []
    if set(listing) != {*CHARACTERS, "keywords"}:
        return [f"the fields are {sorted(listing)}"]
    for field, limit in CHARACTERS.items():
        if not 0 < len(listing[field]) <= limit:
            found.append(f"{field} has {len(listing[field])} of {limit} characters")
    keywords = listing["keywords"]
    if not 0 < len(keywords.encode()) <= KEYWORD_BYTES:
        found.append(f"keywords have {len(keywords.encode())} of {KEYWORD_BYTES} bytes")
    words = keywords.lower().split(",")
    if len(set(words)) != len(words) or any(word != word.strip() or not word for word in words):
        found.append("a keyword is empty, has a space at its end or comes twice")
    title = f"{listing['name']} {listing['subtitle']}".lower()
    shown = re.findall(r"\w+", title)
    found += [
        f"the keyword {word} is already in the name"
        for word in words
        if word in shown or not word.isascii() and not SPACED.search(word) and word in title
    ]
    found += [f"the keywords name {name}" for name in OTHER_COMPANIES if name in keywords.lower()]
    text = listing["description"]
    found += [f"the description has no link to {kind}" for kind, url in urls.items() if url not in text]
    everything = "\n".join(listing.values())
    found += [f"the text has {token}" for token in SELF_BUILD if token in everything.lower()]
    if "VPN" in everything:
        found.append("the text says VPN")
    if PRICE.search(everything):
        found.append("the text has a price")
    for need in ("macOS 27", "vetro.comonad.co.uk/mac"):
        if need not in text:
            found.append(f"the description does not name {need}")
    return found


def note_problems(document: str) -> list[str]:
    block = re.search(r"```text\n(.*?)```", document, re.S)
    if block is None:
        return ["the notes for App Review have no text"]
    size = len(block[1].encode())
    found = [] if size <= NOTES_BYTES else [f"the notes for App Review have {size} of {NOTES_BYTES} bytes"]
    for need in ("Try a Sample Mac", "Scan the Code", "Microphone:", "Camera:", "Local Network:", "Face ID:"):
        if need not in block[1]:
            found.append(f"the notes for App Review do not name {need}")
    found += [
        f"the notes for App Review promise free days to each account: {line}"
        for line in block[1].splitlines()
        if "free days" in line and "new subscriber" not in line
    ]
    return found


def planted_faults(good: dict[str, str], urls: dict[str, str]) -> dict[str, dict[str, str]]:
    terms = urls["termsOfUse"]
    return {
        "long subtitle": good | {"subtitle": "x" * 31},
        "long keywords": good | {"keywords": "キ" * 34},
        "same keyword": good | {"keywords": "mouse,mouse"},
        "keyword of the name": good | {"keywords": "remote"},
        "keyword inside a name with no spaces": good | {"subtitle": "开源 Mac 远程控制", "keywords": "控制"},
        "other company": good | {"keywords": "tailscale"},
        "no terms": good | {"description": good["description"].replace(terms, "")},
        "self-build": good | {"description": good["description"] + " github.com"},
        "VPN": good | {"description": good["description"] + " VPN"},
        "price": good | {"description": good["description"] + " $24.99"},
        "no need": good | {"description": good["description"].replace("macOS 27", "macOS")},
        "missing field": {"name": good["name"]},
    }


def main() -> int:
    urls = links()
    if set(urls) != {"termsOfUse", "privacyPolicy"}:
        print("ClientLegalLinks.swift does not give both links", file=sys.stderr)
        return 1
    catalog = json.loads(CATALOG.read_text())["strings"]
    languages = set(catalog["Privacy Policy"]["localizations"])
    files = {file.stem: json.loads(file.read_text()) for file in sorted(LISTING.glob("*.json"))}
    if set(files) != languages:
        print(f"the listing has {sorted(files)}, and the app has {sorted(languages)}", file=sys.stderr)
        return 1
    missed = [name for name, fault in planted_faults(files["en-GB"], urls).items() if not problems(fault, urls)]
    notes = NOTES.read_text()
    if not note_problems(notes.replace("```text\n", "```text\n" + "x" * NOTES_BYTES)) or not note_problems(""):
        missed.append("long or missing notes")
    if not note_problems(notes.replace("new subscriber", "subscriber")):
        missed.append("free days for each account")
    if missed:
        print(f"the check did not find its planted faults: {missed}", file=sys.stderr)
        return 1
    found = [f"{language}: {problem}" for language, text in files.items() for problem in problems(text, urls)]
    found += note_problems(notes)
    if found:
        print("\n".join(found), file=sys.stderr)
        return 1
    print(f"The store listing is complete in {len(files)} languages, and the notes for App Review fit.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
