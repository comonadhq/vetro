#!/usr/bin/env python3
"""Writes the Finder window of the disk image: one picture, two icons and no scripting of the Finder."""

import argparse
import plistlib
import struct
from pathlib import Path

WINDOW = (640, 400)
ICON_SIZE = 112
APP_PLACE = (170, 190)
APPLICATIONS_PLACE = (470, 190)
NOTICES_PLACE = (320, 640)
PICTURE = ".background/background.png"
MAC_EPOCH_OFFSET = 2_082_844_800


def alias(volume: str, picture: str, created: int) -> bytes:
    """An alias record of version 2. The Finder finds the picture by the volume name and the path."""
    folder, name = picture.split("/")
    seconds = (created + MAC_EPOCH_OFFSET) & 0xFFFFFFFF
    body = struct.pack(
        ">h28pI2shI64pII4s4shhI2s10s",
        0, volume.encode()[:27], seconds, b"H+", 0, 0, name.encode()[:63], 0, seconds,
        b"\0" * 4, b"\0" * 4, -1, -1, 0, b"\0\0", b"\0" * 10,
    )

    def tag(kind: int, value: bytes) -> bytes:
        return struct.pack(">hH", kind, len(value)) + value + b"\0" * (len(value) % 2)

    def wide(text: str) -> bytes:
        return struct.pack(">H", len(text)) + text.encode("utf-16-be")

    body += tag(0, folder.encode())
    body += tag(2, f"{volume}:{folder}:{name}".encode())
    body += tag(14, wide(name))
    body += tag(15, wide(volume))
    body += tag(18, f"/{picture}".encode())
    body += tag(19, f"/Volumes/{volume}".encode())
    body += struct.pack(">hH", -1, 0)
    return struct.pack(">4sHH", b"\0" * 4, len(body) + 8, 2) + body


def record(name: str, code: str, kind: str, value: bytes) -> tuple[tuple[str, str], bytes]:
    data = struct.pack(">I", len(value)) + value if kind == "blob" else value
    head = struct.pack(">I", len(name)) + name.encode("utf-16-be") + code.encode() + kind.encode()
    return (name.lower(), code), head + data


def place(name: str, point: tuple[int, int]) -> tuple[tuple[str, str], bytes]:
    return record(name, "Iloc", "blob", struct.pack(">IIIHH", *point, 0xFFFFFFFF, 0xFFFF, 0))


def records(app: str, volume: str, created: int) -> list[bytes]:
    window = {
        "ContainerShowSidebar": False, "ShowPathbar": False, "ShowSidebar": False, "ShowStatusBar": False,
        "ShowTabView": False, "ShowToolbar": False, "SidebarWidth": 0,
        "WindowBounds": f"{{{{220, 180}}, {{{WINDOW[0]}, {WINDOW[1]}}}}}",
    }
    icons = {
        "arrangeBy": "none", "backgroundColorBlue": 1.0, "backgroundColorGreen": 1.0, "backgroundColorRed": 1.0,
        "backgroundImageAlias": alias(volume, PICTURE, created), "backgroundType": 2, "gridOffsetX": 0.0,
        "gridOffsetY": 0.0, "gridSpacing": 100.0, "iconSize": float(ICON_SIZE), "labelOnBottom": True,
        "showIconPreview": False, "showItemInfo": False, "textSize": 13.0, "viewOptionsVersion": 1,
    }
    binary = plistlib.FMT_BINARY
    made = [
        record(".", "bwsp", "blob", plistlib.dumps(window, fmt=binary)),
        record(".", "icvp", "blob", plistlib.dumps(icons, fmt=binary)),
        record(".", "vSrn", "long", struct.pack(">I", 1)),
        place(app, APP_PLACE),
        place("Applications", APPLICATIONS_PLACE),
        place("THIRD-PARTY-NOTICES.txt", NOTICES_PLACE),
    ]
    return [data for _, data in sorted(made, key=lambda item: item[0])]


class Blocks:
    """The buddy allocator of the file. Each block has a size of a power of two."""

    def __init__(self) -> None:
        self.free = {power: [1 << power] for power in range(5, 31)}
        self.used: list[tuple[int, int]] = []

    def take(self, size: int) -> tuple[int, int]:
        power = max(5, (size - 1).bit_length())
        found = next(p for p in range(power, 31) if self.free[p])
        offset = self.free[found].pop(0)
        while found > power:
            found -= 1
            self.free[found].append(offset + (1 << found))
        self.used.append((offset, power))
        return offset, power


def store(rows: list[bytes]) -> bytes:
    leaf = struct.pack(">II", 0, len(rows)) + b"".join(rows)
    blocks = Blocks()
    root = blocks.take(2048)
    top = blocks.take(20)
    node = blocks.take(max(4096, len(leaf)))
    header = struct.pack(">IIIII", 2, 0, len(rows), 1, 4096)
    addresses = [offset | power for offset, power in (root, top, node)]
    info = struct.pack(">II", len(addresses), 0)
    info += struct.pack(">256I", *addresses, *[0] * (256 - len(addresses)))
    info += struct.pack(">IB4sI", 1, 4, b"DSDB", 1)
    for power in range(32):
        offsets = sorted(blocks.free.get(power, []))
        info += struct.pack(f">I{len(offsets)}I", len(offsets), *offsets)
    end = max(offset + (1 << power) for offset, power in blocks.used)
    space = bytearray(end)
    space[0:32] = struct.pack(">4sIII16s", b"Bud1", root[0], 1 << root[1], root[0], b"\0" * 16)
    for (offset, _), data in ((root, info), (top, header), (node, leaf)):
        space[offset:offset + len(data)] = data
    return struct.pack(">I", 1) + bytes(space)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--folder", type=Path, required=True)
    parser.add_argument("--volume", required=True)
    parser.add_argument("--app", required=True)
    parser.add_argument("--created", type=int, default=0)
    given = parser.parse_args()
    for name in (given.app, "Applications", "THIRD-PARTY-NOTICES.txt", PICTURE):
        if not (given.folder / name).is_symlink() and not (given.folder / name).exists():
            parser.error(f"the folder has no {name}")
    (given.folder / ".DS_Store").write_bytes(store(records(given.app, given.volume, given.created)))


if __name__ == "__main__":
    main()
