"""
Test the gamma function of `BigComplex` and its logarithm.

The expected values come from CPython's `decimal`: Stirling's series at 260
digits after moving the argument 130 steps to the right, for negative real
parts too, and one rounding of each part. The code under test uses a
reflection formula there.
"""

from std import testing
from std.python import Python, PythonObject

from decimo.bigcomplex.bigcomplex import BigComplex
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.rounding_mode import RoundingMode


comptime _REFERENCE = """
import decimal, math, random
from decimal import Context, Decimal
from fractions import Fraction

WIDE = 260
BIG = dict(Emin=-10**15, Emax=10**15)
decimal.setcontext(Context(prec=WIDE, **BIG))
TINY = Decimal(10) ** -WIDE

def rounded(x, prec, mode):
    return str(Context(prec=prec, rounding=mode, **BIG).plus(x))

def cos_sin(x):
    n = 0
    while abs(x) > Decimal('0.001'):
        x, n = x / 2, n + 1
    c, s, term, k = Decimal(0), Decimal(0), Decimal(1), 0
    while abs(term) > abs(x) * TINY:
        k += 1
        term = term * x / k
        if k % 2:
            s += term if k % 4 == 1 else -term
        else:
            c += term if k % 4 == 2 else -term
    for _ in range(n):
        c, s = 2 * s * s, 2 * s * (1 - c)
    return 1 - c, s

def atan(x):
    n = 0
    while abs(x) > Decimal('0.001'):
        x, n = x / (1 + (1 + x * x).sqrt()), n + 1
    total, power, k = Decimal(0), x, 1
    while abs(power) > abs(x) * TINY:
        total += power / k if k % 4 == 1 else -power / k
        power, k = power * x * x, k + 2
    return total * 2 ** n

PI = 4 * atan(Decimal(1))

def angle(y, x):
    if abs(y) > abs(x):
        return (PI / 2).copy_sign(y) - atan(x / y)
    return atan(y / x) + (PI.copy_sign(y) if x < 0 else 0)

def times(x, y):
    return x[0] * y[0] - x[1] * y[1], x[0] * y[1] + x[1] * y[0]

def series(count):
    # `B(2k) / (2k (2k - 1))` for `k` from one.
    b = [Fraction(1)]
    for m in range(1, 2 * count + 1):
        b.append(-sum(math.comb(m + 1, i) * b[i] for i in range(m) if b[i]) / (m + 1))
    out = [b[2 * k] / (2 * k * (2 * k - 1)) for k in range(1, count + 1)]
    return [Decimal(x.numerator) / x.denominator for x in out]

SERIES = series(130)

def log_gamma(a, b):
    product, turns = (Decimal(1), Decimal(0)), 0.0
    for k in range(130):
        product = times(product, (a + k, b))
        turns += math.atan2(b, a + k)
    a += 130
    size = a * a + b * b
    log = size.ln() / 2, angle(b, a)
    re, im = times((a - Decimal('0.5'), b), log)
    re, im = re - a + (2 * PI).ln() / 2, im - b
    step = a / size, -b / size
    power, square = step, times(step, step)
    for c in SERIES:
        re, im = re + c * power[0], im + c * power[1]
        power = times(power, square)
    turn = angle(product[1], product[0])
    turn += 2 * PI * round((turns - float(turn)) / (2 * math.pi))
    size = product[0] ** 2 + product[1] ** 2
    return re - size.ln() / 2, im - turn

MODES = [
    decimal.ROUND_DOWN, decimal.ROUND_HALF_UP, decimal.ROUND_HALF_DOWN,
    decimal.ROUND_HALF_EVEN, decimal.ROUND_UP, decimal.ROUND_CEILING,
    decimal.ROUND_FLOOR,
]

def cases(count):
    rng = random.Random("gamma")
    out = []
    while len(out) < count:
        a = Decimal(rng.randint(-10**9, 10**9)).scaleb(rng.choice([-9, -8, -7]))
        b = Decimal(rng.randint(1, 10**9)).scaleb(rng.choice([-10, -8, -7, -30]))
        if rng.random() < 0.4:
            # Next to an integer or half of one, at two different distances.
            e = rng.randint(1, 30)
            a = Decimal(rng.randint(-9, 8)) / 2
            a += Decimal(rng.randint(-9, 9)).scaleb(-e)
            b = Decimal(rng.randint(1, 9)).scaleb(-e - rng.choice([0, 0, e, 20]))
        b = b if rng.random() < 0.5 else -b
        prec, mode = rng.choice([1, 2, 5, 16, 28, 50]), rng.randrange(7)
        x, y = log_gamma(a, b)
        row = [rounded(x, prec, MODES[mode]), rounded(y, prec, MODES[mode])]
        c, s = cos_sin(y)
        size = x.exp()
        row += [rounded(size * c, prec, MODES[mode]), rounded(size * s, prec, MODES[mode])]
        out.append([str(a), str(b), prec, mode] + row)
    return out
"""


