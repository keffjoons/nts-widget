#!/usr/bin/env python3
"""Fail on stale faceplate references.

Two leftovers kept drifting after the dial index became a dot:

- Comments and docs cite docs/ files that are not in the repo.
- Prose still calls the index a pointer triangle, a dial pointer, a dial bead,
  or "the pointer". JogWheel draws it as a Circle filled with
  Theme.Hardware.badge.
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DOC_PATH = re.compile(r"docs/(?:[A-Za-z0-9_.-]+/)*[A-Za-z0-9_.-]+\.[A-Za-z0-9]+")
FORBIDDEN = (
    "pointer triangle",
    "dial pointer",
    "dial bead",
    "the pointer",
)
TEXT_SUFFIXES = {".swift", ".md"}
BADGE = re.compile(
    r"((?:[ \t]*///[^\n]*\n)+)[ \t]*static let badge\b",
)


def tracked_text_files():
    for path in sorted(ROOT.rglob("*")):
        if not path.is_file() or path.suffix not in TEXT_SUFFIXES:
            continue
        if any(part.startswith(".") and part != ".agents" for part in path.parts):
            # Keep the verifier skill. Skip .git and other hidden trees.
            if ".git" in path.parts:
                continue
        if ".git" in path.parts:
            continue
        yield path


def comment_text(swift: str) -> str:
    """Line comments only. Block comments are not used for this prose."""
    lines = []
    for line in swift.splitlines():
        marker = line.find("//")
        if marker >= 0:
            lines.append(line[marker:])
    return "\n".join(lines)


def main() -> int:
    failures = 0

    for path in tracked_text_files():
        text = path.read_text(encoding="utf-8")
        prose = text if path.suffix == ".md" else comment_text(text)
        lowered = prose.lower()
        for phrase in FORBIDDEN:
            if phrase in lowered:
                failures += 1
                print(
                    f"faceplate: {path.relative_to(ROOT)} still says {phrase!r}",
                    file=sys.stderr,
                )
        for cited in DOC_PATH.findall(text):
            if not (ROOT / cited).is_file():
                failures += 1
                print(
                    f"faceplate: {path.relative_to(ROOT)} cites missing {cited}",
                    file=sys.stderr,
                )

    theme = (ROOT / "Shared/Theme.swift").read_text(encoding="utf-8")
    badge = BADGE.search(theme)
    if badge is None:
        failures += 1
        print("faceplate: Theme.Hardware.badge has no doc comment", file=sys.stderr)
    else:
        comment = badge.group(1).lower()
        if "triangle" in comment or "pointer" in comment or "dot" not in comment:
            failures += 1
            print(
                "faceplate: Theme.Hardware.badge comment must describe the dial index dot",
                file=sys.stderr,
            )

    jog = (ROOT / "Shared/TunerChrome.swift").read_text(encoding="utf-8")
    if "Circle()" not in jog or "Theme.Hardware.badge" not in jog:
        failures += 1
        print(
            "faceplate: JogWheel no longer draws the index with Theme.Hardware.badge on a Circle",
            file=sys.stderr,
        )

    if failures:
        return 1

    print("ok: faceplate comments match the dial dot, and cited docs exist")
    return 0


if __name__ == "__main__":
    sys.exit(main())
