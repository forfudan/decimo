"""
Test `BigComplex` arithmetic: the operators, `add()`, `subtract()`,
`multiply()`, `true_divide()`, `conjugate()`, `abs()` and `arg()`.

The expected values come from CPython: the exact result with `Fraction`, each
part then rounded once by `decimal` to the precision asked for. That is the
promise: each part correctly rounded, not just close.
"""

from std import testing
from std.python import Python, PythonObject

from decimo.bigcomplex.bigcomplex import BigComplex
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigdecimal.constants import pi
from decimo.rounding_mode import RoundingMode


comptime _REFERENCE = """
from decimal import Context, Decimal, ROUND_HALF_EVEN, ROUND_DOWN, ROUND_UP
from fractions import Fraction
import sys

# The far-apart tests turn integers of several thousand digits into text.
sys.set_int_max_str_digits(0)

MODES = {"half_even": ROUND_HALF_EVEN, "down": ROUND_DOWN, "up": ROUND_UP}

def rounded(q, prec, mode):
    if prec == 0:
        # Exact: a decimal fraction has a terminating expansion.
        c = Context(prec=10000)
        return str(c.divide(Decimal(q.numerator), Decimal(q.denominator)))
    c = Context(prec=prec, rounding=MODES[mode])
    return str(c.divide(Decimal(q.numerator), Decimal(q.denominator)))

def parts(x):
    return Fraction(Decimal(str(x.real))), Fraction(Decimal(str(x.imag)))

def operate(op, a, b, c, d, prec, mode):
    a, b, c, d = (Fraction(Decimal(str(v))) for v in (a, b, c, d))
    if op == "add":
        re, im = a + c, b + d
    elif op == "sub":
        re, im = a - c, b - d
    elif op == "mul":
        re, im = a * c - b * d, a * d + b * c
    else:
        den = c * c + d * d
        re, im = (a * c + b * d) / den, (b * c - a * d) / den
    return [rounded(re, prec, mode), rounded(im, prec, mode)]

def modulus(a, b, prec, mode):
    # `Decimal.sqrt()` always rounds half-even, whatever the context says,
    # so the root is taken on integers and rounded here. A root that is not
    # exact gets a final digit 1, which rounds correctly in every mode.
    from math import isqrt
    exact = Context(prec=10000)
    a, b = Decimal(str(a)), Decimal(str(b))
    v = exact.add(exact.multiply(a, a), exact.multiply(b, b))
    if v == 0:
        return "0"
    _, digits, exp = v.as_tuple()
    m = int("".join(map(str, digits)))
    if exp % 2:
        m, exp = m * 10, exp - 1
    shift = prec + 2
    m *= 10 ** (2 * shift)
    r = isqrt(m)
    e = exp // 2 - shift
    if r * r != m:
        r, e = r * 10 + 1, e - 1
    q = Decimal((0, tuple(int(ch) for ch in str(r)), e))
    return str(Context(prec=prec, rounding=MODES[mode]).plus(q))
"""


struct _Rng(Movable):
    """Xorshift64, so that a failure can be replayed."""

    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next(mut self) -> UInt64:
        self.state ^= self.state << 13
        self.state ^= self.state >> 7
        self.state ^= self.state << 17
        return self.state

    def below(mut self, n: Int) -> Int:
        return Int(self.next() % UInt64(n))


def _random_decimal(mut rng: _Rng, reach: Int = 20) -> String:
    """A decimal of up to 40 digits, any sign, any point, sometimes an
    exponent up to `reach`; zero now and then."""
    if rng.below(12) == 0:
        return String("-0") if rng.below(2) == 0 else String("0")
    var count = 1 + rng.below(40)
    var digits = String()
    for i in range(count):
        var d = rng.below(10)
        if i == 0 and d == 0:
            d = 1
        digits += String(d)
    var point = rng.below(count + 1)
    var text = String("-") if rng.below(2) == 0 else String()
    if point == count:
        text += digits
    else:
        text += String(digits[byte=0:point]) if point > 0 else String("0")
        text += "." + String(digits[byte=point:count])
    if rng.below(4) == 0:
        text += "e" + String(rng.below(2 * reach + 1) - reach)
    return text^


def _reference() raises -> PythonObject:
    """The Python module the expected values come from."""
    var namespace = Python.dict()
    Python.import_module("builtins").exec(_REFERENCE, namespace)
    return namespace


def _assert_parts(
    got: BigComplex, expected: PythonObject, label: String
) raises:
    """Asserts both parts equal Python's in value."""
    var real = BigDecimal(String(expected[0]))
    var imag = BigDecimal(String(expected[1]))
    testing.assert_true(
        got.real == real,
        label + ".real: got " + String(got.real) + ", expected " + String(real),
    )
    testing.assert_true(
        got.imag == imag,
        label + ".imag: got " + String(got.imag) + ", expected " + String(imag),
    )


