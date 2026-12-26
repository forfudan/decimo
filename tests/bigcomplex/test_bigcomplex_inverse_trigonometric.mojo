"""
Test the inverse circular and hyperbolic functions of `BigComplex`.

The expected values come from CPython's `decimal`, worked out at a few hundred
digits and rounded once, each part on its own. The reference uses the textbook
logarithms and angles, not the formulas of the library.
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

PI = Decimal(
    "3.14159265358979323846264338327950288419716939937510582097494459230781640"
    "6286208998628034825342117067982148086513282306647093844609550582231725359"
    "4081284811174502841027019385211055596446229489549303819644288109756659334"
    "4612847564823378678316527120190914564856692346034861045432664821339360726"
    "0249141273724587006606315588174881520920962829254091715364367892590360011"
    "3305305488204665213841469519415116094330572703657595919530921861173819326"
    "11793105118548074462379962749567351885752724891227938"
)

def rounded(x, prec, mode):
    c = Context(prec=prec, rounding=mode, Emin=-10**15, Emax=10**15)
    return str(c.plus(x))

def angle(y, x):
    # The angle of a point with `y >= 0`, in `[0, pi]`.
    if x < 0:
        return PI - angle(y, -x)
    if y > x:
        return PI / 2 - angle(x, y)
    t, n = y / x, 0
    while t > Decimal('0.001'):
        t, n = t / (1 + (1 + t * t).sqrt()), n + 1
    total, term, k = t, t, 1
    while term and abs(term) > t * Decimal(10) ** -WIDE:
        term *= -t * t
        k += 2
        total += term / k
    return total * 2 ** n

def arcsine(x, y):
    # `x` may be negative. The third value is the real part of the arccosine.
    r = ((x + 1) ** 2 + y * y).sqrt()
    s = ((x - 1) ** 2 + y * y).sqrt()
    a = (r + s) / 2
    b = x / a
    c = (1 - b * b).sqrt()
    return angle(abs(b), c), (a + (a * a - 1).sqrt()).ln(), angle(c, b)

def arctangent(x, y):
    top, bottom = (1 + x) ** 2 + y * y, (1 - x) ** 2 + y * y
    return (top / bottom).ln() / 4, angle(2 * y, 1 - x * x - y * y) / 2

def parts(name, a, b, prec, mode):
    a, b = Decimal(a), Decimal(b)
    x, y = abs(a), abs(b)
    if name == "arcsin":
        u, v, _ = arcsine(x, y)
        re, im = u.copy_sign(a), v.copy_sign(b)
    elif name == "arcsinh":
        u, v, _ = arcsine(y, x)
        re, im = v.copy_sign(a), u.copy_sign(b)
    elif name == "arccos":
        _, v, w = arcsine(a, y)
        re, im = w, -v.copy_sign(b)
    elif name == "arccosh":
        _, v, w = arcsine(a, y)
        re, im = v, w.copy_sign(b)
    elif name == "arctanh":
        u, v = arctangent(x, y)
        re, im = u.copy_sign(a), v.copy_sign(b)
    else:
        u, v = arctangent(y, x)
        re, im = v.copy_sign(a), u.copy_sign(b)
    return [rounded(re, prec, mode), rounded(im, prec, mode)]

MODES = [
    decimal.ROUND_DOWN, decimal.ROUND_HALF_UP, decimal.ROUND_HALF_DOWN,
    decimal.ROUND_HALF_EVEN, decimal.ROUND_UP, decimal.ROUND_CEILING,
    decimal.ROUND_FLOOR,
]

# With these, `1 - x^2`, `x^2 - 1` or `1 + x^2` is short or has a short root.
NICE = "0.6 0.8 0.28 0.96 1.25 2.6 1 0.5 2 3 0.75 2.4 7 0.1".split()

def number(rng, low, high):
    digits = rng.choice([1, 2, 5, 28, 40])
    n = rng.randrange(1, 10 ** digits)
    shift = rng.randint(low, high) - len(str(n))
    return ("-" if rng.random() < 0.5 else "") + str(n) + "E" + str(shift)

def cases(name, count):
    rng = random.Random(name)
    out = []
    for _ in range(count):
        a, b = number(rng, -12, 4), number(rng, -12, 4)
        short = Context(prec=rng.choice([1, 2, 20, 60]))
        kind = rng.random()
        if kind < 0.2:
            # Close to zero, and often `a^2` close to `3 b^2`.
            a = number(rng, -40, -1)
            b = str(short.multiply(Decimal(a), Decimal(3).sqrt()))
        elif kind < 0.4:
            # Close to a short number.
            a = rng.choice(["", "-"]) + rng.choice(NICE)
            b = number(rng, -40, -2) if rng.random() < 0.7 else (
                number(rng, 5, 40)
            )
        elif kind < 0.5:
            # Next to the unit circle.
            x = Decimal(rng.random())
            a, b = str(short.plus(x)), str(short.plus((1 - x * x).sqrt()))
        elif kind < 0.6:
            # Next to a value of `b` where the side of the limit changes.
            a = number(rng, 10, 40)
            if rng.random() < 0.5:
                a = number(rng, -40, -10)
            square = Decimal(rng.choice(["0.5", "1.5"]))
            if rng.random() < 0.5:
                square = 1 / Decimal(3)
            b = str(short.plus(square.sqrt()))
        elif kind < 0.7:
            # Far out.
            a, b = number(rng, 5, 40), number(rng, 5, 40)
        if rng.random() < 0.5:
            a, b = b, a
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
    if name == "arcsin":
        return z.arcsin(precision, mode)
    if name == "arccos":
        return z.arccos(precision, mode)
    if name == "arctan":
        return z.arctan(precision, mode)
    if name == "arcsinh":
        return z.arcsinh(precision, mode)
    if name == "arccosh":
        return z.arccosh(precision, mode)
    if name == "arctanh":
        return z.arctanh(precision, mode)
    raise Error("no function " + name)


def _names() -> List[String]:
    """The names of the six functions."""
    return ["arcsin", "arccos", "arctan", "arcsinh", "arccosh", "arctanh"]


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
    """The side of a branch cut and the signs of zeros are Python's."""
    var cmath = Python.import_module("cmath")
    var builtins = Python.import_module("builtins")
    for part in ["0", "0.5", "1", "2"]:
        for signs in ["++", "+-", "-+", "--"]:
            for on_real_axis in [True, False]:
                var first = "-" if signs[byte=0] == "-" else ""
                var second = "-" if signs[byte=1] == "-" else ""
                var real = first + (part if on_real_axis else "0")
                var imag = second + ("0" if on_real_axis else part)
                var z = BigComplex(BigDecimal(real), BigDecimal(imag))
                var python_z = builtins.complex(
                    builtins.float(real), builtins.float(imag)
                )
                for name in _names():
                    var label = name + " of " + real + " and " + imag
                    if part == "1" and (
                        (name == "arctan" and not on_real_axis)
                        or (name == "arctanh" and on_real_axis)
                    ):
                        with testing.assert_raises(contains="not defined"):
                            _ = _call(name, z, 28, RoundingMode.ROUND_HALF_EVEN)
                        continue
                    var value = _call(name, z, 28, RoundingMode.ROUND_HALF_EVEN)
                    var want = builtins.getattr(
                        cmath, name.replace("arc", "a")
                    )(python_z)
                    var parts: List[BigDecimal] = [
                        value.real.copy(),
                        value.imag.copy(),
                    ]
                    var wants: List[PythonObject] = [want.real, want.imag]
                    for i in range(2):
                        var expected = BigDecimal(String(wants[i]))
                        testing.assert_equal(
                            parts[i].sign, expected.sign, label
                        )
                        testing.assert_equal(
                            parts[i].is_zero(), expected.is_zero(), label
                        )
                        testing.assert_true(
                            abs(parts[i] - expected) < BigDecimal("1E-14"),
                            label,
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
    # Both parts tiny.
    var tiny = "1E-1000000000+1E-1000000000j"
    _check("arcsin", tiny, down, "9.999999999E-1000000001", "1E-1000000000")
    _check("arcsinh", tiny, down, "1E-1000000000", "9.999999999E-1000000001")
    _check("arctan", tiny, up, "1.000000001E-1000000000", "1E-1000000000")
    _check("arctanh", tiny, up, "1E-1000000000", "1.000000001E-1000000000")
    # One part tiny, next to `y / sqrt(1 - x^2)` and the like.
    _check(
        "arccos",
        "0.6+1E-1000000000j",
        down,
        "0.9272952180",
        "-1.249999999E-1000000000",
    )
    _check(
        "arccos",
        "1.25+3E-1000000000j",
        down,
        "3.999999999E-1000000000",
        "-0.6931471805",
    )
    _check(
        "arcsin",
        "1E-1000000000+0.75j",
        down,
        "7.999999999E-1000000001",
        "0.6931471805",
    )
    _check(
        "arcsin",
        "1E-1000000000+2.4j",
        up,
        "3.846153847E-1000000001",
        "1.609437913",
    )
    _check(
        "arctanh",
        "1E-1000000000+0.5j",
        up,
        "8.000000001E-1000000001",
        "0.4636476091",
    )
    _check(
        "arctanh",
        "1E-1000000000+2j",
        down,
        "1.999999999E-1000000001",
        "1.107148717",
    )
    _check(
        "arctanh",
        "0.6+32E-1000000001j",
        down,
        "0.6931471805",
        "4.999999999E-1000000000",
    )
    # Next to the branch point both parts are close to `sqrt(y)`.
    var near = "1+4E-1000000000j"
    _check("arccosh", near, down, "2E-500000000", "1.999999999E-500000000")
    _check("arccosh", near, up, "2.000000001E-500000000", "2E-500000000")
    # One part huge, or both.
    _check(
        "arcsin",
        "3+1E+1000000000j",
        down,
        "2.999999999E-1000000000",
        "2302585093",
    )
    _check(
        "arccos",
        "1E+1000000000+1j",
        up,
        "1.000000001E-1000000000",
        "-2302585094",
    )
    _check(
        "arccos",
        "1E+1000000000+2j",
        down,
        "1.999999999E-1000000000",
        "-2302585093",
    )
    _check(
        "arctanh",
        "1E+1000000000+0.5j",
        up,
        "1.000000001E-1000000000",
        "1.570796327",
    )
    _check(
        "arctanh",
        "1E+1000000000+1j",
        down,
        "9.999999999E-1000000001",
        "1.570796326",
    )
    _check(
        "arctanh", "1E+1000000000", up, "1.000000001E-1000000000", "1.570796327"
    )
    _check(
        "arctanh",
        "3+1E+1000000000j",
        down,
        "2.999999999E-2000000000",
        "1.570796326",
    )
    _check(
        "arctanh",
        "1E+1000000000+2E+1000000000j",
        down,
        "1.999999999E-1000000001",
        "1.570796326",
    )
    _check(
        "arctanh",
        "3E+1000000000+1E+1000000000j",
        up,
        "3.000000001E-1000000001",
        "1.570796327",
    )


def test_the_side_changes_where_it_should() raises:
    """The side depends on `2 y^2`, `3 y^2` or `x^2 - 3 y^2`, and each value
    here is between that and a wrong weight."""
    var up = RoundingMode.ROUND_UP
    # `sqrt(1 + y^2)` is `1.21581831640625`, and `2 y^2` is below one.
    _check(
        "arcsin",
        "3.64745494921875E-1000000000+0.69153031640625j",
        up,
        "3.000000001E-1000000000",
        "0.6457141274",
    )
    # `3 y^2` is above one, and `2 y^2` below.
    _check(
        "arctanh",
        "1.36E-1000000000+0.6j",
        up,
        "1E-1000000000",
        "0.5404195003",
    )
    _check("arctanh", "1E+1000000000+0.6j", up, "1E-1000000000", "1.570796327")
    # `x^2` is between `y^2` and `3 y^2`.
    _check(
        "arctanh",
        "4E+1000000000+3E+1000000000j",
        up,
        "1.6E-1000000001",
        "1.570796327",
    )


def test_a_long_argument_is_not_a_limit() raises:
    """The real part is `x (1 + (x^2 - 3 y^2) / 6)`. The `x` here is above
    `1E-9` by less than that takes off."""
    testing.assert_equal(
        BigComplex("1.0000000000000000001E-9+1E-9j")
        .arcsin(1, RoundingMode.ROUND_DOWN)
        .real,
        BigDecimal("9E-10"),
    )


def test_next_to_the_branch_point() raises:
    """`1 - x` keeps its digits, and the tiny part counts next to it."""
    var up = RoundingMode.ROUND_UP
    var z = BigComplex(BigDecimal("0." + "9" * 200), BigDecimal("1E-100"))
    testing.assert_equal(z.arcsin(3, up).imag, BigDecimal("1.00E-50"))
    testing.assert_equal(
        BigComplex("1.001125158203125+0.0009727422568359375j")
        .arccos(2, up)
        .real,
        BigDecimal("0.020"),
    )
    testing.assert_equal(
        BigComplex("0.9999999999999999999982+3.60359999999999999999675676E-21j")
        .arctanh(2, RoundingMode.ROUND_FLOOR)
        .imag,
        BigDecimal("0.55"),
    )


def test_one_tiny_and_one_ordinary_part() raises:
    """Neither the loop nor a branch writes the tiny part out in full."""
    var down = RoundingMode.ROUND_DOWN
    var tiny = "E-576460752303423487"
    var less = "E-576460752303423488"
    var across = "0.3+1" + tiny + "j"
    var along = "1" + tiny + "+0.3j"
    _check("arcsin", across, down, "0.3046926540", "1.048284836" + tiny)
    _check("arcsin", along, down, "9.578262852" + less, "0.2956730475")
    _check("arccos", across, down, "1.266103672", "-1.048284836" + tiny)
    _check("arccos", along, down, "1.570796326", "-0.2956730475")
    _check("arctanh", across, down, "0.3095196042", "1.098901098" + tiny)
    _check("arctanh", along, down, "9.174311926" + less, "0.2914567944")


def test_the_ends_of_the_range() raises:
    """Only the rounded part has to fit, and it always has to."""
    var even = RoundingMode.ROUND_HALF_EVEN
    var least = "1E-2305843009213693951"
    var most = "1E+2305843009213693951"
    _check(
        "arcsin",
        most + "+" + most + "j",
        even,
        "0.7853981634",
        "5.309399740E+18",
    )
    _check(
        "arctanh", "1+" + least + "j", even, "2.654699870E+18", "0.7853981634"
    )
    # The exponents differ by more than half the range of an `Int`.
    _check(
        "arcsin",
        "9999E+2305843009213693951+" + least + "j",
        even,
        "1.570796327",
        "5.309399740E+18",
    )
    _check(
        "arcsinh",
        least + "+9999E+2305843009213693951j",
        even,
        "5.309399740E+18",
        "1.570796327",
    )
    with testing.assert_raises(contains="too small"):
        _ = BigComplex("9999E+2305843009213693951+" + least + "j").arctanh()
    var z = BigComplex(least + "+" + least + "j")
    for name in ["arcsin", "arctan", "arcsinh", "arctanh"]:
        with testing.assert_raises(contains="too small"):
            _ = _call(name, z, 10, RoundingMode.ROUND_DOWN)
    # `y / x` and `x / y^2` are too small.
    with testing.assert_raises(contains="too small"):
        _ = BigComplex(most + "+" + least + "j").arccos()
    with testing.assert_raises(contains="too small"):
        _ = BigComplex("1+" + most + "j").arctanh()


def test_errors() raises:
    """A precision below one raises."""
    for name in _names():
        with testing.assert_raises(contains="precision must be at least 1"):
            _ = _call(name, BigComplex("1+1j"), 0, RoundingMode.ROUND_HALF_EVEN)


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
