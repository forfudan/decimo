"""
Test the square root, exponential, logarithm and power of `BigComplex`.

The expected values come from CPython's `decimal`, worked out at a few hundred
digits and rounded once, each part on its own. `decimal` has no sine or
cosine, so the reference sums their series.
"""

from std import testing
from std.python import Python, PythonObject

from decimo.bigcomplex.bigcomplex import BigComplex
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.rounding_mode import RoundingMode


comptime _REFERENCE = """
import decimal, random
from decimal import Context, Decimal

WIDE = 420
WORK = Context(prec=WIDE, Emin=-10**15, Emax=10**15)
decimal.setcontext(WORK)

def rounded(x, prec, mode, exact=False):
    if exact:
        # A root that is short is exact, and its last digits are only noise.
        short = Context(prec=prec + 3, Emin=-10**15, Emax=10**15).plus(x)
        if abs(short - x) <= abs(x) * Decimal(10) ** (30 - WIDE):
            x = short
    c = Context(prec=prec, rounding=mode, Emin=-10**15, Emax=10**15)
    return str(c.plus(x))

def cos_sin(x):
    # Halve the angle until it is small, sum both series, double it back.
    n = 0
    while abs(x) > Decimal('0.001'):
        x, n = x / 2, n + 1
    # `c` is `1 - cos`, which keeps its digits near zero.
    c, s, term, k = Decimal(0), Decimal(0), Decimal(1), 0
    while abs(term) > abs(x) * Decimal(10) ** -WIDE:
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
    # Halve the angle until it is small, then sum the series.
    n = 0
    while abs(x) > Decimal('0.001'):
        x, n = x / (1 + (1 + x * x).sqrt()), n + 1
    total, power, k = Decimal(0), x, 1
    while abs(power) > abs(x) * Decimal(10) ** -WIDE:
        total += power / k if k % 4 == 1 else -power / k
        power, k = power * x * x, k + 2
    return total * 2 ** n

PI = 4 * atan(Decimal(1))

def angle(y, x):
    if abs(y) > abs(x):
        # The angle from the nearer axis keeps its digits.
        return (PI / 2).copy_sign(y) - atan(x / y)
    turn = PI.copy_sign(y) if x < 0 else 0
    return atan(y / x) + turn

def parts(name, a, b, prec, mode):
    a, b = Decimal(str(a)), Decimal(str(b))
    prec, mode = int(prec), str(mode)
    if name == "sqrt":
        big = ((a * a + b * b).sqrt() + abs(a)) / 2
        big = big.sqrt()
        small = abs(b) / (2 * big) if big else big
        re, im = (small, big) if a < 0 else (big, small)
        im = -im if b.is_signed() else im
        return [rounded(re, prec, mode, True), rounded(im, prec, mode, True)]
    if name == "exp":
        c, s = cos_sin(b)
        return [rounded(a.exp() * c, prec, mode), rounded(a.exp() * s, prec, mode)]
    return [rounded((a * a + b * b).ln() / 2, prec, mode), rounded(angle(b, a), prec, mode)]

MODES = [
    decimal.ROUND_DOWN, decimal.ROUND_HALF_UP, decimal.ROUND_HALF_DOWN,
    decimal.ROUND_HALF_EVEN, decimal.ROUND_UP, decimal.ROUND_CEILING,
    decimal.ROUND_FLOOR,
]

def number(rng, reach):
    digits = rng.choice([1, 2, 5, 28, 40])
    n = rng.randrange(1, 10 ** digits)
    shift = rng.randint(-reach, 2) - len(str(n))
    return ("-" if rng.random() < 0.5 else "") + str(n) + "E" + str(shift)

def cases(name, count):
    rng = random.Random(name)
    out = []
    for _ in range(count):
        a, b = number(rng, 40), number(rng, 40)
        kind = rng.random()
        if name == "sqrt" and kind < 0.4:
            # The square of a short number, or of a point halfway between
            # two, so the root is exact; sometimes with a digit far below.
            x, y = rng.randint(1, 99999), rng.randint(1, 99999)
            tail = rng.choice(["", "", "." + "0" * 50 + "1"])
            a, b = str(x * x - y * y), str(2 * x * y) + tail
        elif name == "ln" and kind < 0.4:
            # Close to the unit circle, or on it.
            a, b = rng.choice([("0.6", "0.8"), ("-0.28", "0.96"), ("0.8", "-0.6")])
            b += rng.choice(["", "0" * rng.randint(1, 60) + str(rng.randint(1, 99))])
        elif name == "exp" and kind < 0.4:
            # `a` close to `b^2 / 2` or `b^2 / 6`, where the parts come
            # closest to `1` and `b`.
            n, q = rng.randint(1, 30), rng.choice([2, 6, 12])
            b = str(q) + "E-" + str(n)
            a = str(rng.choice([Decimal(q * q) / 2, Decimal(q * q) / 6]))
            a += rng.choice(["", ("" if "." in a else ".") + "0" * 20 + "3"])
            a += "E-" + str(2 * n)
        mode = rng.randrange(7)
        prec = rng.choice([1, 2, 5, 16, 28, 50])
        out.append([a, b, prec, mode] + parts(name, a, b, prec, MODES[mode]))
    return out

def times(x, y):
    return x[0] * y[0] - x[1] * y[1], x[0] * y[1] + x[1] * y[0]

def power(a, b, c, d, prec, mode):
    if d == 0 and c == int(c):
        # Repeated multiplication, exact at this width for the cases below.
        out = Decimal(1), Decimal(0)
        for _ in range(abs(int(c))):
            out = times(out, (a, b))
        if c < 0:
            size = out[0] * out[0] + out[1] * out[1]
            out = out[0] / size, -out[1] / size
    else:
        log, turn = (a * a + b * b).ln() / 2, angle(b, a)
        size = (c * log - d * turn).exp()
        out = tuple(size * x for x in cos_sin(c * turn + d * log))
    return [rounded(x, prec, mode, True) for x in out]

def power_cases(count):
    rng = random.Random("power")
    out = []
    for _ in range(count):
        a, b = Decimal(number(rng, 2)), Decimal(number(rng, 2))
        c, d = Decimal(number(rng, 1)), Decimal(number(rng, 1))
        kind = rng.random()
        if kind < 0.3:
            # A whole exponent, with short parts and long ones.
            c, d = Decimal(rng.randint(-9, 9) or 1), Decimal(0)
            if rng.random() < 0.5:
                a, b = Decimal(rng.randint(1, 30)), Decimal(rng.randint(-30, -1))
        elif kind < 0.5:
            # A perfect power to a fraction, sometimes with a digit far below.
            q = rng.choice([2, 4, 5, 8])
            root = Decimal(rng.randint(20, 99)) / 10, Decimal(rng.randint(1, 5)) / 10
            a, b = Decimal(1), Decimal(0)
            for _ in range(q):
                a, b = times((a, b), root)
            b += rng.choice([0, 0, Decimal("1E-60")])
            c, d = Decimal(rng.choice([1, 3, -1, 7])) / q, Decimal(0)
        elif kind < 0.6:
            # One part of the exponent far below the other.
            d = d.scaleb(-rng.randint(20, 90))
        prec, mode = rng.choice([1, 2, 5, 16, 28, 50]), rng.randrange(7)
        out.append([a, b, c, d, prec, mode] + power(a, b, c, d, prec, MODES[mode]))
    return out
"""


