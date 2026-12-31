"""Times one special function of decimo for `docs/benchmarks.md`.

    bench_special <function> <real|complex> <digits>

One process does one measurement, so that the first call is really the first:
later ones find constants and Bernoulli numbers in a cache. Prints a line of
JSON. `bench_special.py` does the same for the other libraries.
"""

from std.sys import argv
from std.time import perf_counter_ns

from decimo.bigcomplex.bigcomplex import BigComplex
from decimo.bigdecimal.bigdecimal import BigDecimal

comptime MOST_ROUNDS = 1000
"""The most rounds that are timed."""

comptime ROUND = 2_000_000
"""The nanoseconds that a round of fast calls takes."""

comptime BUDGET = 300_000_000
"""The nanoseconds after which no other round is timed."""


def build_digits(count: Int, seed: Int) -> String:
    """A `count`-digit decimal string. Same sequence as the other benchmarks."""
    var out = String("")
    var state = seed
    var step = 31 if seed == 7 else 37
    var offset = 17 if seed == 7 else 11
    for _ in range(count):
        state = (state * step + offset) % 9
        out += String(state + 1)
    return out^


def argument(whole: String, seed: Int, digits: Int) raises -> BigDecimal:
    """A number with `digits` significant digits."""
    return BigDecimal(whole + "." + build_digits(digits - 1, seed))


def real(
    name: String, x: BigDecimal, y: BigDecimal, digits: Int
) raises -> BigDecimal:
    """Calls a function of a real number."""
    if name == "gamma":
        return x.gamma(digits)
    if name == "lgamma":
        return x.lgamma(digits)
    if name == "digamma":
        return x.digamma(digits)
    if name == "beta":
        return x.beta(digits, other=y)
    if name == "erf":
        return x.erf(digits)
    if name == "erfc":
        return x.erfc(digits)
    if name == "zeta":
        return x.zeta(digits)
    raise Error("unknown function: " + name)


def complex(
    name: String, z: BigComplex, w: BigComplex, digits: Int
) raises -> BigComplex:
    """Calls a function of a complex number."""
    if name == "gamma":
        return z.gamma(digits)
    if name == "lgamma":
        return z.lgamma(digits)
    if name == "digamma":
        return z.digamma(digits)
    if name == "beta":
        return z.beta(digits, other=w)
    if name == "erf":
        return z.erf(digits)
    if name == "erfc":
        return z.erfc(digits)
    if name == "zeta":
        return z.zeta(digits)
    raise Error("unknown function: " + name)


def main() raises:
    var arguments = argv()
    var name = String(arguments[1])
    var is_complex = arguments[2] == "complex"
    var digits = Int(String(arguments[3]))
    var x = argument("2", 7, digits)
    var y = argument("3", 3, digits)
    var z = BigComplex(x, argument("1", 3, digits))
    var w = BigComplex(y, argument("1", 7, digits))

    var sink = 0
    var first = 0
    var best = 0.0
    var spent = 0
    var calls = 1
    var value = BigComplex()
    for i in range(MOST_ROUNDS):
        var start = perf_counter_ns()
        for _ in range(calls):
            if is_complex:
                value = complex(name, z, w, digits)
            else:
                value.real = real(name, x, y, digits)
            sink += value.real.scale
        var elapsed = Int(perf_counter_ns() - start)
        if i == 0:
            first = elapsed
            continue
        var each = Float64(elapsed) / Float64(calls)
        best = each if i == 1 else min(best, each)
        spent += elapsed
        if spent > BUDGET:
            break
        # The clock may tick once in a microsecond only.
        calls = max(calls, Int(Float64(ROUND) / max(each, 1.0)))
    if sink == -987654321:
        print("unreachable")
    print(
        t'{{"first": {first}, "best": {best}, "real": "',
        value.real.add(BigDecimal(), 24),
        '", "imag": "',
        value.imag.add(BigDecimal(), 24),
        '"}',
        sep="",
    )
