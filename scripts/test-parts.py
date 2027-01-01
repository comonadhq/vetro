#!/usr/bin/env python3
"""Share the tests of VetroClient between several simulators.

test-parts.py <units|journeys> <part> <parts> prints the xcodebuild arguments of one part.
Part 0 skips the suites of all other parts, so a new suite cannot get lost.
"""
import pathlib
import re
import sys

SUITE = re.compile(r"^(?:@MainActor\s+)?(?:final\s+)?(?:struct|class|enum|actor)\s+(\w+Tests)\b", re.MULTILINE)
PICTURES = "ScreenGalleryUITests"
KINDS = {
    "units": ("VetroClientTests", ("apps/ClientAppleTests", "apps/SharedTests"), "@Test"),
    "journeys": ("VetroClientUITests", ("apps/ClientAppleUITests",), "func test"),
}


def suites(folders: tuple[str, ...], mark: str) -> list[tuple[int, str]]:
    found = []
    for folder in folders:
        for path in sorted(pathlib.Path(folder).rglob("*.swift")):
            text = path.read_text()
            names = [name for name in SUITE.findall(text) if name != PICTURES]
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
    part, parts = int(sys.argv[2]), int(sys.argv[3])
    found = suites(folders, mark)
    if not 0 <= part < parts <= len(found):
        print("error: the part is not in the range", file=sys.stderr)
        return 2
    shares = split(found, parts)
    if part == 0:
        print(f"-only-testing:{target}")
        for name in [name for share in shares[1:] for name in share]:
            print(f"-skip-testing:{target}/{name}")
        if target == "VetroClientUITests":
            print(f"-skip-testing:{target}/{PICTURES}")
    else:
        for name in shares[part]:
            print(f"-only-testing:{target}/{name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