def _reference() raises -> PythonObject:
    """The Python module the expected values come from."""
    var namespace = Python.dict()
    Python.import_module("builtins").exec(_REFERENCE, namespace)
    return namespace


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


def _sweep(name: String, count: Int) raises:
    """Compares one function with the reference on `count` numbers."""
    var modes = _modes()
    for row in _reference()["cases"](name, count):
        var z = BigComplex(
            BigDecimal(String(row[0])), BigDecimal(String(row[1]))
        )
        var precision = Int(py=row[2])
        var mode = modes[Int(py=row[3])]
        var label = name + String(z) + " to " + String(precision)
        if name == "sqrt":
            _check(
                z.sqrt(precision, mode), String(row[4]), String(row[5]), label
            )
        elif name == "exp":
            _check(
                z.exp(precision, mode), String(row[4]), String(row[5]), label
            )
        else:
            _check(z.ln(precision, mode), String(row[4]), String(row[5]), label)


def test_sqrt_matches_the_reference() raises:
    """Each part in every rounding mode, exact and nearly exact roots too."""
    _sweep("sqrt", 600)


def test_exp_matches_the_reference() raises:
    """Each part in every rounding mode, down to parts next to `1` and `b`."""
    _sweep("exp", 600)


def test_ln_matches_the_reference() raises:
    """Each part in every rounding mode, close to the unit circle too."""
    _sweep("ln", 600)


