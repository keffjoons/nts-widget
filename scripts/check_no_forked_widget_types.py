#!/usr/bin/env python3
"""Fail if a script redeclares a type that already lives in the app.

scripts/render-v2.swift compiles the shared widget. A second renderer that
copies Station, SharedPlayerState, or the widget view will drift from the
faceplate that actually ships. Top-level declarations in scripts/*.swift must
not reuse a top-level type from anywhere else in the repo.
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DECL = re.compile(
    r"^(?:@\w+\s+)*(?:(?:public|private|fileprivate|internal|open|final)\s+)*"
    r"(?:enum|struct|class|actor|protocol)\s+([A-Za-z_][A-Za-z0-9_]*)\b"
)


def top_level_types(path: Path) -> set[str]:
    """Column-0 declarations only. Comments and nested types do not count."""
    found = set()
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith((" ", "\t", "//")):
            continue
        match = DECL.match(line)
        if match:
            found.add(match.group(1))
    return found


def main() -> int:
    scripts = sorted((ROOT / "scripts").glob("*.swift"))
    canonical: dict[str, Path] = {}
    for path in sorted(ROOT.rglob("*.swift")):
        if path.parent == ROOT / "scripts":
            continue
        for name in top_level_types(path):
            canonical.setdefault(name, path.relative_to(ROOT))

    failures = []
    for path in scripts:
        overlap = sorted(top_level_types(path) & set(canonical))
        if overlap:
            where = ", ".join(f"{name} ({canonical[name]})" for name in overlap)
            failures.append(f"{path.relative_to(ROOT)} redeclares {where}")

    if failures:
        print("forked widget types:", file=sys.stderr)
        for failure in failures:
            print(f"  {failure}", file=sys.stderr)
        return 1

    print(f"ok: {len(scripts)} script(s), no forked widget types")
    return 0


if __name__ == "__main__":
    sys.exit(main())
