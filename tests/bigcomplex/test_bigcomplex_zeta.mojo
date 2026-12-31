"""
Test the zeta function of `BigComplex`.

The expected values come from CPython's `decimal`: Borwein's alternating series
at 320 digits, and one rounding of each part. The code under test uses the
Euler-Maclaurin formula and the reflection formula.
"""

from std import testing
from std.python import Python, PythonObject

from decimo.bigcomplex.bigcomplex import BigComplex
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.rounding_mode import RoundingMode


comptime _REFERENCE = """
import decimal, random
from decimal import Context, Decimal
from math import factorial

WIDE, N = 320, 360
BIG = dict(Emin=-10**15, Emax=10**15)
decimal.setcontext(Context(prec=WIDE, **BIG))

def rounded(x, prec, mode):
    return str(Context(prec=prec, rounding=mode, **BIG).plus(x))

def cos_sin(x):
    # The series at a small angle, and the angle doubled again.
    x /= 1024
    c, s, term, n = Decimal(0), Decimal(0), Decimal(1), 0
    while n < 4 or abs(term) > Decimal(10) ** -(WIDE + 5):
        if n % 2 == 0:
            c += term if n % 4 == 0 else -term
        else:
            s += term if n % 4 == 1 else -term
        n += 1
        term *= x / n
    for _ in range(10):
        c, s = c * c - s * s, 2 * c * s
    return c, s

def times(x, y):
    return x[0] * y[0] - x[1] * y[1], x[0] * y[1] + x[1] * y[0]

SMALLEST = [0] * (N + 1)
for k in range(2, N + 1):
    if SMALLEST[k] == 0:
        for m in range(k, N + 1, k):
            SMALLEST[m] = SMALLEST[m] or k
LOGS = {k: Decimal(k).ln() for k in range(2, N + 1) if SMALLEST[k] == k}

PARTIAL, running = [], 0
for i in range(N + 1):
    running += (
        N * factorial(N + i - 1) * 4 ** i
        // (factorial(N - i) * factorial(2 * i))
    )
    PARTIAL.append(running)

def zeta(a, b):
    powers = [None, (Decimal(1), Decimal(0))]
    for k in range(2, N + 1):
        p = SMALLEST[k]
        if p == k:
            size, (c, s) = (-a * LOGS[k]).exp(), cos_sin(b * LOGS[k])
            powers.append((size * c, -size * s))
        else:
            powers.append(times(powers[p], powers[k // p]))
    x, y = Decimal(0), Decimal(0)
    for k in range(N):
        factor = PARTIAL[N] - PARTIAL[k]
        factor = factor if k % 2 == 0 else -factor
        x += factor * powers[k + 1][0]
        y += factor * powers[k + 1][1]
    u = PARTIAL[N] * (1 - 2 * powers[2][0])
    v = PARTIAL[N] * (-2 * powers[2][1])
    norm = u * u + v * v
    return (x * u + y * v) / norm, (y * u - x * v) / norm

MODES = [
    decimal.ROUND_DOWN, decimal.ROUND_HALF_UP, decimal.ROUND_HALF_DOWN,
    decimal.ROUND_HALF_EVEN, decimal.ROUND_UP, decimal.ROUND_CEILING,
    decimal.ROUND_FLOOR,
]

def cases(count):
    rng = random.Random("zeta")
    out = []
    def some(low, high):
        return Decimal(rng.randint(1, 10**6)).scaleb(rng.randint(low, high) - 6)
    while len(out) < count:
        kind = rng.random()
        a = some(-1, 2) if kind < 0.3 else some(0, 1)
        a = a.min(Decimal(60)) if rng.random() < 0.6 else -a.min(Decimal(20))
        b = some(-1, 2).min(Decimal(30))
        if 0.3 <= kind < 0.5:
            b = b.scaleb(-rng.randint(1, 40))
        elif kind < 0.6:
            pass
        elif kind < 0.7:
            a, b = 1 + a.scaleb(-rng.randint(3, 40)), some(-40, -3)
        elif kind < 0.8:
            a, b = a.scaleb(-rng.randint(3, 40)), some(-20, -3)
        elif kind < 0.95:
            a, b = -2 * rng.randint(1, 5) + a.scaleb(-40), some(-25, -1)
        b = b if rng.random() < 0.5 else -b
        prec, mode = rng.choice([1, 2, 5, 16, 28, 50]), rng.randrange(7)
        out.append([str(a), str(b), prec, mode]
                   + [rounded(x, prec, MODES[mode]) for x in zeta(a, b)])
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


def _check_down_and_up(
    text: String, down: List[String], up: List[String]
) raises:
    """Asserts both parts to five digits, rounded toward zero and away."""
    var z = BigComplex(text)
    _check(z.zeta(5, RoundingMode.ROUND_DOWN), down[0], down[1], text)
    _check(z.zeta(5, RoundingMode.ROUND_UP), up[0], up[1], text)


def test_they_match_the_reference() raises:
    """Each part in every rounding mode, also next to the special points."""
    var namespace = Python.dict()
    Python.import_module("builtins").exec(_REFERENCE, namespace)
    var modes = _modes()
    for row in namespace["cases"](150):
        var z = BigComplex(
            BigDecimal(String(row[0])), BigDecimal(String(row[1]))
        )
        var precision = Int(py=row[2])
        _check(
            z.zeta(precision, modes[Int(py=row[3])]),
            String(row[4]),
            String(row[5]),
            String(z) + " to " + String(precision),
        )


def test_known_values() raises:
    """A few values that mpmath gives too."""
    testing.assert_equal(
        String(BigComplex("2+3j").zeta()),
        "(0.7980219851462757206222945007-0.1137443080529385002159133659j)",
    )
    testing.assert_equal(
        String(BigComplex("-20.3-50j").zeta()),
        "(177412201001315439.4868373222-9644170834832104552.042409905j)",
    )
    testing.assert_equal(
        String(BigComplex("0.5+10000j").zeta()),
        "(-0.3393738026388344575674710779-0.03709150597320603147434420681j)",
    )


def test_on_the_real_axis() raises:
    """The real part is what `BigDecimal` gives, and the sign of the zero
    imaginary part follows the slope."""
    var falling = ["3", "0.5", "0", "-1", "-2", "-2.7", "-6", "-4000000002"]
    var rising = ["-2.8", "-3", "-4", "-4.9", "-8", "-4000000000"]
    for text in falling:
        var x = BigDecimal(String(text))
        var value = String(x.zeta())
        _check(BigComplex(x, BigDecimal("0")).zeta(), value, "-0", text)
        _check(BigComplex(x, BigDecimal("-0")).zeta(), value, "0", text)
    for text in rising:
        var x = BigDecimal(String(text))
        var value = String(x.zeta())
        _check(BigComplex(x, BigDecimal("0")).zeta(), value, "0", text)
        _check(BigComplex(x, BigDecimal("-0")).zeta(), value, "-0", text)


def test_a_part_close_to_zero() raises:
    """It has to be worked out again with more digits."""
    # Next to the first zero on the critical line.
    _check(
        BigComplex(
            "0.5+14.134725141734693790457251983562470270784257115699j"
        ).zeta(28),
        "3.032396658915706625376693879E-50",
        "-1.904786662758654310804633649E-49",
        "the first zero",
    )
    # Next to a zero of the slope on the real axis.
    var a = BigDecimal("-2.717262829204574101570580661676528412424751853917")
    var b = BigDecimal("1E-20")
    var some = BigComplex(a, b).zeta(20)
    var wide = BigComplex(a, b).zeta(60)
    testing.assert_true(some.imag == wide.imag.add(BigDecimal(), 20))


def test_beside_the_points_where_no_width_is_enough() raises:
    """The side of a short number decides the rounding there."""
    # The pole, where the value is `1/(z - 1) + 0.577... + 0.0728... (z - 1)`.
    _check_down_and_up(
        "1+1E-1000000000j",
        ["0.57721", "-9.9999E+999999999"],
        ["0.57722", "-1.0000E+1000000000"],
    )
    # Zero, where the real part is `-1/2 - 0.918... a + 1.003... b^2`.
    _check_down_and_up(
        "1E-1000000000+1E-1000000000j",
        ["-0.5", "-9.1893E-1000000001"],
        ["-0.50001", "-9.1894E-1000000001"],
    )
    _check_down_and_up(
        "0+1E-1000000000j",
        ["-0.49999", "-9.1893E-1000000001"],
        ["-0.5", "-9.1894E-1000000001"],
    )
    _check_down_and_up(
        "1.0916E-2000000000+1E-1000000000j",
        ["-0.49999", "-9.1893E-1000000001"],
        ["-0.5", "-9.1894E-1000000001"],
    )
    _check_down_and_up(
        "1.0917E-2000000000+1E-1000000000j",
        ["-0.5", "-9.1893E-1000000001"],
        ["-0.50001", "-9.1894E-1000000001"],
    )
    # A large real part, where the value is `1 + 1/2^z`.
    _check_down_and_up(
        "300+4j",
        ["0.99999", "-1.7706E-91"],
        ["1", "-1.7707E-91"],
    )
    # A negative even integer, where the real part goes by the square of `b`.
    _check_down_and_up(
        "-2+1E-1000000000j",
        ["3.2881E-2000000002", "-3.0448E-1000000002"],
        ["3.2882E-2000000002", "-3.0449E-1000000002"],
    )
    # `ln gamma(1 - z)` is zero at minus one.
    _check_down_and_up(
        "-1+1E-1000000000j",
        ["-0.083333", "-1.6542E-1000000001"],
        ["-0.083334", "-1.6543E-1000000001"],
    )


def test_what_cancels_next_to_a_negative_even_integer() raises:
    """There `zeta(a)` and the term with the square of `b` almost cancel."""
    var down = RoundingMode.ROUND_DOWN
    var z = BigComplex(
        "-1.99999999999999999999999999999999999999710344645+5.179E-20j"
    )
    testing.assert_equal(String(z.zeta(5, down).real), "-1.0347E-50")
    z = BigComplex(
        "-1.999999999999999999999999999999999999999072270478267030+2.931E-20j"
    )
    testing.assert_equal(String(z.zeta(5, down).real), "-1.0666E-56")


def test_a_tiny_imaginary_part_with_large_digits() raises:
    """The slope is about 1.004 and `b` about 9.86, so the rounding of one
    counts almost ten times in the product."""
    var down = RoundingMode.ROUND_DOWN
    var z = BigComplex("0.040043+9.857686321443484914797118368580E-60j")
    testing.assert_equal(String(z.zeta(5, down).imag), "-9.9007E-60")
    z = BigComplex("0.040056+9.857397018196432809683374369316E-60j")
    testing.assert_equal(String(z.zeta(5, down).imag), "-9.9006E-60")


def test_arguments_that_take_a_special_path() raises:
    """Each goes through a check that hardly any other argument needs. The
    values are Arb's."""
    var down = RoundingMode.ROUND_DOWN
    var even = RoundingMode.ROUND_HALF_EVEN
    _check(
        BigComplex(
            "-2.717262829204574101570580661676528412424751853917+1E-100j"
        ).zeta(5, down),
        "0.0091598",
        "-1.1925E-150",
        "the slope is almost zero",
    )
    _check(
        BigComplex("300+1E-30j").zeta(5, down),
        "1.0000",
        "-3.4027E-121",
        "just above one",
    )
    _check(
        BigComplex("110+2.3j").zeta(28, even),
        "1.000000000000000000000000000",
        "-7.701603138031071349705603712E-34",
        "only the first term counts",
    )
    _check(
        BigComplex("40+1E+100j").zeta(28, down),
        "0.9999999999991477299087212992",
        "-3.175157182196146153720145188E-13",
        "an angle with many digits",
    )
    _check(
        BigComplex(
            "-1.9999999999999999997103446450339835669015+5.179E-10j"
        ).zeta(5, down),
        "2.9381E-39",
        "-1.5769E-11",
        "the next terms matter",
    )


