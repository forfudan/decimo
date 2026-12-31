"""
Test the error functions of `BigComplex`.

The expected values come from CPython's `decimal`: the power series at 700
digits, whatever the argument, and one rounding of each part. The code under
test uses another series for a large argument.
"""

from std import testing
from std.python import Python, PythonObject

from decimo.bigcomplex.bigcomplex import BigComplex
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.rounding_mode import RoundingMode


comptime _REFERENCE = """
import decimal, random
from decimal import Context, Decimal

WIDE = 700
BIG = dict(Emin=-10**15, Emax=10**15)
decimal.setcontext(Context(prec=WIDE, **BIG))

def rounded(x, prec, mode):
    return str(Context(prec=prec, rounding=mode, **BIG).plus(x))

def arctan_of_one_over(n):
    total, power, k = Decimal(0), Decimal(1) / n, 1
    while power > Decimal(10) ** -WIDE:
        total += power / k if k % 4 == 1 else -power / k
        power, k = power / (n * n), k + 2
    return total

PI = 16 * arctan_of_one_over(5) - 4 * arctan_of_one_over(239)
FACTOR = 2 / PI.sqrt()

def erf(a, b):
    # Next to an axis one part of the sum can be far smaller than the other,
    # but no smaller than the part of `z` that makes it so.
    small = min(abs(a), abs(b)) * Decimal(10) ** -300
    u, v = b * b - a * a, -2 * a * b
    x, y, n, re, im = a, b, 0, Decimal(0), Decimal(0)
    while n < a * a + b * b or abs(x) + abs(y) > small:
        re, im = re + x / (2 * n + 1), im + y / (2 * n + 1)
        n += 1
        x, y = (x * u - y * v) / n, (x * v + y * u) / n
    return re * FACTOR, im * FACTOR

MODES = [
    decimal.ROUND_DOWN, decimal.ROUND_HALF_UP, decimal.ROUND_HALF_DOWN,
    decimal.ROUND_HALF_EVEN, decimal.ROUND_UP, decimal.ROUND_CEILING,
    decimal.ROUND_FLOOR,
]

def cases(count):
    rng = random.Random("erf")
    out = []
    while len(out) < count:
        a = Decimal(rng.randint(1, 10**6)).scaleb(rng.choice([-7, -6, -6, -5]))
        b = Decimal(rng.randint(1, 10**6)).scaleb(rng.choice([-7, -6, -6, -5]))
        kind = rng.random()
        if kind < 0.2:
            a = a.scaleb(-rng.randint(1, 60))
        elif kind < 0.4:
            b = b.scaleb(-rng.randint(1, 60))
        elif kind < 0.5:
            a, b = a.scaleb(-rng.randint(1, 60)), b.scaleb(-rng.randint(1, 60))
        a = a if rng.random() < 0.5 else -a
        b = b if rng.random() < 0.5 else -b
        prec, mode = rng.choice([1, 2, 5, 16, 28, 50]), rng.randrange(7)
        re, im = erf(a, b)
        row = [rounded(x, prec, MODES[mode]) for x in (re, im, 1 - re, -im)]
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


def test_they_match_the_reference() raises:
    """Each part in every rounding mode, next to both axes too."""
    var namespace = Python.dict()
    Python.import_module("builtins").exec(_REFERENCE, namespace)
    var modes = _modes()
    for row in namespace["cases"](600):
        var z = BigComplex(
            BigDecimal(String(row[0])), BigDecimal(String(row[1]))
        )
        var precision = Int(py=row[2])
        var mode = modes[Int(py=row[3])]
        var label = String(z) + " to " + String(precision)
        _check(
            z.erf(precision, mode),
            String(row[4]),
            String(row[5]),
            "erf " + label,
        )
        _check(
            z.erfc(precision, mode),
            String(row[6]),
            String(row[7]),
            "erfc " + label,
        )


def test_known_values() raises:
    """A few values that mpmath gives too."""
    testing.assert_equal(
        String(BigComplex("1+2j").erf()),
        "(-0.5366435657785650339917955593-5.049143703447034669543036959j)",
    )
    testing.assert_equal(
        String(BigComplex("5+3j").erfc()),
        "(6.820892206573714958555207018E-9+8.387289311720404752136618352E-9j)",
    )
    testing.assert_equal(
        String(BigComplex("1+20j").erf()),
        "(4.213371392464069789145667505E+171-3.407248393563625866295540358E+171j)",
    )
    testing.assert_equal(
        String(BigComplex("-2+1j").erfc()),
        "(2.003606342725651750912911828+0.01125900602881502507640091563j)",
    )


def test_on_the_axes() raises:
    """A real argument gives what `BigDecimal` does, and a zero part keeps its
    sign, or for the imaginary part of `erfc` turns it."""
    for text in ["0.5", "-1.25", "7", "1E-50"]:
        var x = BigDecimal(text)
        for zero in ["0", "-0"]:
            var z = BigComplex(x, BigDecimal(String(zero)))
            _check(z.erf(), String(x.erf()), String(zero), text)
            _check(
                z.erfc(),
                String(x.erfc()),
                "-0" if zero == "0" else "0",
                text,
            )
    _check(BigComplex("0+0j").erf(), "0", "0", "zero")
    _check(BigComplex("-0-0j").erf(), "-0", "-0", "minus zero")
    _check(BigComplex("0+0j").erfc(), "1", "-0", "erfc of zero")
    _check(BigComplex("0+3j").erf(10), "0", "1629.994623", "3j")
    _check(BigComplex("-0-3j").erf(10), "-0", "-1629.994623", "-3j")
    _check(BigComplex("0+3j").erfc(10), "1", "-1629.994623", "erfc of 3j")


def test_the_real_part_beside_a_whole_number() raises:
    """No width shows on which side of 1 or 2 it is, and the side changes."""
    var down = RoundingMode.ROUND_DOWN
    var up = RoundingMode.ROUND_UP
    # The real part of `erfc` is above zero for the first and below it for the
    # second.
    var z = BigComplex("2E+9+1E-1000000000j")
    testing.assert_true(z.erf(5, down).real == BigDecimal("0.99999"))
    testing.assert_true(z.erf(5, up).real == BigDecimal(1))
    testing.assert_true((-z).erfc(5, down).real == BigDecimal("1.9999"))
    testing.assert_true((-z).erfc(5, up).real == BigDecimal(2))
    z = BigComplex("2E+9+1j")
    testing.assert_true(z.erf(5, down).real == BigDecimal(1))
    testing.assert_true(z.erf(5, up).real == BigDecimal("1.0001"))
    testing.assert_true((-z).erfc(5, down).real == BigDecimal(2))
    testing.assert_true((-z).erfc(5, up).real == BigDecimal("2.0001"))
    # `erfc(z)` is about `e^(-z^2) / (1.77 z)`, small for a large `z` even where
    # the exponential is not.
    z = BigComplex("1E+5000+1E+5000j")
    var above = z.erfc(5).real.sign
    testing.assert_true(
        z.erf(5, down).real == BigDecimal("1" if above else "0.99999")
    )
    testing.assert_true(
        z.erf(5, up).real == BigDecimal("1.0001" if above else "1")
    )
    testing.assert_true(
        (-z).erfc(5, down).real == BigDecimal("2" if above else "1.9999")
    )
    # Here the exponential is large enough to matter again.
    var b = BigDecimal("4.7802E+35")
    z = BigComplex(b.subtract(BigDecimal("7.82E-35")), b)
    _check(z.erf(5), "1.0002", "-0.000012624", "close to the diagonal")
    # The real part of `erf` is `5.8E-3967`.
    z = BigComplex("1E-390869000+3E+4j")
    testing.assert_true(z.erfc(5, down).real == BigDecimal("0.99999"))
    testing.assert_true(z.erfc(28, up).real == BigDecimal(1))
    # `erfc(z)` next to zero is `1 - 1.13 z`.
    z = BigComplex("1E-1000000000+1E-1000000000j")
    testing.assert_true(z.erfc(5, down).real == BigDecimal("0.99999"))
    testing.assert_true(z.erfc(5, up).real == BigDecimal(1))
    testing.assert_true((-z).erfc(5, down).real == BigDecimal(1))
    testing.assert_true((-z).erfc(5, up).real == BigDecimal("1.0001"))


def test_a_part_close_to_zero() raises:
    """It has to be worked out again with more digits."""
    # Next to the first zero of `erf` off the axes.
    _check(
        BigComplex(
            "1.450616163243675591423609836874+1.880943000153315371941202458784j"
        ).erf(8),
        "-1.4445317E-30",
        "3.012646E-31",
        "erf",
    )
    # Next to the imaginary axis, where `1.13 a e^(b^2)` is close to 1.
    _check(
        BigComplex("1.09436E-7+4j").erfc(12),
        "-0.0973040459421",
        "-1296959.73072",
        "erfc",
    )


def test_at_the_ends_of_the_exponent_range() raises:
    """The squares on the way are out of range there."""
    var z = BigComplex("1E-2000000000000000000-1E-2000000000000000000j")
    _check(
        z.erf(5),
        "1.1284E-2000000000000000000",
        "-1.1284E-2000000000000000000",
        "both small",
    )
    z = BigComplex("1E-2300000000000000000+2j")
    _check(z.erf(5), "6.1607E-2299999999999999999", "18.565", "2j")
    z = BigComplex("2+1E-2300000000000000000j")
    _check(z.erf(5), "0.99532", "2.0667E-2300000000000000002", "2")
    # The angle of `e^(-z^2)` is `2E+2000`.
    z = BigComplex("1E+1000+1E+1000j")
    _check(z.erfc(9), "3.87211561E-1001", "-9.60320260E-1002", "diagonal")
    for text in [
        "1E+10+1j",
        "1E+1000000000+1j",
        "2.33E+9+1j",
        "2E+1200000000000000000+1E+1200000000000000000j",
    ]:
        with testing.assert_raises(contains="too small"):
            _ = BigComplex(String(text)).erf()
    for text in ["1+1E+10j", "1E-1000000000+3E+20j"]:
        with testing.assert_raises(contains="too large"):
            _ = BigComplex(String(text)).erfc()
    for text in [
        "1E+1000000000+1E+1000000000j",
        "2E+2300000000000000000-2E+2300000000000000000j",
    ]:
        with testing.assert_raises(contains="angle"):
            _ = BigComplex(String(text)).erf()


def test_every_precision() raises:
    """The precision picks the series, and neither runs out of terms."""
    for text in [
        "1.3+2.7j",
        "9+0.1j",
        "0.1+9j",
        "12+11j",
        "7+1E-30j",
        "1E-30+7j",
        "0.001+0.002j",
    ]:
        var z = BigComplex(String(text))
        var wide = z.erfc(460)
        for precision in range(1, 400, 9):
            var some = z.erfc(precision)
            testing.assert_true(
                some.real == wide.real.add(BigDecimal(), precision)
                and some.imag == wide.imag.add(BigDecimal(), precision),
                String(text) + " to " + String(precision),
            )


def test_next_to_the_limit_between_the_series() raises:
    """The asymptotic series is just good enough here, and its terms grow again
    if it goes on for too long. Twice the precision takes the other series."""
    var texts = ["0.84+35.53j", "0.03+41.39j", "0.3+49.2j", "49.2+0.3j"]
    var precisions = [500, 694, 1000, 1000]
    for i in range(len(texts)):
        var z = BigComplex(String(texts[i]))
        var precision = precisions[i]
        var some = z.erf(precision)
        var wide = z.erf(2 * precision)
        testing.assert_true(
            some.real == wide.real.add(BigDecimal(), precision)
            and some.imag == wide.imag.add(BigDecimal(), precision),
            String(texts[i]) + " to " + String(precision),
        )


def test_bad_precisions_raise() raises:
    """A precision below one raises."""
    for precision in [0, -6]:
        with testing.assert_raises(contains="at least 1"):
            _ = BigComplex("1+1j").erf(precision)
        with testing.assert_raises(contains="at least 1"):
            _ = BigComplex("1+0j").erfc(precision)


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
