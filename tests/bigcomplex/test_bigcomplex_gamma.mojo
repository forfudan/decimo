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


def test_a_part_close_to_zero() raises:
    """Off the real axis a part changes its sign too. Close to there it has to
    be worked out again with more bits."""
    var z = BigComplex("5+1.03701403175458636065106470297329003269976969j")
    _check(z.gamma(1, RoundingMode.ROUND_CEILING), "-5E-45", "3E+1", "gamma")
    z = BigComplex("2.5+1.10084031407206215719962053664855060885343938j")
    _check(z.lgamma(1, RoundingMode.ROUND_DOWN), "-1E-45", "0.8", "lgamma")


def test_where_one_method_hands_over_to_another() raises:
    """Some arguments that go wrong when an error bound is a little too small.
    The values come from mpmath."""
    var up = RoundingMode.ROUND_UP
    var floor = RoundingMode.ROUND_FLOOR
    _check(BigComplex("-2+2E-60j").lgamma(3, up), "137", "-7.86", "-2")
    _check(BigComplex("4+0.000123456789j").gamma(1, floor), "5", "0.0009", "4")
    _check(
        BigComplex("3.9+5j").gamma(60, floor),
        "0.149702854434258033525578942431437790559078010818938225813989",
        "0.249407228744268665805994119239070351849979173237386075895067",
        "3.9",
    )
    _check(
        BigComplex("1+7E-8j").gamma(60, up),
        "0.999999999999995153625622892958049853926201478544877402782266",
        "-4.04050965431069889771327505634214766051192582521048250684623E-8",
        "1",
    )
    _check(
        BigComplex("0.0002+1E-60j").lgamma(28, RoundingMode.ROUND_HALF_DOWN),
        "8.517077781178733404834989831",
        "-5.000576886726161782414592223E-57",
        "0.0002",
    )
    var nines = String()
    for _ in range(59):
        nines += "9"
    _check(
        BigComplex("-0." + nines + "3+1.23456789E-27j").gamma(60, up),
        "-0.422788927798550726534628874392441271242112777472021878362351",
        "810000007371000067076100610.392515554571891546604213072355327",
        "-1",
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


def test_next_to_a_pole_at_the_smallest_exponents() raises:
    """The squares and products on the way are out of range there, and so can
    the factorial be."""
    var down = RoundingMode.ROUND_DOWN
    var z = BigComplex("0.0001+3E-2250000000000000000j")
    _check(z.gamma(5), "9999.4", "-3.0000E-2249999999999999992", "0.0001")
    z = BigComplex("-7.0001+3E-2250000000000000000j")
    _check(z.gamma(5), "1.9837", "5.9524E-2249999999999999996", "-7.0001")
    z = BigComplex("0+1E-2300000000000000000j")
    _check(z.gamma(5), "-0.57722", "-1.0000E+2300000000000000000", "0")
    z = BigComplex("1E-2300000000000000000+1E-2300000000000000000j")
    _check(
        z.gamma(3, down),
        "4.99E+2299999999999999999",
        "-4.99E+2299999999999999999",
        "both",
    )
    z = BigComplex("1E-1000000000+1E-3000000000j")
    testing.assert_equal(String(z.gamma(3, down).imag), "-9.99E-1000000001")
    z = BigComplex("5+3E-2305843009213693945j")
    _check(z.gamma(5), "24.000", "1.0844E-2305843009213693943", "5")
    _check(z.lgamma(5), "3.1781", "4.5184E-2305843009213693945", "ln 5")
    # The two terms of the real part agree to forty digits.
    z = BigComplex(
        "5.772156649015328606065120900824024310421E-2000000001+1E-1000000000j"
    )
    testing.assert_equal(String(z.gamma(5).real), "-5.9336E-41")
    # `(1.35E+17)!` is close to the largest exponent, and `(1.7E+17)!` past it.
    z = BigComplex("-135000000000000000+1E-100000j")
    _check(
        z.gamma(5),
        "4.1115E-2253965303689886837",
        "-1.0424E-2253965303689786838",
        "large",
    )
    z = BigComplex("-100000000000000000+1E-2000000000000000000j")
    testing.assert_equal(
        String(z.gamma(12).imag), "-7.34552697119E+343429448190325173"
    )
    for text in ["-150000000000000000+1E-1000000000j", "-1E+19+1E-2000000000j"]:
        with testing.assert_raises(contains="too small"):
            _ = BigComplex(text).gamma()


def test_parts_at_opposite_ends_of_the_exponent_range() raises:
    """The difference of the two exponents does not fit in an `Int` twice."""
    var z = BigComplex("1E-2305843009213693951+12E+2305843009213693951j")
    var log = z.lgamma(40)
    testing.assert_true(
        String(log.real).startswith("-1.88495559215387594307758602996770173")
    )
    testing.assert_true(String(log.real).endswith("E+2305843009213693952"))
    testing.assert_true(String(log.imag).endswith("E+2305843009213693970"))
    testing.assert_true(z.conjugate().lgamma(40) == log.conjugate())
    with testing.assert_raises(contains="too small"):
        _ = BigComplex("1E-2305843009213693951+1E+2305843009213693951j").gamma()


def test_a_long_argument_next_to_an_integer() raises:
    """The digits past the precision do not make it slow. This took ten
    seconds."""
    var zeros = String()
    for _ in range(20000):
        zeros += "0"
    var a = BigDecimal("1.00001" + zeros + "1")
    var b = BigDecimal("0.00001")
    var short = BigComplex(BigDecimal("1.00001"), b)
    var long = BigComplex(a, b)
    testing.assert_true(long.gamma() == short.gamma(), "gamma")
    testing.assert_true(long.lgamma() == short.lgamma(), "lgamma")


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


def test_two_terms_that_cancel_next_to_one() raises:
    """The terms in `d` and `b^2` agree to forty digits, and then the next ones
    decide. They are not known where the first two are added up."""
    var b = BigDecimal("1E-10")
    # `(psi^2 + psi') / (2 psi)` at one, times `b^2`.
    var slope = BigDecimal(1).digamma(80)
    var pi = BigDecimal.pi(precision=80)
    var d = (
        slope.multiply(slope)
        .add(pi.multiply(pi).true_divide(BigDecimal(6), 80))
        .true_divide(slope.multiply(BigDecimal(2)), 40)
        .multiply(b.multiply(b))
    )
    for last in ["-1E-58", "0", "1E-58"]:
        var a = d.add(BigDecimal(1)).add(BigDecimal(String(last)))
        var z = BigComplex(a, b)
        var wide = z.gamma(90).real.copy()
        for mode in _modes():
            var want = wide.copy()
            want.round_to_precision_inplace(
                precision=5,
                rounding_mode=mode,
                remove_extra_digit_due_to_rounding=True,
                fill_zeros_to_precision=False,
            )
            testing.assert_true(z.gamma(5, mode).real == want, String(last))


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
    var z = BigComplex("1+1E-1152000000000000000j")
    testing.assert_equal(
        String(z.lgamma(5).real), "-8.2247E-2304000000000000001"
    )
    with testing.assert_raises(contains="too small"):
        _ = BigComplex("1+1E-1160000000000000000j").lgamma()
    # The two terms nearly cancel: the first is `0.5772... E-80`.
    var a = BigDecimal(1).subtract(BigDecimal("1E-80"))
    z = BigComplex(a, BigDecimal("8.377407E-41"))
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