def test_exact_roots_are_short() raises:
    """An exact root has no zeros at the end of its fraction. A rounded one
    keeps them."""
    testing.assert_equal(String(BigComplex("3+4j").sqrt()), "(2+1j)")
    testing.assert_equal(String(BigComplex("-3-4j").sqrt()), "(1-2j)")
    testing.assert_equal(String(BigComplex("2j").sqrt()), "(1+1j)")
    testing.assert_equal(String(BigComplex("0+0.02j").sqrt()), "(0.1+0.1j)")
    testing.assert_equal(String(BigComplex("20000j").sqrt()), "(100+100j)")
    testing.assert_equal(
        String(BigComplex("6+4.5j").sqrt()),
        "(2.598076211353315940291169512+0.8660254037844386467637231708j)",
    )
    # The real part is exactly 2.95, a tie at two digits.
    testing.assert_equal(
        String(BigComplex("7.7025+5.9j").sqrt(2).real),
        String(BigDecimal("8.7025").sqrt(2)),
    )


def test_the_sign_of_a_zero_part_matches_cmath() raises:
    """A zero imaginary part picks the side of the cut and keeps its sign."""
    var cmath = Python.import_module("cmath")
    var builtins = Python.import_module("builtins")
    for text in ["4+0j", "4-0j", "-4+0j", "-4-0j", "0+0j", "0-0j", "-0-0j"]:
        var z = BigComplex(text)
        var value = builtins.complex(text)
        var root = cmath.sqrt(value)
        _check(z.sqrt(), String(root.real), String(root.imag), "sqrt " + text)
        var power = cmath.exp(value)
        testing.assert_equal(
            z.exp().imag.sign,
            String(power.imag).startswith("-"),
            "exp " + text,
        )
        if not z.is_zero():
            var log = cmath.log(value)
            testing.assert_equal(
                z.ln().imag.sign, String(log.imag).startswith("-"), text
            )


def test_far_apart_parts() raises:
    """Parts a thousand million digits apart or below one are answered from
    the side they are on. No width would show the difference."""
    var down = RoundingMode.ROUND_DOWN
    var up = RoundingMode.ROUND_UP

    var root = BigComplex("4+1E-1000000000j")
    _check(root.sqrt(5, down), "2.0000", "2.4999E-1000000001", "sqrt down")
    _check(root.sqrt(5, up), "2.0001", "2.5000E-1000000001", "sqrt up")

    # Both parts tiny: `1 + a - b^2 / 2` and `b (1 + a - b^2 / 6)`.
    var tiny = BigComplex("1E-1000000000+1E-1000000000j")
    _check(tiny.exp(5, down), "1.0000", "1.0000E-1000000000", "exp down")
    _check(tiny.exp(5, up), "1.0001", "1.0001E-1000000000", "exp up")
    # Here `a` is `b^2 / 2`, so the next term, `-b^4 / 12`, decides.
    var even = BigComplex("5E-2000000001+1E-1000000000j")
    _check(even.exp(5, down), "0.99999", "1.0000E-1000000000", "exp b^2/2")
    # And here `a` is `b^2 / 6`, and `-b^4 / 180` decides.
    var sixth = BigComplex("6E-2000000000+6E-1000000000j")
    _check(sixth.exp(5, down), "0.99999", "5.9999E-1000000000", "exp b^2/6")

    var one = BigComplex("1+1E-1000000000j")
    testing.assert_equal(
        String(one.ln(5, down).real), "4.9999E-2000000001", "ln down"
    )
    testing.assert_equal(
        one.ln(5, up).real == BigDecimal("5.0000E-2000000001"), True, "ln up"
    )


