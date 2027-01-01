"""Checks that the compiler refuses wrong uses of FixedPointDecimal.

Each case is a small program of its own. The first ones must compile, so that a
broken setup does not look like a success.

Usage: python3 tests/fixedpoint/must_not_compile.py [directory of decimo.mojoc]
"""

import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

HEAD = """from decimo.prelude import *

comptime Price = FixedPointDecimal[12, 2]
comptime Rate = FixedPointDecimal[5, 4]


"""

MIXED = "def main() raises:\n    var a = Price(1)\n    var b = Rate(1)\n    _ = "
LINE = "def main() raises:\n    var a = Price(1)\n    "

# name, program, a part of the message (None if the program must compile)
CASES = [
    ("same type", MIXED + "a + b.rescale[12, 2]()\n", None),
    ("literals", LINE + "print(a * 2 + 1.25)\n", None),
    ("add two types", MIXED + "a + b\n", "error:"),
    ("subtract two types", MIXED + "a - b\n", "error:"),
    ("multiply two types", MIXED + "a * b\n", "error:"),
    ("divide two types", MIXED + "a / b\n", "error:"),
    ("compare two types", MIXED + "a < b\n", "error:"),
    ("equality of two types", MIXED + "a == b\n", "error:"),
    (
        "two types in a function that is not called",
        "def f(a: Price, b: Rate) raises -> Price:\n    return a + b\n\n\n"
        "def main():\n    pass\n",
        "error:",
    ),
    (
        "too many decimal places",
        LINE + "a = 1.239\n    print(a)\n",
        "has more decimal places",
    ),
    (
        "integer literal too large",
        LINE + "a = 10000000000\n    print(a)\n",
        "does not fit in this FixedPointDecimal",
    ),
    (
        "decimal literal too large",
        LINE + "a = 10000000000.5\n    print(a)\n",
        "does not fit in this FixedPointDecimal",
    ),
    # These three would be small numbers if their high bits were dropped.
    (
        "literal above 256 bits",
        LINE + f"a = {2**256 + 5}\n    print(a)\n",
        "does not fit in this FixedPointDecimal",
    ),
    (
        "literal whose scaled value wraps",
        LINE + f"a = {2**254}\n    print(a)\n",
        "does not fit in this FixedPointDecimal",
    ),
    (
        "unscaled literal too large",
        LINE + f"a = Price.from_unscaled({2**256 + 5})\n    print(a)\n",
        "does not fit in this FixedPointDecimal",
    ),
    (
        "factor too large",
        LINE + f"print(a * {2**64 + 1})\n",
        "does not fit in an Int",
    ),
    (
        "factor in place too large",
        LINE + f"a *= {2**64 + 1}\n    print(a)\n",
        "does not fit in an Int",
    ),
    (
        "divisor too large",
        LINE + f"a /= {2**64 + 1}\n    print(a)\n",
        "does not fit in an Int",
    ),
    (
        "factor of multiply_to too large",
        LINE + f"print(a.multiply_to[12, 2]({2**64 + 1}, .down))\n",
        "does not fit in an Int",
    ),
    (
        "one() without a digit before the point",
        "def main() raises:\n    print(FixedPointDecimal[5, 5].one())\n",
        "1 does not fit",
    ),
    (
        "39 digits",
        "def main() raises:\n    print(FixedPointDecimal[39, 2].zero())\n",
        "must be 1 to 38",
    ),
    (
        "scale above precision",
        "def main() raises:\n    print(FixedPointDecimal[5, 6].zero())\n",
        "must be 0 to its precision",
    ),
    (
        "exact product above 38 digits",
        "def main() raises:\n    var a = FixedPointDecimal[20, 2](1)\n"
        "    print(a.multiply_exact(a))\n",
        "needs more than 38 digits",
    ),
    (
        "exact sum above 38 digits",
        "def main() raises:\n    var a = FixedPointDecimal[38, 2](1)\n"
        "    print(a.add_exact(a))\n",
        "needs more than 38 digits",
    ),
]


def check(case, include, folder):
    """Compiles one program and returns what is wrong, or None."""
    index, (name, program, expected) = case
    source = os.path.join(folder, f"case_{index}.mojo")
    with open(source, "w") as file:
        file.write(HEAD + program)
    command = ["mojo", "build", "-I", include]
    command += ["-o", os.path.join(folder, f"case_{index}"), source]
    run = subprocess.run(command, capture_output=True, text=True)
    output = run.stdout + run.stderr
    if expected is None:
        return None if run.returncode == 0 else f"{name}: refused\n{output}"
    if run.returncode == 0:
        return f"{name}: compiled, but must be refused"
    if expected not in output:
        return f"{name}: refused without {expected!r}\n{output}"
    return None


def main():
    include = sys.argv[1] if len(sys.argv) > 1 else "tests"
    jobs = min(4, os.cpu_count() or 1)
    with tempfile.TemporaryDirectory() as folder:
        with ThreadPoolExecutor(jobs) as pool:
            results = list(
                pool.map(lambda c: check(c, include, folder), enumerate(CASES))
            )
    problems = [result for result in results if result]
    for problem in problems:
        print("FAIL", problem)
    print(f"{len(CASES) - len(problems)} of {len(CASES)} cases as expected")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
