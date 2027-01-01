#!/usr/bin/env python3
"""Share the tests of VetroClient between several simulators.

test-parts.py <units|journeys> <part> <parts> prints the xcodebuild arguments of one part.
Part 0 skips the suites of all other parts, so a new suite cannot get lost.
No part has the suites of APART. The test shop of Apple needs a process of its own,
and the pictures of the store are no test. scripts/check.sh runs the shop alone.
"""
import pathlib
import re
import sys

SUITE = re.compile(r"^(?:@MainActor\s+)?(?:final\s+)?(?:struct|class|enum|actor)\s+(\w+Tests)\b", re.MULTILINE)
APART = {"units": "ClientTierAndGroupsTests", "journeys": "ScreenGalleryUITests"}
KINDS = {
    "units": ("VetroClientTests", ("apps/ClientAppleTests", "apps/SharedTests"), "@Test"),
    "journeys": ("VetroClientUITests", ("apps/ClientAppleUITests",), "func test"),
}


def suites(folders: tuple[str, ...], mark: str, apart: str) -> list[tuple[int, str]]:
    found = []
    for folder in folders:
        for path in sorted(pathlib.Path(folder).rglob("*.swift")):
            text = path.read_text()
            names = [name for name in SUITE.findall(text) if name != apart]
            found += [(text.count(mark) // len(names) + 1, name) for name in names]
    return sorted(found, key=lambda item: (-item[0], item[1]))


def split(found: list[tuple[int, str]], parts: int) -> list[list[str]]:
    shares: list[list[str]] = [[] for _ in range(parts)]
    weights = [0] * parts
    for weight, name in found:
        least = weights.index(min(weights))
        weights[least] += weight
        shares[least].append(name)
    return shares


def main() -> int:
    target, folders, mark = KINDS[sys.argv[1]]
    apart = APART[sys.argv[1]]
    part, parts = int(sys.argv[2]), int(sys.argv[3])
    found = suites(folders, mark, apart)
    if not 0 <= part < parts <= len(found):
        print("error: the part is not in the range", file=sys.stderr)
        return 2
    shares = split(found, parts)
    if part == 0:
        print(f"-only-testing:{target}")
        for name in [name for share in shares[1:] for name in share] + [apart]:
            print(f"-skip-testing:{target}/{name}")
    else:
        for name in shares[part]:
            print(f"-only-testing:{target}/{name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