def _modes() -> List[RoundingMode]:
    """The modes, in the order of `MODES` in the reference."""
    return [
        RoundingMode.ROUND_DOWN,
        RoundingMode.ROUND_HALF_UP,
        RoundingMode.ROUND_HALF_DOWN,
        RoundingMode.ROUND_HALF_EVEN,
        RoundingMode.ROUND_UP,
        RoundingMode.ROUND_CEILING,
        RoundingMode.ROUND_FLOOR,
    ]


def _check(z: BigComplex, real: String, imag: String, label: String) raises:
    """Asserts both parts, in value and in the sign of a zero."""
    var want_real = BigDecimal(real)
    var want_imag = BigDecimal(imag)
    testing.assert_true(
        z.real == want_real and z.real.sign == want_real.sign,
        label + ".real: got " + String(z.real) + ", expected " + real,
    )
    testing.assert_true(
        z.imag == want_imag and z.imag.sign == want_imag.sign,
        label + ".imag: got " + String(z.imag) + ", expected " + imag,
    )


def test_both_match_the_reference() raises:
    """Each part in every rounding mode, next to the poles too."""
    var namespace = Python.dict()
    Python.import_module("builtins").exec(_REFERENCE, namespace)
    var modes = _modes()
    for row in namespace["cases"](500):
        var z = BigComplex(
            BigDecimal(String(row[0])), BigDecimal(String(row[1]))
        )
        var precision = Int(py=row[2])
        var mode = modes[Int(py=row[3])]
        var label = String(z) + " to " + String(precision)
        _check(
            z.lgamma(precision, mode),
            String(row[4]),
            String(row[5]),
            "lgamma" + label,
        )
        _check(
            z.gamma(precision, mode),
            String(row[6]),
            String(row[7]),
            "gamma" + label,
        )


def test_known_values() raises:
    """A few values that mpmath gives too."""
    testing.assert_equal(
        String(BigComplex("1+1j").gamma()),
        "(0.4980156681183560427136911175-0.1549498283018106851249551305j)",
    )
    testing.assert_equal(
        String(BigComplex("100+200j").lgamma()),
        "(217.7733312907092690467140564+992.1387925281625393047932970j)",
    )
    testing.assert_equal(
        String(BigComplex("-20.25+30j").gamma(10)),
        "(1.041267790E-52+4.339310557E-52j)",
    )
    # The imaginary part is far outside `[-π, π]`.
    testing.assert_equal(
        String(BigComplex("1E+10+1j").lgamma()),
        "(220258509288.8105814699919231+23.02585092989045684018074788j)",
    )


def test_a_real_argument() raises:
    """The real part is that of `BigDecimal`. The sign of the zero makes the
    value for the conjugate the conjugate of the value."""
    for text in ["0.5", "1.25", "1.5", "7", "-0.5", "-1.5", "-1.6", "-2.5"]:
        var x = BigDecimal(text)
        var above = BigComplex(x, BigDecimal("1E-40"))
        var below = above.conjugate()
        var z = BigComplex(x, BigDecimal())
        testing.assert_true(z.gamma().real == x.gamma(), text)
        testing.assert_true(z.lgamma().real == x.lgamma(), text)
        testing.assert_true(z.gamma().imag.is_zero(), text)
        testing.assert_equal(z.gamma().imag.sign, above.gamma().imag.sign, text)
        testing.assert_equal(
            z.conjugate().gamma().imag.sign, below.gamma().imag.sign, text
        )
        testing.assert_equal(
            z.lgamma().imag.sign, above.lgamma().imag.sign, text
        )
        testing.assert_true(
            z.lgamma().imag == above.lgamma().imag or not x.sign
        )


