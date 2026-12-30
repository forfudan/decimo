"""Times one special function of a reference library for `docs/benchmarks.md`.

    bench_special.py <library> <function> <real|complex> <digits>

The same as `bench_special.mojo`, for mpmath, for MPFR through gmpy2, and for
Arb through python-flint. Prints a line of JSON, or `null` if the library is not
there or does not have the function.

The calls go through the interpreter, which adds well under a microsecond.
"""

from __future__ import annotations

import json
import sys
import time

MOST_ROUNDS = 1000
ROUND = 2_000_000
BUDGET = 300_000_000
BITS_PER_DIGIT = 3.3219280948873626
# The digits printed, for the generator to compare.
SHOWN = 24


def build_digits(count: int, seed: int) -> str:
    """Same sequence as in the other benchmarks."""
    step, offset = (31, 17) if seed == 7 else (37, 11)
    out = []
    state = seed
    for _ in range(count):
        state = (state * step + offset) % 9
        out.append(str(state + 1))
    return "".join(out)


def with_mpmath(name, kind, x, y, u, v, digits):
    import mpmath

    if mpmath.libmp.BACKEND != "gmpy":
        return None
    mpmath.mp.dps = digits
    function = {"lgamma": "loggamma"}.get(name, name)
    make = mpmath.mpc if kind == "complex" else lambda a, _: mpmath.mpf(a)
    call = getattr(mpmath, function)
    z, w = make(x, u), make(y, v)
    show = lambda t: mpmath.nstr(t, SHOWN, strip_zeros=False)
    return (
        (lambda: call(z, w)) if name == "beta" else (lambda: call(z)),
        lambda t: (show(mpmath.re(t)), show(mpmath.im(t))),
    )


def with_mpfr(name, kind, x, y, u, v, digits):
    import gmpy2

    call = getattr(gmpy2, "lngamma" if name == "lgamma" else name, None)
    if kind == "complex" or call is None:
        return None
    gmpy2.get_context().precision = int(digits * BITS_PER_DIGIT) + 2
    z = gmpy2.mpfr(x)

    def show(t):
        mantissa, exponent, _ = gmpy2.digits(t, 10, SHOWN)
        sign = "-" if mantissa.startswith("-") else ""
        return f"{sign}0.{mantissa.lstrip('-')}E{exponent}", "0"

    return (lambda: call(z)), show


def with_arb(name, kind, x, y, u, v, digits):
    import flint

    # A few bits more, as the last ones of a ball are lost to its radius.
    flint.ctx.prec = int(digits * BITS_PER_DIGIT) + 16
    make = flint.acb if kind == "complex" else lambda a, _: flint.arb(a)
    z, w = make(x, u), make(y, v)
    if name == "beta":
        call = lambda: z.gamma() * w.gamma() * (z + w).rgamma()
    else:
        call = getattr(z, name)
    show = lambda t: t.str(SHOWN, radius=False)
    if kind == "complex":
        return call, lambda t: (show(t.real), show(t.imag))
    return call, lambda t: (show(t), "0")


LIBRARIES = {"mpmath": with_mpmath, "mpfr": with_mpfr, "arb": with_arb}


def main() -> None:
    library, name, kind, digits_text = sys.argv[1:]
    digits = int(digits_text)
    x, y, u, v = (
        f"{whole}.{build_digits(digits - 1, seed)}"
        for whole, seed in ((2, 7), (3, 3), (1, 3), (1, 7))
    )
    try:
        work = LIBRARIES[library](name, kind, x, y, u, v, digits)
    except ImportError:
        work = None
    if work is None:
        print("null")
        return
    call, show = work
    first = best = None
    spent = 0
    calls = 1
    for i in range(MOST_ROUNDS):
        start = time.perf_counter_ns()
        for _ in range(calls):
            value = call()
        elapsed = time.perf_counter_ns() - start
        if i == 0:
            first = elapsed
            continue
        each = elapsed / calls
        best = each if best is None else min(best, each)
        spent += elapsed
        if spent > BUDGET:
            break
        calls = max(calls, int(ROUND / max(each, 1)))
    real, imag = show(value)
    print(json.dumps({"first": first, "best": best, "real": real, "imag": imag}))


if __name__ == "__main__":
    main()