def test_one_tiny_part() raises:
    """A tiny part next to an ordinary one leaves the other factor alone. It
    used to be added to one, digit by digit."""
    var one = BigDecimal(1)
    for exponent in ["-10000000000", "-900000000000000000"]:
        var tiny = BigDecimal("1E" + String(exponent))
        var z = BigComplex(tiny, one).exp()
        testing.assert_true(z.real == one.cos() and z.imag == one.sin(), "a")
        z = BigComplex(one, tiny).exp()
        testing.assert_true(
            z.real == one.exp() and z.imag == tiny.multiply(one.exp()), "b"
        )
        var log = BigComplex(BigDecimal(3), tiny).ln()
        testing.assert_true(log.real == BigDecimal(3).ln(), "ln")
        z = BigComplex(tiny, tiny).exp(5, RoundingMode.ROUND_UP)
        testing.assert_true(z.real == BigDecimal("1.0001"), "both")


def test_exp_where_two_terms_cancel() raises:
    """With `b` of `1E-20`, `a` is within `b^6` of `b^2 / 2 + b^4 / 12`. The
    third term, `b^6 / 45`, lies between the two values of `a`."""
    var threes = String()
    for _ in range(39):
        threes += "3"
    var zeros = String()
    for _ in range(39):
        zeros += "0"
    var b = BigDecimal("1E-20")
    var below = BigDecimal("5" + zeros + "08" + threes + "4E-122")
    var above = BigDecimal("5" + zeros + "08" + threes + "6E-122")
    var down = RoundingMode.ROUND_DOWN
    testing.assert_equal(
        String(BigComplex(below, b).exp(5, down).real), "0.99999"
    )
    testing.assert_equal(
        String(BigComplex(above, b).exp(5, down).real), "1.0000"
    )


def test_ln_close_to_one_with_a_far_smaller_part() raises:
    """The smaller part is too far down to change a digit."""
    var x = BigDecimal("1.00001")
    for mode in _modes():
        testing.assert_true(
            BigComplex(x, BigDecimal("1E-1500")).ln(28, mode).real
            == x.ln(28, mode)
        )


def test_ln_where_the_smaller_part_decides() raises:
    """The larger part alone gives a hair below 1.2345, and the smaller one
    lifts it above."""
    var x = BigDecimal("3.436659761170463183151833091068")
    var y = BigDecimal("0.000343")
    var down = RoundingMode.ROUND_DOWN
    testing.assert_equal(String(x.ln(5, down)), "1.2344")
    testing.assert_equal(String(BigComplex(x, y).ln(5, down).real), "1.2345")
    testing.assert_equal(String(BigComplex(y, x).ln(5, down).real), "1.2345")


def test_an_angle_close_to_three_quarters_of_a_turn() raises:
    """The real part is then `e^a` times the distance to `3π/2`."""
    var exact = BigDecimal.pi(precision=700).multiply(BigDecimal("1.5"))
    var b = exact.add(BigDecimal(), 300)
    var value = BigComplex(BigDecimal("0.001"), b).exp(20)
    var want = b.subtract(exact).multiply(BigDecimal("0.001").exp(60))
    testing.assert_true(value.real == want.add(BigDecimal(), 20))


def test_a_precision_below_one_raises() raises:
    """Zero and negative precisions raise."""
    var z = BigComplex("3+1E-1000000000j")
    for precision in [0, -6]:
        with testing.assert_raises(contains="at least 1"):
            _ = z.sqrt(precision)
        with testing.assert_raises(contains="at least 1"):
            _ = z.exp(precision)
        with testing.assert_raises(contains="at least 1"):
            _ = z.ln(precision)