def test_the_branch_cut_of_lgamma() raises:
    """On the negative real axis the imaginary part is a multiple of `π`, and
    the sign of the zero picks the side."""
    var pi = BigDecimal.pi(precision=28)
    testing.assert_true(BigComplex("-0.5+0j").lgamma().imag == -pi)
    testing.assert_true(BigComplex("-0.5-0j").lgamma().imag == pi)
    testing.assert_true(BigComplex("-0.5+1E-90j").lgamma().imag == -pi)
    testing.assert_equal(
        String(BigComplex("-2.5+0j").lgamma(10).imag), "-9.424777961"
    )
    # Rounded up, both are above the value.
    var up = RoundingMode.ROUND_CEILING
    testing.assert_equal(
        String(BigComplex("-0.5+0j").lgamma(3, up).imag), "-3.14"
    )
    testing.assert_equal(
        String(BigComplex("-0.5-0j").lgamma(3, up).imag), "3.15"
    )


def test_next_to_a_pole() raises:
    """`gamma(w)` is `1/w - 0.577 + ...`, and `1/w` can be short. No width
    shows on which side of it a part is."""
    var down = RoundingMode.ROUND_DOWN
    var up = RoundingMode.ROUND_UP
    var z = BigComplex("1E-1000000000+1E-1000000000j")
    _check(z.gamma(3, down), "4.99E+999999999", "-4.99E+999999999", "down")
    _check(z.gamma(3, up), "5.00E+999999999", "-5.00E+999999999", "up")
    # Here the constant is as large as `d / b^2`.
    z = BigComplex("1E-2000000000+1E-1000000000j")
    _check(z.gamma(5), "0.42278", "-1.0000E+1000000000", "the constant")
    # `1/w` is `(3 - 1j) / 10` and `3!` is six, so the real part is short.
    z = BigComplex(
        BigDecimal("-3").add(BigDecimal("3E-500")), BigDecimal("1E-500")
    )
    _check(z.gamma(3, down), "-5.00E+498", "1.66E+498", "-3 down")
    _check(z.gamma(3, up), "-5.01E+498", "1.67E+498", "-3 up")
    # Exponents whose squares are out of range.
    z = BigComplex("1E-2000000000000000000+1E-2000000000000000000j")
    _check(
        z.gamma(3),
        "5.00E+1999999999999999999",
        "-5.00E+1999999999999999999",
        "far",
    )
    z = BigComplex("-1E-2000000000000000000+1E-2000000000000000000j")
    _check(z.lgamma(5), "4.6052E+18", "-2.3562", "left of zero")
    z = BigComplex("0+278E-1397719154855162022j")
    _check(z.lgamma(5), "3.2184E+18", "-1.5708", "on the imaginary axis")


def test_next_to_a_positive_integer() raises:
    """`gamma(n + w)` is `(n - 1)! (1 + psi(n) w + ...)`."""
    var down = RoundingMode.ROUND_DOWN
    var up = RoundingMode.ROUND_UP
    # The square of a tiny imaginary part takes from the real part.
    var z = BigComplex("5+1E-1000000000j")
    _check(z.gamma(5, down), "23.999", "3.6146E-999999999", "5 down")
    _check(z.gamma(5, up), "24.000", "3.6147E-999999999", "5 up")
    z = BigComplex("1+3E-1000000000000000000j")
    testing.assert_equal(String(z.gamma(3, down).real), "0.999")
    testing.assert_equal(
        String(z.lgamma(5).real), "-7.4022E-2000000000000000000"
    )
    # `psi(1)` is negative and `psi(2)` positive.
    var off = BigDecimal("1E-600")
    z = BigComplex(BigDecimal(1).add(off), off)
    testing.assert_equal(String(z.gamma(3, down).real), "0.999")
    z = BigComplex(BigDecimal(2).add(off), off)
    testing.assert_equal(String(z.gamma(3, up).real), "1.01")
    z = BigComplex(BigDecimal(2).subtract(off), off)
    testing.assert_equal(String(z.gamma(3, down).real), "0.999")


