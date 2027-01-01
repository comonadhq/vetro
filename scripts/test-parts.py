#!/usr/bin/env python3
"""Share the unit test suites of VetroClient between several simulators.

test-parts.py <part> <parts> prints the xcodebuild arguments of one part.
Part 0 skips the suites of all other parts, so a new suite cannot get lost.
"""
import pathlib
import re
import sys

TARGET = "VetroClientTests"
SUITE = re.compile(r"^(?:@MainActor\s+)?(?:final\s+)?(?:struct|class|enum|actor)\s+(\w+Tests)\b", re.MULTILINE)


def suites() -> list[tuple[int, str]]:
    found = []
    for folder in ("apps/ClientAppleTests", "apps/SharedTests"):
        for path in sorted(pathlib.Path(folder).rglob("*.swift")):
            text = path.read_text()
            names = SUITE.findall(text)
            found += [(text.count("@Test") // len(names) + 1, name) for name in names]
    return sorted(found, key=lambda item: (-item[0], item[1]))


def split(parts: int) -> list[list[str]]:
    shares: list[list[str]] = [[] for _ in range(parts)]
    weights = [0] * parts
    for weight, name in suites():
        least = weights.index(min(weights))
        weights[least] += weight
        shares[least].append(name)
    return shares


def main() -> int:
    part, parts = int(sys.argv[1]), int(sys.argv[2])
    if not 0 <= part < parts:
        print("error: the part is not in the range", file=sys.stderr)
        return 2
    shares = split(parts)
    if part == 0:
        print(f"-only-testing:{TARGET}")
        for share in shares[1:]:
            for name in share:
                print(f"-skip-testing:{TARGET}/{name}")
    else:
        for name in shares[part]:
            print(f"-only-testing:{TARGET}/{name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
