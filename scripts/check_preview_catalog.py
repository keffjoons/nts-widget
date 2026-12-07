#!/usr/bin/env python3
"""Keep the preview names and the timeline description in one place.

render-v2.swift writes the two-lane PNGs. verify-nts-widget.sh lists the
expected names and sizes. SKILL.md is the written catalog of both layouts.
Those three lists must name the same files. When the widget timeline inserts
rebroadcast track changes, the skill and the manual plan have to say so
instead of claiming every timeline is a single entry.
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SHELL = ROOT / ".agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh"
SKILL = ROOT / ".agents/skills/verify-nts-widget/SKILL.md"
RENDER = ROOT / "scripts/render-v2.swift"
ENTRY = ROOT / "Shared/NTSWidgetEntry.swift"
MANUAL = ROOT / "MANUAL_TEST_PLAN.md"

PNG = re.compile(r"\b(\d{2}-[a-z0-9-]+\.png)\b")
ARRAY = re.compile(
    r"^(EXPECTED_(?:HARDWARE|TWO_LANE)_PREVIEWS)=\(\n(.*?)\n\)",
    re.M | re.S,
)
ENTRY_NAME = re.compile(r'"([^"]+\.png):(\d+):(\d+)"')
WRITE = re.compile(r"\\\(outDir\)/(\d{2}-[a-z0-9-]+\.png)")


def fail(message: str) -> None:
    print(f"preview catalog: {message}", file=sys.stderr)


def expected_lists(text: str) -> dict[str, list[str]]:
    found = {}
    for name, body in ARRAY.findall(text):
        rows = ENTRY_NAME.findall(body)
        if not rows:
            raise SystemExit(f"preview catalog: {name} has no preview rows")
        found[name] = [row[0] for row in rows]
    if set(found) != {"EXPECTED_HARDWARE_PREVIEWS", "EXPECTED_TWO_LANE_PREVIEWS"}:
        raise SystemExit("preview catalog: missing an EXPECTED_*_PREVIEWS array")
    return found


def main() -> int:
    failures = 0
    shell = SHELL.read_text(encoding="utf-8")
    skill = SKILL.read_text(encoding="utf-8")
    render = RENDER.read_text(encoding="utf-8")
    lists = expected_lists(shell)
    hardware = lists["EXPECTED_HARDWARE_PREVIEWS"]
    two_lane = lists["EXPECTED_TWO_LANE_PREVIEWS"]
    written = WRITE.findall(render)
    named_in_skill = PNG.findall(skill)

    if written != two_lane:
        failures += 1
        fail(
            "render-v2.swift writes "
            f"{written}, verify-nts-widget.sh expects {two_lane}"
        )

    allowed = set(hardware) | set(two_lane)
    unknown = sorted(set(named_in_skill) - allowed)
    if unknown:
        failures += 1
        fail(f"SKILL.md names previews that are not rendered: {', '.join(unknown)}")

    missing = [name for name in hardware + two_lane if name not in named_in_skill]
    if missing:
        failures += 1
        fail(f"SKILL.md omits previews: {', '.join(missing)}")

    entry = ENTRY.read_text(encoding="utf-8")
    manual = MANUAL.read_text(encoding="utf-8")
    if "RebroadcastTrack.transitionDates" in entry:
        if "RebroadcastTrack.transitionDates" not in skill:
            failures += 1
            fail("SKILL.md does not mention RebroadcastTrack.transitionDates")
        if "contains one entry" in skill:
            failures += 1
            fail("SKILL.md still says the timeline contains one entry")
        if "entries=1" in manual:
            failures += 1
            fail("MANUAL_TEST_PLAN.md still requires entries=1")
        if "rebroadcast" not in manual.lower():
            failures += 1
            fail("MANUAL_TEST_PLAN.md does not mention rebroadcast timeline entries")

    if failures:
        return 1

    print(
        f"ok: {len(hardware)} hardware and {len(two_lane)} two-lane previews, "
        "timeline description matches NTSWidgetEntry"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
