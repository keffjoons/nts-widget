#!/usr/bin/env python3
"""Exit 0 only if NTSWidgetHostApp.init() returns early under XCTest.

The guard must be live code: an `if ProcessInfo.processInfo.environment[
"XCTestConfigurationFilePath"] != nil { ... return }` at the top level of
`init()`, outside any `#if` block, and before the first host service is
touched. The `return` must run whenever the guard does: it may not sit inside a
nested block or an `#if` region of the guard body. Comments and string literals
cannot satisfy the check.
"""

import re
import sys

HOST_SERVICES = re.compile(
    r"\b(RadioPlayerService|PlaybackControllerLocator|HostMediaControls|setActivationPolicy)\b"
)
GUARD = re.compile(
    r"\bif\s+ProcessInfo\s*\.\s*processInfo\s*\.\s*environment\s*"
    r'\[\s*"XCTestConfigurationFilePath"\s*\]\s*!=\s*nil\s*\{'
)
STRING_START = re.compile(r'#*"')


class SwiftSource:
    """Blanks comments in `code`; also blanks string literal text in `masked`.

    Both keep every character offset, so a match in one indexes the other.
    """

    def __init__(self, text):
        self.text = text
        self.code = list(text)
        self.masked = list(text)
        self._scan_code(0, in_interpolation=False)
        self.code = "".join(self.code)
        self.masked = "".join(self.masked)

    def _blank(self, start, end, *targets):
        for target in targets:
            for k in range(start, end):
                if target[k] != "\n":
                    target[k] = " "

    def _scan_code(self, i, in_interpolation):
        text, depth = self.text, 0
        while i < len(text):
            if text.startswith("//", i):
                end = text.find("\n", i)
                end = len(text) if end < 0 else end
                self._blank(i, end, self.code, self.masked)
                i = end
            elif text.startswith("/*", i):
                i = self._scan_block_comment(i)
            elif STRING_START.match(text, i):
                i = self._scan_string(i)
            elif in_interpolation and text[i] == "(":
                depth += 1
                i += 1
            elif in_interpolation and text[i] == ")":
                if depth == 0:
                    return i + 1
                depth -= 1
                i += 1
            else:
                i += 1
        if in_interpolation:
            raise ValueError("unterminated string interpolation")
        return i

    def _scan_block_comment(self, start):
        text, i, depth = self.text, start, 0
        while i < len(text):
            if text.startswith("/*", i):
                depth, i = depth + 1, i + 2
            elif text.startswith("*/", i):
                depth, i = depth - 1, i + 2
                if depth == 0:
                    self._blank(start, i, self.code, self.masked)
                    return i
            else:
                i += 1
        raise ValueError(f"unterminated block comment at offset {start}")

    def _scan_string(self, start):
        text = self.text
        hashes = STRING_START.match(text, start).end() - start - 1
        multiline = text.startswith('"""', start + hashes)
        quote = '"""' if multiline else '"'
        close = quote + "#" * hashes
        escape = "\\" + "#" * hashes
        i = start + hashes + len(quote)
        run_start = i
        while i < len(text):
            if text.startswith(close, i):
                self._blank(run_start, i, self.masked)
                return i + len(close)
            if text.startswith(escape, i):
                after = i + len(escape)
                if text.startswith("(", after):
                    self._blank(run_start, after + 1, self.masked)
                    i = self._scan_code(after + 1, in_interpolation=True)
                    run_start = i
                else:
                    i = after + 1
                continue
            if not multiline and text[i] == "\n":
                break
            i += 1
        raise ValueError(f"unterminated string literal at offset {start}")


def matching_brace(masked, open_index):
    depth = 0
    for k in range(open_index, len(masked)):
        if masked[k] == "{":
            depth += 1
        elif masked[k] == "}":
            depth -= 1
            if depth == 0:
                return k
    raise ValueError(f"unbalanced '{{' at offset {open_index}")


def has_unconditional_return(block):
    """True if `block` has a `return` statement that always runs.

    The `return` must sit at the block's own brace depth (not inside a nested
    `if`, `guard`, loop, `switch`, `do`, or closure), outside every `#if`
    region, and must start its own statement.
    """
    depth = conditional = 0
    for line in block.split("\n"):
        directive = re.match(r"\s*#(if|elseif|else|endif)\b", line)
        if directive:
            conditional += {"if": 1, "endif": -1}.get(directive.group(1), 0)
            continue
        statement_start = True
        for token in re.finditer(r"[{};]|\breturn\b|\S", line):
            text = token.group(0)
            if text == "return" and statement_start and depth == 0 and conditional == 0:
                return True
            if text == "{":
                depth += 1
            elif text == "}":
                depth -= 1
            statement_start = text in ";{}"
    return False


def find_problem(text):
    source = SwiftSource(text)
    code, masked = source.code, source.masked

    app = re.search(r"\bstruct\s+NTSWidgetHostApp\b[^{]*\{", masked)
    if not app:
        return "struct NTSWidgetHostApp not found"
    app_end = matching_brace(masked, app.end() - 1)
    init = re.compile(r"\binit\s*\(\s*\)\s*\{").search(masked, app.end(), app_end)
    if not init:
        return "NTSWidgetHostApp.init() not found"
    body_start = init.end()
    body_end = matching_brace(masked, body_start - 1)

    service = HOST_SERVICES.search(code, body_start, body_end)
    limit = service.start() if service else body_end
    for guard in GUARD.finditer(code, body_start, limit):
        prefix = masked[body_start : guard.start()]
        if prefix.count("{") != prefix.count("}"):
            continue  # nested inside another block, so not unconditional
        if len(re.findall(r"^\s*#if\b", prefix, re.M)) != len(
            re.findall(r"^\s*#endif\b", prefix, re.M)
        ):
            continue  # inside conditional compilation
        block_end = matching_brace(masked, guard.end() - 1)
        if has_unconditional_return(masked[guard.end() : block_end]):
            return None
    where = f"before {service.group(0)}" if service else "in init()"
    return f"no live XCTestConfigurationFilePath early-return guard {where}"


def main():
    if len(sys.argv) != 2:
        print("usage: check_xctest_guard.py <NTSWidgetHostApp.swift>", file=sys.stderr)
        return 2
    try:
        with open(sys.argv[1], encoding="utf-8") as handle:
            problem = find_problem(handle.read())
    except (OSError, UnicodeDecodeError, ValueError) as error:
        problem = str(error)
    if problem:
        print(f"xctest guard check: {problem}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
