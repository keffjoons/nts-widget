#!/usr/bin/env python3
"""Fail when TunerSnapshot.ChannelInfo stores a field nothing reads.

The wheel strip used to show the next show and a between-tracks line from
these fields. A later strip only reads the active track, but the snapshot
kept copying the old fields. A use counts only as a property read: `.name`
in Swift source outside comments and strings. Assignments (`.name =`) and
calls (`.name(`) do not count, so filling the field or calling a method of
the same name cannot hide an unread property. The match is by name: another
type's `.name` counts as a read too.
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "Shared" / "TunerChrome.swift"
STRUCT = "ChannelInfo"

READ = r"\.{name}\b(?!\s*(?:[+\-*/%]?=|\())"


def mask_swift(text):
    """Blank comments and string literals, preserving offsets and newlines."""
    out = list(text)
    i, n = 0, len(text)

    def blank(start, end):
        for k in range(start, end):
            if out[k] != "\n":
                out[k] = " "

    while i < n:
        if text.startswith("//", i):
            end = text.find("\n", i)
            end = n if end < 0 else end
            blank(i, end)
            i = end
        elif text.startswith("/*", i):
            i = _blank_block_comment(text, out, i)
        elif text[i] == '"':
            i = _blank_string(text, out, i)
        elif text[i] == "#":
            hashes = _hash_run(text, i)
            if hashes and i + hashes < n and text[i + hashes] == '"':
                i = _blank_string(text, out, i + hashes, hashes)
            else:
                i += 1
        else:
            i += 1
    return "".join(out)


def _hash_run(text, i):
    j = i
    while j < len(text) and text[j] == "#":
        j += 1
    return j - i


def _blank_block_comment(text, out, start):
    i, depth = start, 0
    while i < len(text):
        if text.startswith("/*", i):
            depth += 1
            i += 2
        elif text.startswith("*/", i):
            depth -= 1
            i += 2
            if depth == 0:
                for k in range(start, i):
                    if out[k] != "\n":
                        out[k] = " "
                return i
        else:
            i += 1
    raise ValueError("unterminated block comment")


def _blank_string(text, out, start, hashes=0):
    quote = '"'
    i = start + 1
    if text.startswith('"""', start):
        quote = '"""'
        i = start + 3
    end_quote = quote + ("#" * hashes)
    while i < len(text):
        if text.startswith(end_quote, i):
            for k in range(start, i + len(end_quote)):
                if out[k] != "\n":
                    out[k] = " "
            return i + len(end_quote)
        if hashes == 0 and text[i] == "\\":
            i += 2
            continue
        if hashes == 0 and text.startswith("\\(", i):
            for k in range(start, i):
                if out[k] != "\n":
                    out[k] = " "
            i = _scan_interpolation(text, out, i + 2)
            start = i
            continue
        i += 1
    raise ValueError("unterminated string")


def _scan_interpolation(text, out, i):
    depth = 0
    while i < len(text):
        if text.startswith("//", i):
            end = text.find("\n", i)
            end = len(text) if end < 0 else end
            for k in range(i, end):
                if out[k] != "\n":
                    out[k] = " "
            i = end
        elif text.startswith("/*", i):
            i = _blank_block_comment(text, out, i)
        elif text[i] == '"':
            i = _blank_string(text, out, i)
        elif text[i] == "(":
            depth += 1
            i += 1
        elif text[i] == ")":
            if depth == 0:
                return i + 1
            depth -= 1
            i += 1
        else:
            i += 1
    raise ValueError("unterminated string interpolation")


def struct_body(masked):
    match = re.search(r"\bstruct\s+" + STRUCT + r"\b[^{]*\{", masked)
    if not match:
        return None
    start = match.end()
    depth = 1
    i = start
    while i < len(masked) and depth:
        if masked[i] == "{":
            depth += 1
        elif masked[i] == "}":
            depth -= 1
        i += 1
    if depth:
        raise ValueError("unterminated " + STRUCT)
    return masked[start:i - 1], start


def stored_properties(body):
    """Names of stored properties declared at the top level of the struct."""
    names = []
    depth = 0
    for line in body.splitlines():
        if depth == 0:
            found = re.match(
                r"\s*(?:(?:public|private|fileprivate|internal|open|static|final)\s+)*"
                r"(?:var|let)\s+([A-Za-z_][A-Za-z0-9_]*)\b",
                line,
            )
            if found:
                names.append(found.group(1))
        depth += line.count("{") - line.count("}")
    return names


def property_reads(masked, name):
    return list(re.finditer(READ.format(name=re.escape(name)), masked))


def declaration_line(text, name, body_start):
    offset = body_start
    depth = 0
    for line in text[body_start:].splitlines(keepends=True):
        if depth == 0 and re.match(
            r"\s*(?:(?:public|private|fileprivate|internal|open|static|final)\s+)*"
            r"(?:var|let)\s+" + re.escape(name) + r"\b",
            line,
        ):
            return text.count("\n", 0, offset) + 1
        depth += line.count("{") - line.count("}")
        if depth < 0:
            break
        offset += len(line)
    return None


def swift_files():
    files = []
    for path in ROOT.rglob("*.swift"):
        if any(part.startswith(".") for part in path.relative_to(ROOT).parts):
            continue
        files.append(path)
    return files


def unread_fields():
    text = SOURCE.read_text()
    masked = mask_swift(text)
    found = struct_body(masked)
    if found is None:
        raise SystemExit(f"{SOURCE.relative_to(ROOT)} has no struct {STRUCT}")
    body, body_at = found
    names = stored_properties(body)
    if not names:
        raise SystemExit(f"struct {STRUCT} has no stored properties; the parser missed them")

    corpus = "\n".join(mask_swift(path.read_text()) for path in swift_files())
    unread = []
    for name in names:
        if property_reads(corpus, name):
            continue
        line = declaration_line(text, name, body_at)
        unread.append((name, line))
    return names, unread


def self_test():
    samples = {
        "rebroadcast.hasTracklist = true": ("hasTracklist", False),
        "hasTracklist: !state.nts1Tracks.isEmpty": ("hasTracklist", False),
        "state.activeTrack(for: .nts1, at: now)": ("activeTrack", False),
        "snapshot.info(for: station).activeTrack else": ("activeTrack", True),
        "nextTitle: state.nts1NextTitle": ("nextTitle", False),
        "let nextTitle = channel.next?.displayTitle": ("nextTitle", False),
        "info.nextTitle.map { $0 }": ("nextTitle", True),
        "// info.hasTracklist\nlet x = 1": ("hasTracklist", False),
    }
    for snippet, (name, expect) in samples.items():
        got = bool(property_reads(mask_swift(snippet), name))
        if got != expect:
            raise SystemExit(f"classifier self-test failed on {snippet!r}: got {got}, want {expect}")


def main():
    self_test()
    names, unread = unread_fields()
    if unread:
        print(f"unread {STRUCT} fields:", file=sys.stderr)
        for name, line in unread:
            where = f"{SOURCE.relative_to(ROOT)}:{line}" if line else SOURCE.relative_to(ROOT)
            print(f"  {where} {name}", file=sys.stderr)
        return 1
    print(f"ok: {STRUCT} fields are read: {', '.join(names)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
