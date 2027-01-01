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

# What the compiler says about a value of another fixed-point type. Each text
# names the type, so that an unrelated error does not count.
OTHER_TYPE = "' to 'FixedPointDecimal["

# name, program, a part of the message (None if the program must compile)
CASES = [
    ("same type", MIXED + "a + b.rescale[12, 2]()\n", None),
    ("literals", LINE + "print(a * 2 + 1.25)\n", None),
    (
        "types that are the same for these numbers only",
        "def merge[s: Int, t: Int](a: FixedPointDecimal[9, s], "
        "b: FixedPointDecimal[9, t]):\n"
        "    var x = a.add_exact(b)\n    var y = b.add_exact(a)\n"
        "    print(x == y)\n\n\n"
        "def main():\n    merge(FixedPointDecimal[9, 2](1), "
        "FixedPointDecimal[9, 3](1))\n",
        OTHER_TYPE,
    ),
    ("add two types", MIXED + "a + b\n", OTHER_TYPE),
    ("subtract two types", MIXED + "a - b\n", OTHER_TYPE),
    ("multiply two types", MIXED + "a * b\n", OTHER_TYPE),
    ("divide two types", MIXED + "a / b\n", OTHER_TYPE),
    ("compare two types", MIXED + "a < b\n", OTHER_TYPE),
    ("equate two types", MIXED + "a == b\n", OTHER_TYPE),
    ("floor-divide two types", MIXED + "a // b\n", OTHER_TYPE),
    ("remainder of two types", MIXED + "a % b\n", OTHER_TYPE),
    ("add in place", MIXED + "a\n    a += b\n", OTHER_TYPE),
    (
        "two types in generic code",
        "def f[p: Int, s: Int, t: Int](a: FixedPointDecimal[p, s], "
        "b: FixedPointDecimal[p, t]) raises:\n    _ = a + b\n\n\n"
        "def main():\n    pass\n",
        OTHER_TYPE,
    ),
    (
        "two types in a function that is not called",
        "def f(a: Price, b: Rate) raises -> Price:\n    return a + b\n\n\n"
        "def main():\n    pass\n",
        OTHER_TYPE,
    ),
    (
        "multiply_to with a decimal literal",
        LINE + "print(a.multiply_to[12, 2](0.0825, .half_up))\n",
        "give the decimal literal a type first",
    ),
    (
        "multiply_to with a literal nan",
        LINE + "print(a.multiply_to[12, 2](FloatLiteral.nan, .half_up))\n",
        "give the decimal literal a type first",
    ),
    (
        "true_divide_to with a decimal literal",
        LINE + "print(a.true_divide_to[12, 2](0.0825, .half_up))\n",
        "give the decimal literal a type first",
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
        "the unscaled value does not fit",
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
        "must be 1 to 38, and the scale",
    ),
    (
        "scale above precision",
        "def main() raises:\n    print(FixedPointDecimal[5, 6].zero())\n",
        "must be 1 to 38, and the scale",
    ),
    (
        "scale above precision, with a run-time integer",
        "def main() raises:\n    var n = 5\n    print(FixedPointDecimal[5, 6](n))\n",
        "must be 1 to 38, and the scale",
    ),
    (
        "negative scale",
        "def main() raises:\n    print(FixedPointDecimal[12, -1](5))\n",
        "must be 1 to 38, and the scale",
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
