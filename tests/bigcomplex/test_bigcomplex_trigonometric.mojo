"""
Test the circular and hyperbolic functions of `BigComplex`.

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
decimal.setcontext(Context(prec=WIDE, Emin=-10**15, Emax=10**15))

def rounded(x, prec, mode):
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

def cosh_sinh(x):
    # The cancellation costs at most the 40 digits `x` is below one.
    return (x.exp() + (-x).exp()) / 2, (x.exp() - (-x).exp()) / 2

def parts(name, a, b, prec, mode):
    a, b = Decimal(a), Decimal(b)
    hyperbolic = name.endswith("h")
    h, t = (a, b) if hyperbolic else (b, a)
    (ch, sh), (c, s) = cosh_sinh(h), cos_sin(t)
    if name in ("tan", "tanh"):
        d = c * c + sh * sh
        x, y = sh * ch / d, s * c / d
        re, im = (x, y) if hyperbolic else (y, x)
    elif name == "sin":
        re, im = s * ch, c * sh
    elif name == "cos":
        re, im = c * ch, -s * sh
    elif name == "sinh":
        re, im = sh * c, ch * s
    else:
        re, im = ch * c, sh * s
    return [rounded(re, prec, mode), rounded(im, prec, mode)]

MODES = [
    decimal.ROUND_DOWN, decimal.ROUND_HALF_UP, decimal.ROUND_HALF_DOWN,
    decimal.ROUND_HALF_EVEN, decimal.ROUND_UP, decimal.ROUND_CEILING,
    decimal.ROUND_FLOOR,
]

PI = Decimal(
    "3.14159265358979323846264338327950288419716939937510582097494459230781640"
    "6286208998628034825342117068"
)

def number(rng, low, high):
    digits = rng.choice([1, 2, 5, 28, 40])
    n = rng.randrange(1, 10 ** digits)
    shift = rng.randint(low, high) - len(str(n))
    return ("-" if rng.random() < 0.5 else "") + str(n) + "E" + str(shift)

def cases(name, count):
    rng = random.Random(name)
    out = []
    for _ in range(count):
        # `h` goes to the hyperbolic functions and `t` to the circular ones.
        h, t = number(rng, -12, 2), number(rng, -12, 3)
        kind = rng.random()
        if kind < 0.25:
            # Next to a zero of the sine or the cosine.
            short = Context(prec=rng.choice([3, 10, 40, 90]))
            t = str(short.multiply(PI, Decimal(rng.randint(-9, 9) or 1) / 2))
            h = number(rng, -40, 1)
        elif kind < 0.5:
            # Close to zero, where a part is close to `1`, `h`, `t` or `ht`,
            # and often the two squares cancel or nearly so.
            t = number(rng, -40, -1)
            ratio = Decimal(rng.choice([1, 3, 3])).sqrt()
            short = Context(prec=rng.choice([2, 20, 60]))
            if rng.random() < 0.7:
                h = str(short.multiply(Decimal(t), ratio))
        elif kind < 0.65:
            # Far out, where a part of a tangent is close to one.
            h = str(rng.randint(20, 400) * rng.choice([1, -1]))
        a, b = (h, t) if name.endswith("h") else (t, h)
        mode = rng.randrange(7)
        prec = rng.choice([1, 2, 5, 16, 28, 50])
        out.append([a, b, prec, mode] + parts(name, a, b, prec, MODES[mode]))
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


def _call(
    name: String, z: BigComplex, precision: Int, mode: RoundingMode
) raises -> BigComplex:
    """Calls one of the six functions by name."""
    if name == "sin":
        return z.sin(precision, mode)
    if name == "cos":
        return z.cos(precision, mode)
    if name == "tan":
        return z.tan(precision, mode)
    if name == "sinh":
        return z.sinh(precision, mode)
    if name == "cosh":
        return z.cosh(precision, mode)
    if name == "tanh":
        return z.tanh(precision, mode)
    raise Error("no function " + name)


def _names() -> List[String]:
    """The names of the six functions."""
    return ["sin", "cos", "tan", "sinh", "cosh", "tanh"]


def test_every_function_matches_the_reference() raises:
    """Each part in every rounding mode, also where it is nearly exact."""
    var namespace = Python.dict()
    Python.import_module("builtins").exec(_REFERENCE, namespace)
    var modes = _modes()
    for name in _names():
        for row in namespace["cases"](name, 400):
            var z = BigComplex(
                BigDecimal(String(row[0])), BigDecimal(String(row[1]))
            )
            var precision = Int(py=row[2])
            var mode = modes[Int(py=row[3])]
            var value = _call(name, z, precision, mode)
            var label = name + String(z) + " to " + String(precision)
            testing.assert_equal(
                value.real, BigDecimal(String(row[4])), label + ", real part"
            )
            testing.assert_equal(
                value.imag,
                BigDecimal(String(row[5])),
                label + ", imaginary part",
            )


def test_the_axes_match_cmath() raises:
    """A zero part stays zero where it should, with the sign `cmath` gives."""
    var cmath = Python.import_module("cmath")
    var builtins = Python.import_module("builtins")
    for text in [
        "0+0j",
        "0-0j",
        "-0-0j",
        "2+0j",
        "2-0j",
        "-2+0j",
        "-2-0j",
        "5+0j",
        "2j",
        "-0+2j",
        "0-2j",
        "-0-2j",
        "5j",
    ]:
        var z = BigComplex(text)
        for name in _names():
            var value = _call(name, z, 28, RoundingMode.ROUND_HALF_EVEN)
            var want = builtins.getattr(cmath, name)(builtins.complex(text))
            var parts: List[BigDecimal] = [value.real.copy(), value.imag.copy()]
            var wants: List[PythonObject] = [want.real, want.imag]
            for i in range(2):
                var expected = BigDecimal(String(wants[i]))
                var label = name + "(" + text + ")"
                testing.assert_equal(parts[i].sign, expected.sign, label)
                testing.assert_equal(
                    parts[i].is_zero(), expected.is_zero(), label
                )
                testing.assert_true(
                    abs(parts[i] - expected) < BigDecimal("1E-14"), label
                )


def _check(
    name: String, z: String, mode: RoundingMode, real: String, imag: String
) raises:
    """Asserts both parts at 10 digits."""
    var value = _call(name, BigComplex(z), 10, mode)
    testing.assert_equal(value.real, BigDecimal(real), name + " " + z)
    testing.assert_equal(value.imag, BigDecimal(imag), name + " " + z)


def test_parts_no_width_can_settle() raises:
    """Parts a hair away from a short number are answered from their side."""
    var down = RoundingMode.ROUND_DOWN
    var up = RoundingMode.ROUND_UP
    # Equal squares: the terms of fourth order pull both down.
    var tiny = "1E-1000000000+1E-1000000000j"
    _check("cosh", tiny, down, "0.9999999999", "9.999999999E-2000000001")
    _check("cosh", tiny, up, "1", "1E-2000000000")
    _check("sinh", tiny, down, "9.999999999E-1000000001", "1E-1000000000")
    _check("sinh", tiny, up, "1E-1000000000", "1.000000001E-1000000000")
    _check("sin", tiny, down, "1E-1000000000", "9.999999999E-1000000001")
    _check("cos", tiny, up, "1", "-1E-2000000000")
    _check("tan", tiny, down, "9.999999999E-1000000001", "1E-1000000000")
    _check("tanh", tiny, up, "1.000000001E-1000000000", "1E-1000000000")
    # The larger part decides.
    var real = "1E-1000000000+1E-2000000000j"
    _check("cosh", real, up, "1.000000001", "1.000000001E-3000000000")
    _check("cos", real, down, "0.9999999999", "-9.999999999E-3000000001")
    # A part too small to square.
    var least = "1E-1500000000000000000+1E-1500000000000000000j"
    _check(
        "sinh",
        least,
        down,
        "9.999999999E-1500000000000000001",
        "1E-1500000000000000000",
    )
    _check(
        "tan",
        least,
        down,
        "9.999999999E-1500000000000000001",
        "1E-1500000000000000000",
    )


def test_tangent_far_from_the_axis() raises:
    """One part is a hair below one, or above it when `cos(2t)` is negative."""
    var down = RoundingMode.ROUND_DOWN
    var up = RoundingMode.ROUND_UP
    _check(
        "tan", "0.5+1000000000j", down, "2.627637709E-868588964", "0.9999999999"
    )
    _check("tan", "2+1000000000j", down, "-2.363245805E-868588964", "1")
    _check(
        "tan", "2-1000000000j", up, "-2.363245806E-868588964", "-1.000000001"
    )
    _check("tanh", "-1000000000+0.5j", up, "-1", "2.627637710E-868588964")


def test_the_side_is_not_guessed() raises:
    """Two terms that nearly cancel are not decided by the larger one alone."""
    var down = RoundingMode.ROUND_DOWN
    var up = RoundingMode.ROUND_UP
    # `cos(2t)` is negative, but smaller than `e^(-60)`.
    var value = BigComplex("0.78539816339744830961566084581988+30j")
    testing.assert_equal(value.tan(10, down).imag, BigDecimal("0.9999999999"))
    testing.assert_equal(value.tan(10, up).imag, BigDecimal("1"))
    # `h` is above `t`, but by less than the terms of fourth order take off.
    value = BigComplex("1.000000000000000000001E-10+1E-10j")
    testing.assert_equal(value.cosh(10, down).real, BigDecimal("0.9999999999"))
    testing.assert_equal(value.cosh(10, up).real, BigDecimal("1"))
    # The real part is `h (1 + h^2 / 6 - t^2 / 2)`, below `h` by more than the
    # last digit `h` has.
    value = BigComplex("1.0000000000000000001E-9+1E-9j")
    testing.assert_equal(value.sinh(1, down).real, BigDecimal("9E-10"))


def test_parts_close_to_a_boundary() raises:
    """A part this close needs the error bound of the first width."""
    var up = RoundingMode.ROUND_UP
    testing.assert_equal(
        BigComplex("-3-0.92492j").cosh(1, up).imag, BigDecimal("9")
    )
    testing.assert_equal(
        BigComplex("0.000053116+0.000092j").sinh(2, up).imag,
        BigDecimal("0.000092"),
    )
    testing.assert_equal(
        BigComplex("-0.06-0.059964j").cosh(2, RoundingMode.ROUND_CEILING).real,
        BigDecimal("1.1"),
    )


def test_the_ends_of_the_range() raises:
    """Only the rounded part has to fit, and it always has to."""
    var down = RoundingMode.ROUND_DOWN
    var value = BigComplex("1E-2305843009213693950+1j")
    testing.assert_equal(
        value.sinh(1).real, BigDecimal("5E-2305843009213693951")
    )
    testing.assert_equal(
        BigComplex("1+2654699869899991812j").tan(1, down).real,
        BigDecimal("5E-2305843009213693951"),
    )
    value = BigComplex("1E-2305843009213693951+1E-2305843009213693951j")
    for name in _names():
        with testing.assert_raises(contains="too small"):
            _ = _call(name, value, 10, down)
    with testing.assert_raises(contains="too small"):
        _ = BigComplex("1+2654699869899991811j").tan()
    # The largest exponent, with and without a second part. Eleven digits
    # reach it, and ten keep a zero to reach it.
    for text in ["5309399739799983650+1j", "5309399739799983650"]:
        value = BigComplex(text)
        var part = value.cosh(11).real.copy()
        testing.assert_equal(part.scale, -2305843009213693951, text)
        testing.assert_equal(
            value.cosh(10).real, part.round_to_precision(10), text
        )
    for text in ["5309399739799983850+1j", "5309399739799983850"]:
        value = BigComplex(text)
        with testing.assert_raises(contains="too large"):
            _ = value.cosh(10)
        with testing.assert_raises(contains="too large"):
            _ = value.sinh(10)
    # The product of the two arguments is out of range, the answer is not.
    value = BigComplex("2615030824E-13-3E-2305843009213693940j")
    testing.assert_equal(
        value.cos(3).imag, BigDecimal("7.85E-2305843009213693944")
    )
    # On the axes.
    for text in ["1E-2305843009213693951", "1E-2305843009213693951j"]:
        value = BigComplex(text)
        for name in ["sin", "tan", "sinh", "tanh"]:
            with testing.assert_raises(contains="too small"):
                _ = _call(name, value, 10, down)


def test_errors() raises:
    """A precision below one raises, and so does a part out of range."""
    var z = BigComplex("1+1j")
    for name in _names():
        with testing.assert_raises(contains="precision must be at least 1"):
            _ = _call(name, z, 0, RoundingMode.ROUND_HALF_EVEN)
    with testing.assert_raises(contains="too large"):
        _ = BigComplex("1+1E+19j").sin()
    with testing.assert_raises(contains="too small"):
        _ = BigComplex("1+1E+19j").tan()
    with testing.assert_raises(contains="too small"):
        _ = BigComplex("1-1E+19j").tan()
    with testing.assert_raises(contains="too small"):
        _ = BigComplex("1E-1500000000000000000+1E-1500000000000000000j").cosh()


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
