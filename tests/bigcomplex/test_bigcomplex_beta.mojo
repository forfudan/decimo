"""
Test the beta function of two `BigComplex` values.

The expected values come from CPython's `decimal`: Stirling's series at 260
digits for the three gammas, and exact fractions where one argument is a
positive integer.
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

def beta(a, b, c, d):
    x, y = log_gamma(a, b)
    for s, t, sign in [(c, d, 1), (a + c, b + d, -1)]:
        u, v = log_gamma(s, t)
        x, y = x + sign * u, y + sign * v
    c, s = cos_sin(y)
    return x.exp() * c, x.exp() * s

def exact(n, c, d):
    re, im, c, d = Fraction(1), Fraction(0), Fraction(c), Fraction(d)
    for k in range(n):
        re, im = re * (c + k) - im * d, re * d + im * (c + k)
    size = (re * re + im * im) / math.factorial(n - 1)
    parts = []
    for x in (re / size, -im / size):
        # The last digit says whether there is more.
        whole, rest = divmod(abs(x.numerator) * 10**WIDE, x.denominator)
        y = Decimal(10 * whole + (rest > 0)).scaleb(-WIDE - 1)
        parts.append(-y if x < 0 else y)
    return parts

def cases(count):
    rng = random.Random("beta")
    out = []
    part = lambda: Decimal(rng.randint(-10**6, 10**6)).scaleb(rng.choice([-7, -6, -5]))
    while len(out) < count:
        a, b, c, d = part(), part(), part(), part()
        kind = rng.randrange(4)
        if kind == 0:
            # Next to integers, or half of one.
            e = rng.randint(1, 30)
            a = Decimal(rng.randint(-9, 8)) / 2 + Decimal(rng.randint(-9, 9)).scaleb(-e)
            b = Decimal(rng.randint(1, 9)).scaleb(-e)
        elif kind == 1:
            a, b = Decimal(rng.choice([1, 1, 2, 3, 4, 5, 12])), Decimal(0)
            c = Decimal(rng.randint(-99, 99)) / rng.choice([1, 2, 10])
            d = Decimal(rng.randint(1, 99)) / rng.choice([1, 2, 10])
        elif kind == 2:
            # The sum is next to an integer.
            c = rng.randint(-5, 5) - a + Decimal(rng.randint(1, 9)).scaleb(-rng.randint(1, 30))
            d = -b + Decimal(rng.randint(1, 9)).scaleb(-rng.randint(1, 30))
        value = exact(int(a), c, d) if kind == 1 else beta(a, b, c, d)
        prec, mode = rng.choice([1, 2, 5, 16, 28, 50]), rng.randrange(7)
        row = [rounded(x, prec, MODES[mode]) for x in value]
        pairs = [str(a), str(b), str(c), str(d)]
        if rng.random() < 0.5:
            pairs = pairs[2:] + pairs[:2]
        out.append(pairs + [prec, mode] + row)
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


def test_it_matches_the_reference() raises:
    """Each part in every rounding mode, for both orders of the arguments."""
    var namespace = Python.dict()
    Python.import_module("builtins").exec(_REFERENCE, namespace)
    var modes = _modes()
    for row in namespace["cases"](400):
        var z = BigComplex(
            BigDecimal(String(row[0])), BigDecimal(String(row[1]))
        )
        var w = BigComplex(
            BigDecimal(String(row[2])), BigDecimal(String(row[3]))
        )
        var precision = Int(py=row[4])
        _check(
            z.beta(precision, modes[Int(py=row[5])], other=w),
            String(row[6]),
            String(row[7]),
            String(z) + ", " + String(w) + " to " + String(precision),
        )


def test_known_values() raises:
    """A few values that mpmath gives too."""
    var z = BigComplex("1+2j").beta(20, other=BigComplex("3+4j"))
    _check(z, "-0.061274167452252944196", "0.19751975615002245306", "1+2j")
    z = BigComplex("-2.5+1j").beta(20, other=BigComplex("0.3"))
    _check(z, "1.4279759840183607451", "-1.5938069550124448155", "-2.5+1j")
    # A negative real argument, and a negative real sum.
    z = BigComplex("-1.3").beta(20, other=BigComplex("0.7+2j"))
    _check(z, "-5.8468024106549782473", "6.213068188575632356", "-1.3")
    z = BigComplex("-1.3+1j").beta(20, other=BigComplex("-1.4-1j"))
    _check(z, "-0.08742404899531005953", "-0.023694666496098930239", "-1.3+1j")


def test_real_arguments() raises:
    """The real part is that of `BigDecimal`."""
    for text in ["0.5", "-1.5", "3"]:
        var x = BigDecimal(text)
        var y = BigDecimal("2.25")
        var got = BigComplex(x).beta(other=BigComplex(y))
        testing.assert_true(got.real == x.beta(other=y), text)
        testing.assert_true(got.imag.is_zero() and not got.imag.sign, text)
    var z = BigComplex("2-0j").beta(other=BigComplex("3-0j"))
    testing.assert_true(z.imag.is_zero() and z.imag.sign)
    z = BigComplex("2-0j").beta(other=BigComplex("3+0j"))
    testing.assert_true(z.imag.is_zero() and not z.imag.sign)


def test_rational_results() raises:
    """With a positive integer `n` it is `(n - 1)! / (w (w + 1) ...)`."""
    var one = BigComplex("1")
    testing.assert_equal(
        String(one.beta(other=BigComplex("1+1j"))), "(0.5-0.5j)"
    )
    # Both parts are exact, or on a boundary: `1 / (4 + 8j)` is `0.05 - 0.1j`.
    var z = one.beta(1, RoundingMode.ROUND_UP, other=BigComplex("4+8j"))
    _check(z, "0.05", "-0.1", "4+8j")
    z = one.beta(1, RoundingMode.ROUND_HALF_EVEN, other=BigComplex("2+2j"))
    _check(z, "0.2", "-0.2", "a tie")
    # `1 + 1j` and `2 + 1j` are `1 + 3j`.
    z = BigComplex("2").beta(other=BigComplex("1+1j"))
    _check(z, "0.1", "-0.3", "2")
    # A part that is zero: `(1 + 1j) 1j (-1 + 1j)` is `-2j`.
    z = BigComplex("3").beta(other=BigComplex("-1+1j"))
    _check(z, "0", "1", "3")


def test_rational_results_at_extreme_exponents() raises:
    """The terms of the fraction are too far apart to add up."""
    var down = RoundingMode.ROUND_DOWN
    var up = RoundingMode.ROUND_UP
    # `2 / (w (w + 1) (w + 2))` is `1/w - 1.5 + 1.75 w - 1.875 w^2 + ...`.
    var w = BigComplex("0+1E-2200000000000000000j")
    var z = BigComplex("3").beta(5, down, other=w)
    _check(z, "-1.4999", "-9.9999E+2199999999999999999", "down")
    z = BigComplex("3").beta(5, up, other=w)
    _check(z, "-1.5000", "-1.0000E+2200000000000000000", "up")
    # Not exact, so the zeros stay.
    testing.assert_equal(String(z.real), "-1.5000")
    # `1/w^2 - 1/w^3 + 1/w^4`, whose real part is `0.25 / x^3 - 0.25 / x^4`.
    w = BigComplex("1E+700000000000000000+1E+700000000000000000j")
    z = BigComplex("2").beta(3, up, other=w)
    _check(
        z,
        "2.50E-2100000000000000001",
        "-5.00E-1400000000000000001",
        "both large",
    )
    z = BigComplex("1").beta(3, down, other=BigComplex("1E+1000000000+1j"))
    _check(z, "9.99E-1000000001", "-9.99E-2000000001", "1")
    with testing.assert_raises(contains="too small"):
        _ = BigComplex("5").beta(
            5, other=BigComplex("2E+2300000000000000000+1j")
        )
    with testing.assert_raises(contains="too small"):
        _ = BigComplex("1").beta(
            5, other=BigComplex("3+7E+2300000000000000000j")
        )


def test_terms_too_small_to_hold() raises:
    """What is left out of a sum is not taken for zero."""
    var down = RoundingMode.ROUND_DOWN
    # With `x = 1E-2000000000000000000` it is `-6i / x`, less a term in `x`.
    var w = BigComplex("-2+1E-2000000000000000000j")
    var z = BigComplex("5").beta(10, other=w)
    _check(z, "0", "-6E+2000000000000000000", "5")
    # `1.5 + 3i / x`, less terms in `x^2` and `x`, which cannot be compared.
    w = BigComplex("-1+1E-2000000000000000000j")
    z = BigComplex("4").beta(10, other=w)
    _check(z, "1.5", "3E+2000000000000000000", "4")
    with testing.assert_raises(contains="could not be decided"):
        _ = BigComplex("4").beta(10, down, other=w)
    # `2i / (x (1 + x^2))`.
    w = BigComplex("-1+1E-1200000000000000000j")
    z = BigComplex("3").beta(10, down, other=w)
    _check(z, "0", "1.999999999E+1200000000000000000", "3")


def test_many_terms_far_apart() raises:
    """`1 / w` leads in the real part, and `h / a^2` in the other, where `h` is
    the imaginary part of `w`."""
    var z = BigComplex("64").beta(5, other=BigComplex("1E-3000+1E-9000000j"))
    _check(z, "1.0000E+3000", "-1.0000E-8994000", "64")


def test_a_part_that_is_zero() raises:
    """If the sum is real, a part can be exactly zero."""
    var z = BigComplex("1.5+2j")
    var got = z.beta(other=z.conjugate())
    testing.assert_true(got.imag.is_zero() and not got.real.is_zero())
    got = BigComplex("0+1j").beta(20, other=BigComplex("1-1j"))
    _check(got, "0", "-0.27202905498213316295", "1j")
    # `z (z + 1)` has no real part for this one.
    got = BigComplex("0.5625+0.9375j").beta(
        20, other=BigComplex("2.5625-0.9375j")
    )
    _check(got, "0", "-0.28718360179788748038", "0.5625")
    got = BigComplex("-1.5625+0.9375j").beta(
        20, other=BigComplex("0.4375-0.9375j")
    )
    _check(got, "0", "0.021682447050173892327", "-1.5625")
    # Neither part is zero, and there are too many factors to try.
    got = BigComplex("3-1j").beta(other=BigComplex("1E+1000+1j"))
    testing.assert_false(got.real.is_zero() or got.imag.is_zero())
    # The sum is one, with an odd and an even number of factors.
    got = BigComplex("47-8.7171j").beta(other=BigComplex("-46+8.7171j"))
    testing.assert_true(got.real.is_zero() and not got.imag.is_zero())
    got = BigComplex("-46.5+8.7j").beta(other=BigComplex("47.5-8.7j"))
    testing.assert_true(got.imag.is_zero() and not got.real.is_zero())
    # Too many factors to multiply.
    got = BigComplex("-30000.5+8.7j").beta(other=BigComplex("30001.5-8.7j"))
    testing.assert_true(got.imag.is_zero() and not got.real.is_zero())
    # More factors than the largest integer that is worked out exactly.
    got = BigComplex("-49+3j").beta(other=BigComplex("50-3j"))
    testing.assert_true(got.real.is_zero() and not got.imag.is_zero())


def test_a_part_that_is_zero_for_an_integer() raises:
    """With `w = -(n - 1) / 2 + bi` the factors are symmetric around zero."""
    var z = BigComplex("65").beta(10, other=BigComplex("-32+3j"))
    _check(z, "0", "-1225210638000000", "65")
    z = BigComplex("-32.5+3j").beta(10, other=BigComplex("66"))
    _check(z, "-2421508300000000", "0", "66")
    # Too many digits for the exact product.
    var w = BigComplex(BigDecimal("-19.5"), BigDecimal("0." + "7" * 3000))
    z = BigComplex("40").beta(10, other=w)
    _check(z, "38963499770", "0", "40")


def test_zero_where_only_the_sum_is_a_pole() raises:
    """`1 / gamma(z + w)` is zero there."""
    for text in ["-2.5-1j", "-3.5-1j", "-13.5-1j"]:
        var got = BigComplex("2.5+1j").beta(other=BigComplex(text))
        testing.assert_true(got.is_zero(), text)
    var got = BigComplex("1E+1000+1j").beta(other=BigComplex("-1E+1000-1j"))
    testing.assert_true(got.is_zero(), "1E+1000")


def test_a_part_next_to_a_short_number() raises:
    """Four times as many digits away from it as the exponent."""
    var z = BigComplex("1E-800+1E-800j").beta(
        10, RoundingMode.ROUND_DOWN, other=BigComplex("1-1E-800j")
    )
    _check(z, "4.999999999E+799", "-4.999999999E+799", "1E-800")


def test_bits_that_are_lost() raises:
    """In the sum of the logarithms, and to a sine close to zero."""
    var z = BigComplex("1E+40+3j").beta(20, other=BigComplex("-1E+40+2.5j"))
    _check(
        z,
        "9.5867062055651450984E-40",
        "-8.6216749321842223079E-40",
        "1E+40",
    )
    var w = BigComplex(BigDecimal("1.5"), BigDecimal("-1." + "9" * 59))
    z = BigComplex("1.5+2j").beta(20, other=w)
    testing.assert_equal(String(z.imag), "-3.0655976287146933552E-62")


def test_a_part_far_smaller_than_the_other() raises:
    """The value is about `(z + w) / (z w)`, which has no real part here. The
    first term with one is `1.2020... (z + w)^2`."""
    var z = BigComplex("-3E-200+7E-200j")
    var got = z.beta(5, other=BigComplex("3E-200+7E-200j"))
    _check(got, "-2.3560E-398", "-2.4138E+199", "tiny")


def test_arguments_that_raise() raises:
    """Poles, bad precisions, and parts that are too large or too small."""
    var w = BigComplex("1+1j")
    for text in ["0", "-1", "-7-0j", "-1E+30"]:
        with testing.assert_raises(contains="is not defined"):
            _ = BigComplex(text).beta(other=w)
        with testing.assert_raises(contains="is not defined"):
            _ = w.beta(other=BigComplex(text))
    with testing.assert_raises(contains="at least 1"):
        _ = w.beta(0, other=w)
    for text in ["1E+1001+1j", "2.5+1E-1001j", "-1E+1000000000+1j"]:
        with testing.assert_raises(contains="exponents up to 1000"):
            _ = w.beta(other=BigComplex(text))
        with testing.assert_raises(contains="exponents up to 1000"):
            _ = BigComplex(text).beta(other=w)
        # The largest integer that is worked out exactly.
        _ = BigComplex("64").beta(other=BigComplex(text))
        _ = BigComplex(text).beta(other=BigComplex("64"))
        with testing.assert_raises(contains="exponents up to 1000"):
            _ = BigComplex("65").beta(other=BigComplex(text))
    with testing.assert_raises(contains="too large"):
        _ = BigComplex("0.5+3E+40j").beta(other=BigComplex("-3E+1000+1j"))


def test_every_precision() raises:
    """No precision runs out of terms or of bits."""
    var pairs: List[String] = [
        "1.3+2.7j",
        "-3.5+4j",
        "300+1j",
        "0.25-1E-20j",
        "7",
        "0.1+2E-3j",
        "1E+40+3E+39j",
        "2.5+1j",
    ]
    for i in range(0, len(pairs), 2):
        var z = BigComplex(pairs[i])
        var w = BigComplex(pairs[i + 1])
        var wide = z.beta(460, other=w)
        for precision in range(1, 400, 13):
            var some = z.beta(precision, other=w)
            testing.assert_true(
                some.real == wide.real.add(BigDecimal(), precision)
                and some.imag == wide.imag.add(BigDecimal(), precision),
                pairs[i] + " to " + String(precision),
            )


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