def test_at_the_ends_of_the_exponent_range() raises:
    """Squares on the way are out of range there."""
    _check(
        BigComplex("100+1E-1400000000000000000j").zeta(5),
        "1",
        "-5.4680E-1400000000000000031",
        "a tiny angle",
    )
    _check(
        BigComplex("1+1E-2300000000000000000j").zeta(5),
        "0.57722",
        "-1E+2300000000000000000",
        "the pole",
    )
    with testing.assert_raises(contains="too small"):
        _ = BigComplex("-2+1E-2000000000000000000j").zeta()
    with testing.assert_raises(contains="too small"):
        _ = BigComplex("1E+19+1j").zeta()
    with testing.assert_raises(contains="too large"):
        _ = BigComplex("-5E+17+1j").zeta()
    with testing.assert_raises(contains="angle"):
        _ = BigComplex("2+1E+1000000000j").zeta()
    for text in ["40+1E+40000j", "-3+1E+17000j", "-0.6+1E+5000000j"]:
        with testing.assert_raises(contains="angle"):
            _ = BigComplex(String(text)).zeta()
    with testing.assert_raises(contains="too many terms"):
        _ = BigComplex("0.5+1E+7j").zeta()
    # mpmath gives this one from the reflection formula with 20100 digits.
    _check(
        BigComplex("-200000+1E+20000j").zeta(5),
        "6.0786E+3999850362",
        "4.1949E+3999850363",
        "a large angle on the left",
    )
    # A large real part needs only a few terms.
    _check(BigComplex("40+1E+12j").zeta(5), "1", "-8.0829E-13", "a large angle")


def test_every_precision() raises:
    """The precision picks the number of terms, and there are always enough."""
    for text in [
        "0.5+30j",
        "-0.5+0.001j",
        "-7.3+2j",
        "1.001+0.2j",
        "14+3j",
        "60+80j",
        "-2+1E-30j",
    ]:
        var z = BigComplex(String(text))
        var wide = z.zeta(520)
        for precision in range(1, 500, 13):
            var some = z.zeta(precision)
            testing.assert_true(
                some.real == wide.real.add(BigDecimal(), precision)
                and some.imag == wide.imag.add(BigDecimal(), precision),
                String(text) + " to " + String(precision),
            )


def test_bad_arguments_raise() raises:
    """One is a pole, and a precision below one raises."""
    for text in ["1+0j", "1.00-0j"]:
        with testing.assert_raises(contains="not defined for one"):
            _ = BigComplex(String(text)).zeta()
    for precision in [0, -6]:
        with testing.assert_raises(contains="at least 1"):
            _ = BigComplex("2+1j").zeta(precision)
        with testing.assert_raises(contains="at least 1"):
            _ = BigComplex("2+0j").zeta(precision)


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