def test_lgamma_next_to_its_zeros() raises:
    """Close to one and two the real part is a small multiple of the distance,
    or of the square of the imaginary part."""
    _check(
        BigComplex("1+1E-1000000000j").lgamma(5),
        "-8.2247E-2000000001",
        "-5.7722E-1000000001",
        "1",
    )
    _check(
        BigComplex("2+1E-1000000000j").lgamma(5),
        "-3.2247E-2000000001",
        "4.2278E-1000000001",
        "2",
    )
    # The two terms nearly cancel: the first is `0.5772... E-80`.
    var a = BigDecimal(1).subtract(BigDecimal("1E-80"))
    var z = BigComplex(a, BigDecimal("8.377407E-41"))
    testing.assert_true(abs(z.lgamma(5).real) < BigDecimal("1E-85"))


def test_lgamma_next_to_zero_with_a_far_smaller_part() raises:
    """The imaginary part is close to `-b/a`, which is short here."""
    var down = RoundingMode.ROUND_DOWN
    var up = RoundingMode.ROUND_UP
    # It is `-b/a (1 - (b/a)^2 / 3 + 0.577 a)`. The square is the larger term.
    var z = BigComplex("1E-1000000000+1E-1400000000j")
    testing.assert_equal(String(z.lgamma(3, up).imag), "-1.00E-400000000")
    testing.assert_equal(String(z.lgamma(3, down).imag), "-9.99E-400000001")
    # The two are about the same size, and the constant is larger than a third.
    z = BigComplex("1E-1000000000+1E-1500000000j")
    testing.assert_equal(String(z.lgamma(3, up).imag), "-1.01E-500000000")
    testing.assert_equal(String(z.lgamma(3, down).imag), "-1.00E-500000000")
    # The square is far smaller.
    z = BigComplex("1E-1000000000+1E-2500000000j")
    testing.assert_equal(String(z.lgamma(3, up).imag), "-1.01E-1500000000")


def test_large_arguments() raises:
    """The logarithm stays in range long after the function has left it."""
    var z = BigComplex("1E+1000000000+1E+1000000000j")
    _check(z.lgamma(5), "2.3026E+1000000009", "2.3026E+1000000009", "large")
    for text in ["1E+30+1j", "1E+1000000000+1j"]:
        with testing.assert_raises(contains="too large"):
            _ = BigComplex(text).gamma()
    for text in ["1E+30j", "-1E+30+1j", "-1E+30+1E-50j"]:
        with testing.assert_raises(contains="too small"):
            _ = BigComplex(text).gamma()


def test_every_precision() raises:
    """No precision runs out of terms or of bits. Of the arguments close to the
    real axis, three are close to a zero of `psi` or of `ln |gamma|`."""
    for text in [
        "1.3+2.7j",
        "-3.5+4j",
        "300+1j",
        "2+30j",
        "1+1E-9j",
        "0.3+1E-32j",
        "0.0001+1E-30j",
        "1.4616321449683623412626595423+1E-24j",
        "-2.4570247382208006+1E-13j",
        "1.000001+1E-20j",
    ]:
        var z = BigComplex(text)
        var gamma = z.gamma(460)
        var log = z.lgamma(460)
        for precision in range(1, 400, 9):
            var label = text + " to " + String(precision)
            var some = z.gamma(precision)
            testing.assert_true(
                some.real == gamma.real.add(BigDecimal(), precision)
                and some.imag == gamma.imag.add(BigDecimal(), precision),
                "gamma " + label,
            )
            some = z.lgamma(precision)
            testing.assert_true(
                some.real == log.real.add(BigDecimal(), precision)
                and some.imag == log.imag.add(BigDecimal(), precision),
                "lgamma " + label,
            )


def test_poles_and_bad_precisions_raise() raises:
    """Zero and the negative integers raise, and so does a precision below
    one."""
    for text in ["0", "-0-0j", "-1", "-7-0j", "-1E+30"]:
        with testing.assert_raises(contains="negative integer"):
            _ = BigComplex(text).gamma()
        with testing.assert_raises(contains="negative integer"):
            _ = BigComplex(text).lgamma()
    for precision in [0, -6]:
        with testing.assert_raises(contains="at least 1"):
            _ = BigComplex("1+1j").gamma(precision)
        with testing.assert_raises(contains="at least 1"):
            _ = BigComplex("1+1j").lgamma(precision)


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
