#!/usr/bin/env python3
"""Fails if a function of the library raises anything but a `BaseError`.

A plain `raises` turns a `BaseError` into an `Error`, which is only text, so a
caller loses its kind. The compiler does not warn about it. The signature has to
say `raises BaseError`.

`__int__` and `__float__` are left out, as the traits of the standard library
ask for a plain `raises` there.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

LIBRARY = Path("src/decimo")
MOJO_SUFFIXES = (".mojo", ".\U0001f525")
NAME = re.compile(r"\s*def (\w+)")
# After `raises`: the error of the library, that of a generic type, or the one
# that ends an iteration.
WIDE = re.compile(r"\braises\b(?! +(BaseError|[\w.]+\.Failure|StopIteration|Never)\b)")
STRING = re.compile(r'"[^"]*"|\'[^\']*\'')
RETURNS_ERROR = re.compile(r"-> Error\b")
EXEMPT = ("__int__", "__float__")


def failures(path: Path):
    """Yields (line_number, problem) for every signature that is too wide."""
    in_docstring, name = False, ""
    for number, line in enumerate(path.read_text().splitlines(), 1):
        is_code = not in_docstring and not line.lstrip().startswith(("#", '"""'))
        if line.replace('\'"""\'', "").count('"""') % 2:
            in_docstring = not in_docstring
        if not is_code:
            continue
        code = STRING.sub("", line).split("#")[0]
        found = NAME.match(code)
        if found:
            name = found[1]
        if WIDE.search(code) and name not in EXEMPT:
            yield number, f"`{name}` does not declare `raises BaseError`"
        if RETURNS_ERROR.search(code):
            yield number, f"`{name}` returns an `Error`, not a `BaseError`"


def main(argv: list[str]) -> int:
    paths = [Path(a) for a in argv[1:]] or sorted(
        p for s in MOJO_SUFFIXES for p in LIBRARY.rglob("*" + s)
    )
    found = [
        f"{path}:{number}: {problem}"
        for path in paths
        if path.suffix in MOJO_SUFFIXES and path.exists() and LIBRARY in path.parents
        for number, problem in failures(path)
    ]
    for line in found:
        print(line)
    if found:
        print("Write `raises BaseError` instead (see this script for why).")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
