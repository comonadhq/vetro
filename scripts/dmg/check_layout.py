#!/usr/bin/env python3
"""Reads the window of the disk image as the Finder does: from the start of the file, through its index, to a record."""

import os
import plistlib
import struct
import sys
from collections.abc import Iterator

VALUE_SIZES = {b"long": 4, b"shor": 4, b"type": 4, b"bool": 1, b"comp": 8, b"dutc": 8}
Value = tuple[bytes, bytes]
Records = dict[tuple[str, str], Value]


class BrokenLayout(Exception):
    pass


def must(holds: bool, problem: str) -> None:
    if not holds:
        raise BrokenLayout(problem)


def piece(data: bytes, at: int, size: int) -> bytes:
    must(size > 0 and at + size <= len(data), f"the index names {size} bytes at {at}, outside the file")
    return data[at:at + size]


def addresses(data: bytes) -> tuple[int, list[int], bytes]:
    must(data[:8] == b"\0\0\0\1Bud1", "the layout file has a wrong start")
    root, size, again = struct.unpack(">III", data[8:20])
    must(root == again, "the two pointers to the index are not equal")
    info = piece(data, 4 + root, size)
    count = struct.unpack(">I", info[:4])[0]
    must(0 < count <= 256, f"the index has {count} blocks")
    table = list(struct.unpack(f">{count}I", info[8:8 + 4 * count]))
    must(table[0] & ~0x1F == root, "the first block of the index is not the index")
    return 4 + root + 8, table, info[8 + 4 * 256:]


def block(data: bytes, table: list[int], number: int) -> bytes:
    must(number < len(table), f"the index has no block {number}")
    address = table[number]
    return piece(data, 4 + (address & ~0x1F), 1 << (address & 0x1F))


def tree(names: bytes) -> int:
    at = 4
    for _ in range(struct.unpack(">I", names[:4])[0]):
        end = at + 1 + names[at]
        if names[at + 1:end] == b"DSDB":
            return struct.unpack(">I", names[end:end + 4])[0]
        at = end + 4
    raise BrokenLayout("the index names no records")


def row(node: bytes, at: int) -> tuple[tuple[str, str], Value, int]:
    name_end = at + 4 + 2 * struct.unpack(">I", node[at:at + 4])[0]
    name = node[at + 4:name_end].decode("utf-16-be")
    code, kind = node[name_end:name_end + 4], node[name_end + 4:name_end + 8]
    at = name_end + 8
    if kind in (b"blob", b"ustr"):
        size = struct.unpack(">I", node[at:at + 4])[0] * (2 if kind == b"ustr" else 1)
        at += 4
    else:
        size = VALUE_SIZES[kind]
    return (name, code.decode("ascii")), (kind, piece(node, at, size)), at + size


def rows(
    data: bytes, table: list[int], number: int, above: tuple[int, ...] = ()
) -> Iterator[tuple[tuple[str, str], Value]]:
    must(number not in above, "the index has a loop")
    node = block(data, table, number)
    last, count = struct.unpack(">II", node[:8])
    at = 8
    for _ in range(count):
        if last:
            yield from rows(data, table, struct.unpack(">I", node[at:at + 4])[0], (*above, number))
            at += 4
        key, value, at = row(node, at)
        yield key, value
    if last:
        yield from rows(data, table, last, (*above, number))


def read(data: bytes) -> Records:
    try:
        _, table, names = addresses(data)
        first, _, count = struct.unpack(">III", block(data, table, tree(names))[:12])
        found = list(rows(data, table, first))
    except (struct.error, KeyError, IndexError, ValueError) as error:
        raise BrokenLayout(f"the index leads to no record: {error!r}") from error
    must(len(found) == count == len(dict(found)), f"the index names {count} records and leads to {len(found)}")
    return dict(found)


def check(data: bytes, names: set[str]) -> None:
    records = read(data)

    def blob(name: str, code: str) -> bytes:
        must((name, code) in records, f"the layout has no {code} for {name}")
        kind, value = records[name, code]
        must(kind == b"blob", f"the {code} of {name} has the type {kind!r}")
        return value

    def place(name: str) -> tuple[int, int]:
        value = blob(name, "Iloc")
        must(len(value) == 16, f"the place of {name} has {len(value)} bytes")
        return struct.unpack(">II", value[:8])

    window, icons = plistlib.loads(blob(".", "bwsp")), plistlib.loads(blob(".", "icvp"))
    width, height = 640, 400
    must(window["WindowBounds"].endswith("{640, 400}}"), window["WindowBounds"])
    must(icons["backgroundType"] == 2, "the window has no picture")
    must(b"/.background/background.png" in icons["backgroundImageAlias"], "the window has a wrong picture")
    app = next(name for name in names if name.endswith(".app"))
    left, right, notices = place(app), place("Applications"), place("THIRD-PARTY-NOTICES.txt")
    must(left[0] < width / 2 < right[0] < width and left[1] == right[1] < height, f"{left} {right}")
    must(notices[1] > height, "the notices are in the visible part")
    visible = {name for name in names if not name.startswith(".")}
    must(visible == {app, "Applications", "THIRD-PARTY-NOTICES.txt"}, f"{visible}")


def broken_copies(data: bytes) -> Iterator[tuple[str, bytes]]:
    def with_number(copy: bytes, at: int, number: int) -> bytes:
        return copy[:at] + struct.pack(">I", number) + copy[at + 4:]

    yield "a broken pointer to the start", with_number(with_number(data, 8, 0x40), 16, 0x40)
    at, table, _ = addresses(data)
    for number in range(len(table)):
        yield f"a broken pointer to block {number}", with_number(data, at + 4 * number, 0)
    yield "a place that is text", data.replace(b"Ilocblob\0\0\0\x10", b"Ilocustr\0\0\0\x08")


def main() -> None:
    mount = sys.argv[1]
    with open(os.path.join(mount, ".DS_Store"), "rb") as file:
        data = file.read()
    names = set(os.listdir(mount))
    try:
        check(data, names)
    except BrokenLayout as problem:
        sys.exit(f"The layout is broken: {problem}.")
    for defect, copy in broken_copies(data):
        try:
            check(copy, names)
        except BrokenLayout:
            continue
        sys.exit(f"The check accepts a layout with {defect}.")


if __name__ == "__main__":
    main()