def test_an_angle_close_to_pi() raises:
    """The real part is then a hair above `-1`, by the square of the distance.
    The deciding loop goes as wide as the digits of the angle need."""
    var angle = BigDecimal.pi(precision=1000)
    var z = BigComplex(BigDecimal("1E-3000"), angle)
    var value = z.exp(10, RoundingMode.ROUND_DOWN)
    testing.assert_equal(String(value.real), "-0.9999999999")
    testing.assert_true(value.imag.adjusted() < -990, "the imaginary part")


def test_ln_on_the_unit_circle() raises:
    """The real part is exactly zero where `a^2 + b^2` is one."""
    for text in ["0.6+0.8j", "-0.28-0.96j", "1j", "-1+0j"]:
        var real = BigComplex(text).ln().real.copy()
        testing.assert_true(real.is_zero() and not real.sign, text)


def test_ln_of_zero_raises() raises:
    """`ln(0)` raises, as `cmath.log(0)` does, for a zero of any sign."""
    for text in ["0", "-0-0j"]:
        with testing.assert_raises(contains="logarithm of zero"):
            _ = BigComplex(text).ln()


def test_exp_too_large_raises() raises:
    """An `e^a` beyond the exponent range raises."""
    with testing.assert_raises(contains="OverflowError"):
        _ = BigComplex("1E+20+1j").exp()
    # It was zero.
    with testing.assert_raises(contains="OverflowError"):
        _ = BigComplex("-1E+20+1j").exp()


def test_ln_with_a_huge_exponent() raises:
    """The digits do not grow with the exponent, which aborted the process."""
    var z = BigComplex("1E+1000000000000000000+1E+1000000000000000000j")
    testing.assert_equal(
        String(z.ln(40)),
        (
            "(2302585092994045684.364565044964336862310"
            "+0.7853981633974483096156608458198757210493j)"
        ),
    )


def test_power_matches_the_reference() raises:
    """Whole, fractional and complex exponents in every rounding mode."""
    var modes = _modes()
    for row in _reference()["power_cases"](600):
        var z = BigComplex(
            BigDecimal(String(row[0])), BigDecimal(String(row[1]))
        )
        var w = BigComplex(
            BigDecimal(String(row[2])), BigDecimal(String(row[3]))
        )
        var precision = Int(py=row[4])
        var mode = modes[Int(py=row[5])]
        _check(
            z.power(precision, mode, exponent=w),
            String(row[6]),
            String(row[7]),
            String(z) + "**" + String(w) + " to " + String(precision),
        )


def _check_power(z: String, w: String, want: String) raises:
    """Asserts the text of `z ** w`."""
    testing.assert_equal(
        String(BigComplex(z) ** BigComplex(w)), want, z + " ** " + w
    )


def test_exact_powers_are_short() raises:
    """An exact power has no zeros at the end, and an exact zero is one."""
    _check_power("1+2j", "2", "(-3+4j)")
    _check_power("3+4j", "1.5", "(2+11j)")
    _check_power("3+4j", "-1", "(0.12-0.16j)")
    _check_power("3+4j", "0", "(1+0j)")
    _check_power("1.10-2.0j", "1", "(1.10-2.0j)")
    # On the axes and the diagonals.
    _check_power("1+1j", "2", "2j")
    _check_power("1+1j", "-3", "(-0.25-0.25j)")
    _check_power("2j", "4", "(16+0j)")
    _check_power("-4", "0.25", "(1+1j)")
    _check_power("4", "0.5", "(2+0j)")
    _check_power("1j", "1E+1000000000", "(1+0j)")
    # On the unit circle, where `d ln(|z|)` is zero.
    _check_power("1j", "1j", "(0.2078795763507619085469556198+0j)")
    testing.assert_true(
        BigComplex("0.6+0.8j").power(exponent=BigComplex("2j")).imag == 0
    )
    testing.assert_true(
        BigComplex("-1").power(exponent=BigComplex("0.5+1j")).real == 0
    )

    # An exponent with ten decimal places, 1 / 1024.
    var z = BigComplex("1000+1j")
    for _ in range(10):
        z = z.multiply(z)
    var root = z.power(
        5, RoundingMode.ROUND_DOWN, exponent=BigComplex("0.0009765625")
    )
    testing.assert_equal(String(root), "(1000+1j)")
    # Both parts are long, and twice their product is short.
    var two = BigDecimal(2).power(200, exponent=100)
    var five = BigDecimal(5).power(200, exponent=100)
    z = BigComplex(two, five).power(5, RoundingMode.ROUND_UP, exponent=2)
    testing.assert_true(z.imag == BigDecimal("2E+100"))