# ===----------------------------------------------------------------------=== #
# The four operations
# ===----------------------------------------------------------------------=== #


def test_operators_round_each_part_to_precision() raises:
    """`+ - * /` against the exact result rounded once to 28 digits."""
    var python = _reference()
    var rng = _Rng(0x5EED_C0DE)
    for _ in range(300):
        var a = _random_decimal(rng)
        var b = _random_decimal(rng)
        var c = _random_decimal(rng)
        var d = _random_decimal(rng)
        var x = BigComplex(BigDecimal(a), BigDecimal(b))
        var y = BigComplex(BigDecimal(c), BigDecimal(d))
        var label = String("(", x, ") op (", y, ")")
        _assert_parts(
            x + y, python["operate"]("add", a, b, c, d, 28, "half_even"), label
        )
        _assert_parts(
            x - y, python["operate"]("sub", a, b, c, d, 28, "half_even"), label
        )
        _assert_parts(
            x * y, python["operate"]("mul", a, b, c, d, 28, "half_even"), label
        )
        if not y.is_zero():
            _assert_parts(
                x / y,
                python["operate"]("div", a, b, c, d, 28, "half_even"),
                label + " /",
            )


def test_named_methods_are_exact_or_take_a_precision() raises:
    """`add`, `subtract` and `multiply` are exact by default; with a
    precision and a mode they round each part once, and so does
    `true_divide`."""
    var python = _reference()
    var rng = _Rng(0xC0FFEE)
    var modes: List[String] = ["half_even", "down", "up"]
    for _ in range(150):
        var a = _random_decimal(rng)
        var b = _random_decimal(rng)
        var c = _random_decimal(rng)
        var d = _random_decimal(rng)
        var x = BigComplex(BigDecimal(a), BigDecimal(b))
        var y = BigComplex(BigDecimal(c), BigDecimal(d))
        var label = String("(", x, ") op (", y, ")")
        _assert_parts(
            x.add(y), python["operate"]("add", a, b, c, d, 0, ""), label
        )
        _assert_parts(
            x.subtract(y), python["operate"]("sub", a, b, c, d, 0, ""), label
        )
        _assert_parts(
            x.multiply(y), python["operate"]("mul", a, b, c, d, 0, ""), label
        )

        var precision = 1 + rng.below(60)
        var name = modes[rng.below(3)]
        var mode = RoundingMode.half_even()
        if name == "down":
            mode = RoundingMode.ROUND_DOWN
        elif name == "up":
            mode = RoundingMode.ROUND_UP
        var setting = label + " at " + String(precision) + " " + name
        _assert_parts(
            x.add(y, precision, mode),
            python["operate"]("add", a, b, c, d, precision, name),
            setting + " +",
        )
        _assert_parts(
            x.subtract(y, precision, mode),
            python["operate"]("sub", a, b, c, d, precision, name),
            setting + " -",
        )
        _assert_parts(
            x.multiply(y, precision, mode),
            python["operate"]("mul", a, b, c, d, precision, name),
            setting + " *",
        )
        if not y.is_zero():
            _assert_parts(
                x.true_divide(y, precision, mode),
                python["operate"]("div", a, b, c, d, precision, name),
                setting + " /",
            )


def test_far_apart_parts() raises:
    """Parts thousands of digits apart, where `/` and `abs()` round their
    sums instead of forming them, still give each part correctly rounded."""
    var python = _reference()
    var rng = _Rng(0xFA12)
    var modes: List[String] = ["half_even", "down", "up"]
    for _ in range(60):
        var a = _random_decimal(rng, 3000)
        var b = _random_decimal(rng, 3000)
        var c = _random_decimal(rng, 3000)
        var d = _random_decimal(rng, 3000)
        var x = BigComplex(BigDecimal(a), BigDecimal(b))
        var y = BigComplex(BigDecimal(c), BigDecimal(d))
        var precision = 1 + rng.below(60)
        var name = modes[rng.below(3)]
        var mode = RoundingMode.half_even()
        if name == "down":
            mode = RoundingMode.ROUND_DOWN
        elif name == "up":
            mode = RoundingMode.ROUND_UP
        var setting = String("(", x, ") / (", y, ") at ", precision, " ", name)
        if not y.is_zero():
            _assert_parts(
                x.true_divide(y, precision, mode),
                python["operate"]("div", a, b, c, d, precision, name),
                setting,
            )
        var expected = BigDecimal(
            String(python["modulus"](a, b, precision, name))
        )
        testing.assert_true(x.abs(precision, mode) == expected, setting)

    # A quotient that is exact sits on a boundary in the directed modes, so
    # only the exact sums decide it.
    var y = BigComplex("1e2000+3j")
    var x = y.multiply(BigComplex("2-1j"))
    for mode in [
        RoundingMode.ROUND_DOWN,
        RoundingMode.ROUND_UP,
        RoundingMode.half_even(),
    ]:
        var q = x.true_divide(y, 10, mode)
        testing.assert_true(q == BigComplex("2-1j"), String(q))

    # Far beyond what exact sums could hold.
    var huge = BigDecimal("1e1000000000000")
    testing.assert_true(BigComplex(huge, BigDecimal(1)).abs() == huge)
    testing.assert_equal(
        String(BigComplex(huge, BigDecimal(1)).abs(28, RoundingMode.ROUND_UP)),
        "1.000000000000000000000000001E+1000000000000",
    )
    var q = BigComplex("1+1j").true_divide(
        BigComplex(huge, BigDecimal(1)), 28, RoundingMode.ROUND_DOWN
    )
    testing.assert_true(q.real == BigDecimal("1e-1000000000000"))
    testing.assert_equal(
        String(q.imag), "9.999999999999999999999999999E-1000000000001"
    )


