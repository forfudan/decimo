#!/usr/bin/env python3
"""Runs the Mojo examples in the documentation and checks what they print.

Every fenced ```mojo block is compiled and run against the working tree, and
each `print(...)` whose trailing comment names a value is compared with the
line that print actually produced. A comment that only describes the result
in prose is left alone, so this checks the facts and not the wording. A block
without such a value is run too, so that an example that does not compile is
found. It may use a name from an earlier block, or show a struct on its own; that
is not an error. A block after a line `<!-- docexamples: skip, reason -->` is
left out.

Usage:
    python3 scripts/check_doc_examples.py README.md docs/user_manual.md ...

A block with no `def main` is a fragment: it gets `decimo.prelude`, every
`decimo` import that appeared earlier in the same file, and a `main` to sit
in. That is what a reader does when they work through a section from the top,
and it is why the imports accumulate rather than resetting at each block.
Only Decimo's own imports carry forward, because one line that will not
resolve would otherwise break every block after it.

The exit status is non-zero when a value disagrees or an example that was not
marked as raising fails to run, so this can gate a release. It is not in the
test suite because each block is a separate compile and the whole manual
takes minutes.
"""

import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

# A claim worth checking looks like a value: a number, a bool, a quoted
# string, one of the special values. Anything else is prose about the result.
_VALUE = re.compile(
    r"^(?:[-+]?[0-9][0-9_.,]*(?:[eE][-+]?[0-9]+)?|True|False|NaN|"
    r"[-+]?Infinity|\"[^\"]*\"|[-+]?0)$"
)

# A comment that says that the example raises.
_RAISES = re.compile(r"#\s*raises\b")

# Prose that happens to start with a digit, or a value written as an
# expression rather than as the digits the program prints.
_NOT_A_VALUE = re.compile(r"\.\.\.|\^|digits|bits|places|significant")


def blocks_of(path):
    """Yields `(line number, body lines)` for each fenced Mojo block."""
    lines = open(path, encoding="utf-8").read().split("\n")
    i = 0
    while i < len(lines):
        if lines[i].strip() == "```mojo":
            j = i + 1
            while j < len(lines) and lines[j].strip() != "```":
                j += 1
            if i == 0 or not lines[i - 1].startswith("<!-- docexamples: skip"):
                yield i + 2, lines[i + 1 : j]
            i = j
        i += 1


def claims_of(body):
    """The trailing comment of each `print(...)`, in the order they run."""
    out = []
    k = 0
    while k < len(body):
        if re.match(r"\s*print\(", body[k]):
            depth = body[k].count("(") - body[k].count(")")
            j = k
            while depth > 0 and j + 1 < len(body):
                j += 1
                depth += body[j].count("(") - body[j].count(")")
            m = re.search(r"#\s*(.*)$", body[j])
            out.append(m.group(1).strip() if m else "")
            k = j + 1
        else:
            k += 1
    return out


def value_of(claim):
    """The values a claim names, or None where it only describes the result."""
    if not claim or _NOT_A_VALUE.search(claim):
        return None
    candidate = claim.split(": ")[-1].strip().rstrip(".")
    if _VALUE.match(candidate):
        return candidate.strip('"')
    # Several values, as of `print(a, b)`.
    words = candidate.split()
    if len(words) > 1 and all(_VALUE.match(word) for word in words):
        return candidate
    return None


def holds(value, line):
    """Whether a printed line has the value, as whole words."""
    want, got = value.split(), line.split()
    return (
        value == line
        or any(got[k : k + len(want)] == want for k in range(len(got) - len(want) + 1))
        and bool(want)
    )


def split_imports(body):
    """The import statements of a block, and its other lines."""
    imports, rest = [], []
    k = 0
    while k < len(body):
        if body[k].startswith(("from ", "import ")):
            statement = body[k]
            # An import can go on over several lines.
            while statement.count("(") > statement.count(")"):
                k += 1
                statement += "\n" + body[k]
            imports.append(statement)
        else:
            rest.append(body[k])
        k += 1
    return imports, rest


def source_of(body, carried):
    """The runnable program for one block."""
    text = "\n".join(body)
    if "def main" in text:
        return text
    head, rest = split_imports(body)
    return (
        "from decimo.prelude import *\n"
        + "\n".join(carried + head)
        + "\n\n\ndef main() raises:\n"
        + "\n".join("    " + l for l in rest)
        + "\n    pass"
    )


def check_block(path, directory, start, body, carried):
    """Runs one block. Returns what is wrong with it."""
    claims = claims_of(body)
    has_value = any(value_of(c) for c in claims)
    text = source_of(body, carried)
    name = os.path.join(directory, "%s_%d.mojo" % (os.path.basename(path)[:-3], start))
    with open(name, "w", encoding="utf-8") as f:
        f.write(text + "\n")
    try:
        run = subprocess.run(
            ["pixi", "run", "one", name],
            capture_output=True,
            text=True,
            timeout=600,
        )
    except subprocess.TimeoutExpired:
        return ["%s:%d: the example did not finish" % (path, start)]
    if run.returncode != 0:
        if _RAISES.search("\n".join(body)):
            return []
        errors = [l for l in run.stderr.split("\n") if "error:" in l]
        is_fragment = "def main" not in "\n".join(body)
        if (
            is_fragment
            and not has_value
            and any(
                "unknown declaration" in l or "struct inside a function" in l
                for l in errors
            )
        ):
            return []
        return [
            "%s:%d: the example did not run -- %s"
            % (path, start, errors[0][-160:] if errors else "see above")
        ]
    got = [l for l in run.stdout.split("\n") if not l.startswith("\N{SPARKLES}")]
    while got and got[-1] == "":
        got.pop()
    wrong = []
    for k, claim in enumerate(claims):
        value = value_of(claim)
        if value is None:
            continue
        if "try:" in "\n".join(body):
            # Only one of the branches prints, so the lines do not count up.
            if not any(holds(value, line) for line in got):
                wrong.append("%s:%d: no line is %r" % (path, start, value))
            continue
        line = got[k] if k < len(got) else "<nothing printed>"
        if not holds(value, line):
            wrong.append(
                "%s:%d: print %d claims %r and prints %r"
                % (path, start, k, value, line)
            )
    return wrong


def check(path, directory):
    """Checks one file. Returns the number of disagreements."""
    jobs = []
    carried = []
    for start, body in blocks_of(path):
        jobs.append((path, directory, start, body, list(carried)))
        carried += [l for l in split_imports(body)[0] if l.startswith("from decimo")]
    # Each block takes up to 1 GB while it compiles.
    with ThreadPoolExecutor(min(4, os.cpu_count() or 1)) as pool:
        results = list(pool.map(lambda job: check_block(*job), jobs))
    problems = [line for result in results for line in result]
    for line in problems:
        print(line)
    return len(problems)


def main():
    paths = sys.argv[1:]
    if not paths:
        print(__doc__)
        return 2
    wrong = 0
    with tempfile.TemporaryDirectory() as directory:
        for path in paths:
            wrong += check(path, directory)
    if wrong:
        print("%d claim(s) in the documentation do not hold" % wrong)
        return 1
    print("every value the documentation claims is the value it prints")
    return 0


if __name__ == "__main__":
    sys.exit(main())