def test_power_takes_the_side_of_the_cut_from_a_zero() raises:
    """The power of the conjugate is the conjugate, for a real exponent."""
    for base in ["4+0j", "-4+0j", "-8+0j", "3+4j", "1+1j", "2j"]:
        for text in ["1", "2", "3", "-1", "-2", "0.5", "1.5", "0.3", "0.25"]:
            var z = BigComplex(base)
            var w = BigComplex(text)
            var one = z**w
            var other = z.conjugate() ** w
            var label = String(base) + " ** " + String(text)
            testing.assert_true(one == other.conjugate(), label)
            if z.imag.is_zero() and one.imag.is_zero():
                testing.assert_true(one.imag.sign != other.imag.sign, label)
    _check_power("-4+0j", "0.5", "2j")
    _check_power("-4-0j", "0.5", "-2j")


def test_power_with_a_tiny_part() raises:
    """No width shows which side of a boundary these are on."""
    var cases: List[Tuple[String, String, String, String]] = [
        (
            "1+1E-1000000000j",
            "3",
            "(0.99999+2.9999E-1000000000j)",
            "(1.0000+3.0000E-1000000000j)",
        ),
        (
            "4+1E-1000000000j",
            "0.5",
            "(2.0000+2.4999E-1000000001j)",
            "(2.0001+2.5000E-1000000001j)",
        ),
        (
            "1+1E-1000000000j",
            "2j",
            "(0.99999+9.9999E-2000000001j)",
            "(1.0000+1.0000E-2000000000j)",
        ),
        # The exponent is far below the square of the other tiny part.
        (
            "-1+1E-1000000000j",
            "1E-3000000000",
            "(1.0000+3.1415E-3000000000j)",
            "(1.0001+3.1416E-3000000000j)",
        ),
        (
            "2+2E-1000j",
            "1E-3000",
            "(1.0000+9.9999E-4001j)",
            "(1.0001+1.0000E-4000j)",
        ),
        (
            "3+4j",
            "2+1E-1000000000j",
            "(-7.0000+23.999j)",
            "(-7.0001+24.000j)",
        ),
        (
            "2",
            "1E-1000000000-1E-1000000000j",
            "(1.0000-6.9314E-1000000001j)",
            "(1.0001-6.9315E-1000000001j)",
        ),
        (
            "1+1E-1000000000j",
            "1+1E-1000000000j",
            "(0.99999+9.9999E-1000000001j)",
            "(1.0000+1.0000E-1000000000j)",
        ),
    ]
    for row in cases:
        var z = BigComplex(row[0])
        var w = BigComplex(row[1])
        testing.assert_equal(
            String(z.power(5, RoundingMode.ROUND_DOWN, exponent=w)), row[2]
        )
        testing.assert_equal(
            String(z.power(5, RoundingMode.ROUND_UP, exponent=w)), row[3]
        )

    # The first term of the imaginary part, `t^2 - t^2`, is zero. The next is
    # `-t^4 / 6`.
    var z = BigComplex("1-1E-2000j").power(5, exponent=BigComplex("1E-2000+2j"))
    testing.assert_equal(String(z.imag), "-1.6667E-8001")