def test_far_apart_quotients_on_and_beside_a_boundary() raises:
    """Quotients that are exact, halfway, or a hair either side of either,
    with the divisor's parts thousands of digits apart. A rounded quotient
    cannot settle these; the exact side test must."""
    var python = _reference()
    var rng = _Rng(0xB0DE)
    var modes: List[String] = ["half_even", "down", "up"]
    for _ in range(120):
        var precision = 1 + rng.below(30)
        var name = modes[rng.below(3)]
        var mode = RoundingMode.half_even()
        if name == "down":
            mode = RoundingMode.ROUND_DOWN
        elif name == "up":
            mode = RoundingMode.ROUND_UP
        # `w` has one digit more than the precision, ending in 5 or 0: a
        # midpoint or a value that is already rounded.
        var digits = String(1 + rng.below(9))
        for _ in range(precision - 1):
            digits += String(rng.below(10))
        digits += "5" if rng.below(2) == 0 else "0"
        var w_real = BigDecimal(
            ("-" if rng.below(2) == 0 else "") + digits + "e-3"
        )
        var w_imag = BigDecimal(String(rng.below(1000) - 500))
        var c = String(1 + rng.below(9), "e", 1500 + rng.below(1500))
        var d = String(1 + rng.below(99))
        if rng.below(2) == 0:
            c, d = d, c
        var y = BigComplex(BigDecimal(c), BigDecimal(d))
        var x = y.multiply(BigComplex(w_real, w_imag))
        # A hair either side, or none.
        var nudge = rng.below(3)
        if nudge > 0:
            var hair = BigDecimal("1e" + String(x.real.adjusted() - 2000))
            x = BigComplex(
                x.real.add(hair) if nudge == 1 else x.real.subtract(hair),
                x.imag.copy(),
            )
        var a = String(x.real)
        var b = String(x.imag)
        _assert_parts(
            x.true_divide(y, precision, mode),
            python["operate"]("div", a, b, c, d, precision, name),
            String("(", x.real.adjusted(), ") / (", c, ", ", d, ") at ")
            + String(precision, " ", name, " nudge ", nudge),
        )


def test_known_values() raises:
    """A few by hand, with mixed operands and the in-place forms."""
    var z = BigComplex("1.5-2j")
    var w = BigComplex("0.5+1j")
    testing.assert_equal(String(z * w), "(2.75+0.5j)")
    testing.assert_equal(String(z / w), "(-1-2j)")
    testing.assert_equal(String(1 / z), "(0.24+0.32j)")
    testing.assert_equal(String(BigComplex("1j") * BigComplex("1j")), "(-1+0j)")
    testing.assert_equal(
        String(BigComplex("0.1+0.2j").multiply(BigComplex("0.3+0.4j"))),
        "(-0.05+0.10j)",
    )
    # 1/3 per part, to 28 digits.
    testing.assert_equal(
        String(BigComplex("1+1j") / 3),
        "(0.3333333333333333333333333333+0.3333333333333333333333333333j)",
    )
    testing.assert_true(1 + z == BigComplex("2.5-2j"))
    testing.assert_true(z - 1 == BigComplex("0.5-2j"))
    testing.assert_true(2 * z == BigComplex("3-4j"))
    testing.assert_true(z * BigDecimal("2") == BigComplex("3-4j"))

    var v = z.copy()
    v += w
    v -= BigComplex("1j")
    v *= 2
    v /= BigComplex("2j")
    # ((2-2j) * 2) / 2j = (4-4j) / 2j = -2-2j
    testing.assert_true(v == BigComplex("-2-2j"), String(v))


