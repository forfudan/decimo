"""
Test the digamma function of `BigComplex`.

The expected values come from CPython's `decimal`: the derivative of Stirling's
series at 260 digits after moving the argument 130 steps to the right, for
negative real parts too, and one rounding of each part. The code under test uses
a reflection formula there.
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
    # `B(2k) / (2k)` for `k` from one.
    b = [Fraction(1)]
    for m in range(1, 2 * count + 1):
        b.append(-sum(math.comb(m + 1, i) * b[i] for i in range(m) if b[i]) / (m + 1))
    out = [b[2 * k] / (2 * k) for k in range(1, count + 1)]
    return [Decimal(x.numerator) / x.denominator for x in out]

SERIES = series(130)

def digamma(a, b):
    re, im = Decimal(0), Decimal(0)
    for k in range(130):
        size = (a + k) ** 2 + b * b
        re, im = re - (a + k) / size, im + b / size
    a += 130
    size = a * a + b * b
    re, im = re + size.ln() / 2 - a / size / 2, im + angle(b, a) + b / size / 2
    step = a / size, -b / size
    square = times(step, step)
    power = square
    for c in SERIES:
        re, im = re - c * power[0], im - c * power[1]
        power = times(power, square)
    return re, im

MODES = [
    decimal.ROUND_DOWN, decimal.ROUND_HALF_UP, decimal.ROUND_HALF_DOWN,
    decimal.ROUND_HALF_EVEN, decimal.ROUND_UP, decimal.ROUND_CEILING,
    decimal.ROUND_FLOOR,
]

def cases(count):
    rng = random.Random("digamma")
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
        elif rng.random() < 0.3:
            # Far to the right, where the imaginary part is close to `b / a`.
            e = rng.randint(1, 30)
            a = Decimal(rng.choice([1, 2, 4, 6, 15, 24])).scaleb(e)
            b = Decimal(rng.choice([1, 2, 3, 6, 15])).scaleb(rng.randint(-20, e))
        b = b if rng.random() < 0.5 else -b
        prec, mode = rng.choice([1, 2, 5, 16, 28, 50]), rng.randrange(7)
        row = [rounded(x, prec, MODES[mode]) for x in digamma(a, b)]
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


def test_it_matches_the_reference() raises:
    """Each part in every rounding mode, next to the poles too."""
    var namespace = Python.dict()
    Python.import_module("builtins").exec(_REFERENCE, namespace)
    var modes = _modes()
    for row in namespace["cases"](800):
        var z = BigComplex(
            BigDecimal(String(row[0])), BigDecimal(String(row[1]))
        )
        var precision = Int(py=row[2])
        _check(
            z.digamma(precision, modes[Int(py=row[3])]),
            String(row[4]),
            String(row[5]),
            String(z) + " to " + String(precision),
        )


def test_known_values() raises:
    """A few values that mpmath gives too."""
    testing.assert_equal(
        String(BigComplex("1+2j").digamma()),
        "(0.7145915153739775266568698705+1.320807282642230228386087650j)",
    )
    testing.assert_equal(
        String(BigComplex("-20.25+0.5j").digamma()),
        "(3.303947996891702942084970398+3.105793966763796981213913824j)",
    )
    testing.assert_equal(
        String(BigComplex("100+200j").digamma(50)),
        "(5.4088901422042081922881813931919113456921927801889+1.1091500511306238475246435439415494038254187180598j)",
    )
    testing.assert_equal(
        String(BigComplex("0+1E+20j").digamma()),
        "(46.05170185988091368035982909+1.570796326794896619236321692j)",
    )


def test_the_real_part_close_to_zero() raises:
    """The real part has zeros off the real axis too. Close to there it has to
    be worked out again with more bits."""
    var z = BigComplex("1+0.88382063789418474537704091472318567796009j")
    testing.assert_equal(String(z.digamma(5).real), "1.6444E-42")
    # The zero on the real axis, with its digits cut off.
    z = BigComplex("1.4616321449683623412626595423+1E-24j")
    testing.assert_equal(String(z.digamma(5).real), "-2.4890E-29")


def test_a_real_argument() raises:
    """The real part is that of `BigDecimal`, and the zero keeps its sign."""
    for text in ["0.5", "1.25", "1.5", "7", "-0.5", "-1.5", "-2.6", "1E+30"]:
        var x = BigDecimal(text)
        for zero in ["0", "-0"]:
            var got = BigComplex(x, BigDecimal(String(zero))).digamma()
            testing.assert_true(got.real == x.digamma(), text)
            testing.assert_true(got.imag.is_zero(), text)
            testing.assert_equal(got.imag.sign, zero == "-0", text)


def test_next_to_a_pole() raises:
    """`psi(w)` is `-1/w - 0.577 + 1.64 w`, and `1/w` can be short. No width
    shows on which side of it a part is."""
    var down = RoundingMode.ROUND_DOWN
    var up = RoundingMode.ROUND_UP
    var z = BigComplex("1E-1000000000+1E-1000000000j")
    _check(z.digamma(3, down), "-5.00E+999999999", "5.00E+999999999", "down")
    _check(z.digamma(3, up), "-5.01E+999999999", "5.01E+999999999", "up")
    # On the other side the constant is taken from a positive number.
    z = BigComplex("-1E-1000000000+1E-1000000000j")
    _check(z.digamma(3, down), "4.99E+999999999", "5.00E+999999999", "left")
    # At any other pole the constant is positive.
    z = BigComplex(
        BigDecimal("-3").add(BigDecimal("3E-500")), BigDecimal("1E-500")
    )
    _check(z.digamma(3, down), "-2.99E+499", "1.00E+499", "-3 down")
    _check(z.digamma(3, up), "-3.00E+499", "1.01E+499", "-3 up")
    # Here the constant is as large as `d / b^2`.
    z = BigComplex("1E-2000000000+1E-1000000000j")
    _check(z.digamma(5), "-1.5772", "1.0000E+1000000000", "the constant")
    # Straight above a pole the real part is the constant.
    z = BigComplex("-3+1E-1000000000j")
    _check(z.digamma(5), "1.2561", "1.0000E+1000000000", "-3")
    # A pole so far out that `1 - n` has too many digits to write.
    z = BigComplex("-1E+1000000000000+1E-1000000000j")
    _check(
        z.digamma(5, up),
        "2.3026E+12",
        "1.0001E+1000000000",
        "far out",
    )


def test_at_the_ends_of_the_exponent_range() raises:
    """The squares and products on the way are out of range there."""
    var z = BigComplex("1E-2300000000000000000+1E-2300000000000000000j")
    _check(
        z.digamma(3, RoundingMode.ROUND_DOWN),
        "-5.00E+2299999999999999999",
        "5.00E+2299999999999999999",
        "both small",
    )
    z = BigComplex("1E-2300000000000000000+1E+2300000000000000000j")
    _check(z.digamma(5), "5.2959E+18", "1.5708", "far apart")
    z = BigComplex("1E+2300000000000000000+1E+1000000000000000000j")
    _check(
        z.digamma(3, RoundingMode.ROUND_UP),
        "5.30E+18",
        "1.01E-1300000000000000000",
        "both large",
    )
    z = BigComplex("0.5+3E-2250000000000000000j")
    _check(z.digamma(5), "-1.9635", "1.4804E-2249999999999999999", "0.5")
    with testing.assert_raises(contains="too small"):
        _ = BigComplex(
            "1E+2000000000000000000+1E-2000000000000000000j"
        ).digamma()


def test_far_to_the_right() raises:
    """The imaginary part is `b/a (1 + 1/(2a) - (b/a)^2 / 3 + ...)`, and `b/a`
    can be short."""
    var down = RoundingMode.ROUND_DOWN
    var up = RoundingMode.ROUND_UP
    # The first term after `b/a` is the larger one, then the second.
    var z = BigComplex("1E+1000000000+1j")
    testing.assert_equal(String(z.digamma(3, down).imag), "1.00E-1000000000")
    testing.assert_equal(String(z.digamma(3, up).imag), "1.01E-1000000000")
    z = BigComplex("1E+1000000000+1E+900000000j")
    testing.assert_equal(String(z.digamma(3, down).imag), "9.99E-100000001")
    testing.assert_equal(String(z.digamma(3, up).imag), "1.00E-100000000")
    # For `b^2 = 1.5 a` the two cancel, and what is left is negative.
    z = BigComplex("1.5E+2000000000+1.5E+1000000000j")
    testing.assert_equal(String(z.digamma(3, down).imag), "9.99E-1000000001")
    testing.assert_equal(String(z.digamma(3, up).imag), "1.00E-1000000000")
    # Next to there they do not.
    z = BigComplex("1.5E+2000000000+1.4999E+1000000000j")
    testing.assert_equal(String(z.digamma(5, up).imag), "9.9994E-1000000001")


def test_far_to_the_right_next_to_a_boundary() raises:
    """The imaginary part is `b / a + b / (2 a^2) + ...`, here just below or
    just above `1.5E-146`."""
    var a = BigDecimal("1E+146")
    var b = BigDecimal("1.5").subtract(BigDecimal("7.5E-147"))
    var hair = BigDecimal("1.25E-292")
    var z = BigComplex(a, b.add(hair)).digamma(1)
    _check(z, "3E+2", "2E-146", "above")
    z = BigComplex(a, b).digamma(1)
    _check(z, "3E+2", "1E-146", "below")


def test_every_precision() raises:
    """No precision runs out of terms or of bits."""
    for text in [
        "1.3+2.7j",
        "-3.5+4j",
        "300+1j",
        "2+30j",
        "0.3+1E-32j",
        "0.0001+1E-30j",
        "-7.5+1E-60j",
        "1E+40+3E+10j",
        "-100000+1j",
    ]:
        var z = BigComplex(text)
        var wide = z.digamma(460)
        for precision in range(1, 400, 9):
            var some = z.digamma(precision)
            testing.assert_true(
                some.real == wide.real.add(BigDecimal(), precision)
                and some.imag == wide.imag.add(BigDecimal(), precision),
                text + " to " + String(precision),
            )


def test_small_terms_that_decide() raises:
    """Terms that are far below the leading one and still count."""
    # The factor of `w` next to a pole past the hundredth.
    _check(
        BigComplex("-99.99999999999999999997+1E-20j").digamma(45),
        "-29999999999999999995.3898381472619125997029969",
        "10000000000000000000.0000000000000000000327992",
        "-100",
    )
    # The square of the imaginary part, next to the zero on the real axis.
    _check(
        BigComplex("1.4616321449683623412626595423257213284682+1E-20j").digamma(
            5
        ),
        "4.7950E-41",
        "9.6767E-21",
        "the zero",
    )
    # `1/(2z)` for a large `z`.
    _check(
        BigComplex("1E+43+1E+43j").digamma(50),
        "99.357732589023937067482248612156749210885114053217",
        "0.78539816339744830961566084581987572104929237484378",
        "1E+43",
    )
    # Next to zero, `-d / b^2` and the constant agree to forty digits.
    var z = BigComplex(
        "-5.7721566490153286060651209008240243104216E-2000000001+1E-1000000000j"
    )
    testing.assert_equal(String(z.digamma(5).real), "6.6406E-43")


def test_a_tiny_imaginary_part_with_large_digits() raises:
    """The slope is about 1.01 and `b` about 9.9, so the rounding of one counts
    almost ten times in the product."""
    var down = RoundingMode.ROUND_DOWN
    var z = BigComplex(
        "1.416321+9.8894251656976328698341409633415200784455E-60j"
    )
    testing.assert_equal(String(z.digamma(5, down).imag), "9.9829E-60")
    z = BigComplex("1.400116+9.6084644485353203968089886853652392945320E-60j")
    testing.assert_equal(String(z.digamma(5, down).imag), "9.8509E-60")


def test_poles_and_bad_precisions_raise() raises:
    """Zero and the negative integers raise, and so does a precision below
    one."""
    for text in ["0", "-0-0j", "-1", "-7-0j", "-1E+30"]:
        with testing.assert_raises(contains="negative integer"):
            _ = BigComplex(text).digamma()
    for precision in [0, -6]:
        with testing.assert_raises(contains="at least 1"):
            _ = BigComplex("1+1j").digamma(precision)


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
