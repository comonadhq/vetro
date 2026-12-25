#!/usr/bin/env python3
from __future__ import annotations

import plistlib
import sys
from collections.abc import Iterator
from pathlib import Path


def permitted_ids(personalities: dict) -> Iterator[tuple[int, int]]:
    for personality in personalities.values():
        vendor = personality.get("VendorID")
        if personality.get("GCIOMatchVirtual") is True and vendor is not None:
            products = personality.get("ProductIDArray") or [personality.get("ProductID")]
            yield from ((vendor, product) for product in products if product is not None)


system_file = Path(sys.argv[1])
if system_file.exists():
    ids = sorted(permitted_ids(plistlib.loads(system_file.read_bytes()).get("IOKitPersonalities", {})))
    if ids:
        print("0x{:04x}:0x{:04x}".format(*ids[0]))