def test_division_by_zero() raises:
    """A zero divisor raises, whatever the signs of its parts."""
    for divisor in [BigComplex("0j"), BigComplex("-0-0j"), BigComplex(0)]:
        with testing.assert_raises(contains="The divisor is zero"):
            _ = BigComplex("1+1j") / divisor
        with testing.assert_raises(contains="The divisor is zero"):
            _ = BigComplex("0j").true_divide(divisor, 10)


def test_a_real_divisor_matches_the_general_formula() raises:
    """The shortcut for a real divisor gives what the general formula gives."""
    var python = _reference()
    var rng = _Rng(0xD1D0)
    for _ in range(100):
        var a = _random_decimal(rng)
        var b = _random_decimal(rng)
        var c = _random_decimal(rng)
        if BigDecimal(c).is_zero():
            continue
        var x = BigComplex(BigDecimal(a), BigDecimal(b))
        var y = BigComplex(BigDecimal(c), BigDecimal("0"))
        _assert_parts(
            x.true_divide(y, 40),
            python["operate"]("div", a, b, c, "0", 40, "half_even"),
            String("(", x, ") / ", c),
        )


# ===----------------------------------------------------------------------=== #
# Parts, size and angle
# ===----------------------------------------------------------------------=== #


def test_negation_and_conjugate_flip_zeros_too() raises:
    """As in Python: `-(0j)` is `(-0-0j)`, and the conjugate of `1+0j` is
    `1-0j`."""
    testing.assert_equal(String(-BigComplex("0j")), "(-0-0j)")
    testing.assert_equal(String(-BigComplex("1.5-2j")), "(-1.5+2j)")
    testing.assert_equal(String(BigComplex("1+0j").conjugate()), "(1-0j)")
    testing.assert_equal(String(BigComplex("1.5-2j").conjugate()), "(1.5+2j)")
    testing.assert_equal(String(+BigComplex("1.5-2j")), "(1.5-2j)")


def test_abs_is_correctly_rounded() raises:
    """`abs()` against `decimal`'s square root of the exact sum of squares."""
    var python = _reference()
    var rng = _Rng(0xAB5)
    var modes: List[String] = ["half_even", "down", "up"]
    for _ in range(150):
        var a = _random_decimal(rng)
        var b = _random_decimal(rng)
        var z = BigComplex(BigDecimal(a), BigDecimal(b))
        var precision = 1 + rng.below(60)
        var name = modes[rng.below(3)]
        var mode = RoundingMode.half_even()
        if name == "down":
            mode = RoundingMode.ROUND_DOWN
        elif name == "up":
            mode = RoundingMode.ROUND_UP
        var expected = BigDecimal(
            String(python["modulus"](a, b, precision, name))
        )
        var got = z.abs(precision, mode)
        testing.assert_true(
            got == expected,
            String("abs(", z, ") at ", precision, " ", name, ": got ", got)
            + ", expected "
            + String(expected),
        )
    testing.assert_equal(String(BigComplex("3+4j").abs()), "5")
    testing.assert_equal(String(BigComplex("-0-0j").abs()), "0")


def test_arg_follows_cmath() raises:
    """The quadrant from the signs, and a zero part's sign choosing the side
    of the cut, as `cmath.phase()` does."""
    var whole = pi(28)
    var half = pi(40).true_divide(BigDecimal(2), 28)
    var quarter = pi(40).true_divide(BigDecimal(4), 28)
    testing.assert_true(BigComplex("1+1j").arg() == quarter)
    testing.assert_true(BigComplex("1j").arg() == half)
    testing.assert_true(BigComplex("-1j").arg() == -half)
    testing.assert_true(BigComplex("-1+0j").arg() == whole)
    testing.assert_true(BigComplex("-1-0j").arg() == -whole)
    testing.assert_equal(String(BigComplex("1+0j").arg()), "0")
    testing.assert_equal(String(BigComplex("1-0j").arg()), "-0")

    # The four zeros, against `cmath.phase()`: +0, -0, π, -π.
    var phase = Python.evaluate(
        "lambda r, i: __import__('cmath').phase(complex(float(r), float(i)))"
    )
    var copysign = Python.evaluate(
        "lambda x: __import__('math').copysign(1.0, x) < 0"
    )
    var zeros: List[String] = ["0", "-0"]
    for r in zeros:
        for i in zeros:
            var got = BigComplex(BigDecimal(r), BigDecimal(i)).arg()
            var expected = phase(r, i)
            var label = String("arg(", r, ", ", i, ")")
            testing.assert_equal(
                got.sign, Bool(copysign(expected)), label + " sign"
            )
            testing.assert_equal(got.is_zero(), Bool(expected == 0), label)


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