def test_power_with_a_huge_exponent() raises:
    """An angle too large to reduce raises; it aborted the process or ran on.
    A size that is small because two huge terms cancel is worked out."""
    var cases: List[Tuple[String, String]] = [
        ("0.6+0.8j", "1E+1000000000000000000"),
        ("2", "1E+1000000000j"),
        ("-1+1E-2000000000j", "1E+1000000000"),
    ]
    for row in cases:
        with testing.assert_raises(contains="too large to reduce"):
            _ = BigComplex(row[0]) ** BigComplex(row[1])
    var w = BigComplex("5761609135944727043355718660090561506187+1E+40j")
    testing.assert_equal(
        String(BigComplex("2+1j").power(5, exponent=w)), "(0.49930-1.1498j)"
    )
    _check_power(
        "1E-1200000000000000000+1E-1200000000000000000j",
        "1",
        "(1E-1200000000000000000+1E-1200000000000000000j)",
    )


def test_powers_of_zero() raises:
    """Zero has a power only where the real part of the exponent is positive."""
    var zero = BigComplex("-0-0j")
    _check(zero ** BigComplex("0.5-3j"), "0", "0", "0 ** (0.5-3j)")
    for text in ["0", "1j"]:
        with testing.assert_raises(contains="ValueError"):
            _ = zero ** BigComplex(text)
    with testing.assert_raises(contains="ZeroDivisionError"):
        _ = zero ** BigComplex("-1+1j")


def test_power_operators_and_limits() raises:
    """`**` takes an `Int` or a `BigDecimal` on either side."""
    var z = BigComplex("1+1j")
    testing.assert_equal(String(z**2), "2j")
    testing.assert_true(z ** BigDecimal("0.5") == z.sqrt())
    testing.assert_true(2**z == BigComplex(2).power(exponent=z))
    testing.assert_true(BigDecimal(2) ** z == 2**z)
    z **= 4
    testing.assert_equal(String(z), "(-4+0j)")
    with testing.assert_raises(contains="at least 1"):
        _ = z.power(0, exponent=2)
    for text in ["1E+1000000000", "-1E+1000000000", "1E+1000000000+1j"]:
        with testing.assert_raises(contains="OverflowError"):
            _ = BigComplex("1.3+0.7j") ** BigComplex(text)


def test_a_part_past_the_smallest_exponent_is_refused() raises:
    """Square roots and quotients returned it with a scale past the limit."""
    var least = BigDecimal("1E-2305843009213693950")
    var z = BigComplex(BigDecimal("0.8"), least)
    with testing.assert_raises(contains="too small"):
        _ = z.sqrt()
    # To one digit it fits, although the digits to spare do not.
    var root = z.sqrt(1)
    testing.assert_equal(String(root.real), "0.9")
    testing.assert_equal(String(root.imag), "6E-2305843009213693951")
    with testing.assert_raises(contains="too small"):
        _ = BigComplex(least, BigDecimal()) / BigComplex("3+4j")
    var ratio = BigComplex(least, BigDecimal()).true_divide(
        BigComplex(BigDecimal(1), BigDecimal(3)), 1
    )
    testing.assert_equal(String(ratio.real), "1E-2305843009213693951")
    testing.assert_equal(String(ratio.imag), "-3E-2305843009213693951")


def test_ln_of_extreme_values() raises:
    """The parts may be too large or too small to be squared."""
    var cases: List[Tuple[String, String]] = [
        (
            "1E+1200000000000000000+1E+1200000000000000000j",
            "2763102111592854821.16816333590+0.785398163397448309615660845820j",
        ),
        (
            "3E-2200000000000000000-4E-2200000000000000000j",
            "-5065687204586900503.23014328787-0.927295218001612232428512462922j",
        ),
        (
            "1E+1000000000000000001+3E+1000000000000000000j",
            "2302585092994045686.36366539580+0.291456794477867091995604621433j",
        ),
    ]
    for pair in cases:
        var got = BigComplex(pair[0]).ln(30)
        testing.assert_true(got == BigComplex(pair[1]), String(got))


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
