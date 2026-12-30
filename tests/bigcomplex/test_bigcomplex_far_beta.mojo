"""
Test the beta function of `BigComplex` values with extremely large or small
parts.

The expected values come from mpmath with thousands of digits, worked out twice
at different widths.
"""

from std import testing

from decimo.bigcomplex.bigcomplex import BigComplex
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.rounding_mode import RoundingMode


def _complex(real: String, imag: String) raises -> BigComplex:
    """Returns a value from its two parts."""
    return BigComplex(BigDecimal(real), BigDecimal(imag))


def _check(
    z: BigComplex,
    w: BigComplex,
    precision: Int,
    expected: BigComplex,
    note: String,
    mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises:
    """Checks a value, with the arguments in both orders."""
    for i in range(2):
        var got = z.beta(precision, mode, other=w) if i == 0 else w.beta(
            precision, mode, other=z
        )
        testing.assert_true(
            got.real == expected.real and got.imag == expected.imag,
            note + ": " + String(got) + " instead of " + String(expected),
        )


def test_next_to_an_integer() raises:
    """An argument is a tiny distance from an integer."""
    _check(
        _complex("1E-1500", "2E-1200"),
        _complex("0.7", "-1.3"),
        20,
        _complex("2.5000000000000000000E+899", "-5.0000000000000000000E+1199"),
        "beside zero",
        RoundingMode.ROUND_HALF_EVEN,
    )
    _check(
        _complex("-3", "1E-1400"),
        _complex("2.5", "1"),
        20,
        _complex("2.0833333333333333333E+1399", "-3.1250000000000000000E+1399"),
        "beside a pole",
        RoundingMode.ROUND_HALF_EVEN,
    )
    _check(
        _complex("4", "-7E-1300"),
        _complex("1.25", "0.5"),
        12,
        _complex("0.0887191299032", "-0.104933697223"),
        "beside a positive integer",
        RoundingMode.ROUND_UP,
    )
    _check(
        _complex("-2", "3E-1200"),
        _complex("5", "1E-1100"),
        16,
        _complex("1.166666666666667E+100", "-2.000000000000000E+1200"),
        "beside two integers",
        RoundingMode.ROUND_HALF_UP,
    )
    _check(
        _complex("-2", "3E-1200"),
        _complex("1", "1E-1100"),
        16,
        _complex("-1.666666666666666E+99", "1.666666666666666E-1001"),
        "beside two poles",
        RoundingMode.ROUND_DOWN,
    )
    _check(
        _complex("-1050", "1E-1200"),
        _complex("5E1100", "1"),
        20,
        _complex(
            "1.2343740157210340886E+1153118", "-5.8779715034334956598E+1154215"
        ),
        "a far pole",
        RoundingMode.ROUND_HALF_EVEN,
    )


def test_tiny_parts() raises:
    """A part is tiny, and no argument is next to an integer."""
    _check(
        _complex("0.3", "1E-1500"),
        _complex("0.45", "0"),
        25,
        _complex(
            "4.804745853175181443045742", "-1.161145317298251040394072E-1499"
        ),
        "above the real axis",
        RoundingMode.ROUND_HALF_EVEN,
    )
    _check(
        _complex("0.3", "2E-1500"),
        _complex("-2.3", "1E-1300"),
        25,
        _complex(
            "2.073249948874705189670337E-2599",
            "-8.658243205018803020498843E-1300",
        ),
        "a sum beside a pole",
        RoundingMode.ROUND_CEILING,
    )
    _check(
        _complex("-0.7", "1.5"),
        _complex("2.1", "1E-1200"),
        20,
        _complex("-0.36875592859013768747", "0.13189598276097832622"),
        "one tiny part",
        RoundingMode.ROUND_FLOOR,
    )


def test_one_huge_argument() raises:
    """One argument is huge, in every direction."""
    _check(
        _complex("0.5", "0"),
        _complex("1E1200", "3"),
        20,
        _complex("1.7724538509055160273E-600", "-2.6586807763582740409E-1800"),
        "far to the right",
        RoundingMode.ROUND_HALF_EVEN,
    )
    _check(
        _complex("-1.5", "0.25"),
        _complex("7E1150", "1E-1100"),
        20,
        _complex(
            "-2.8196984311600383841E+1726", "-1.8183366749244530909E+1726"
        ),
        "far to the right, nearly real",
        RoundingMode.ROUND_HALF_EVEN,
    )
    _check(
        _complex("2.5", "0"),
        _complex("-1E1200", "0.75"),
        20,
        _complex("2.5377011071053157106E-4200", "-1.3534405904561683790E-3000"),
        "far to the left",
        RoundingMode.ROUND_HALF_EVEN,
    )
    _check(
        _complex("0.75", "1"),
        _complex("-3E1100", "-2E1050"),
        20,
        _complex("9.7674146008290615081E-828", "-5.8666688686133926371E-829"),
        "far to the left, not real",
        RoundingMode.ROUND_HALF_EVEN,
    )
    _check(
        _complex("100", "0"),
        _complex("3E1100", "1E1100"),
        30,
        _complex(
            "6.77021826644679136915247579028E-109895",
            "-6.42354804726834777498472002126E-109895",
        ),
        "a large integer",
        RoundingMode.ROUND_UP,
    )
    _check(
        _complex("1.5", "0"),
        _complex("1.25", "4E1200"),
        20,
        _complex(
            "-7.8332133582218765700E-1802", "-7.8332133582218765700E-1802"
        ),
        "far up",
        RoundingMode.ROUND_HALF_EVEN,
    )


def test_a_moderate_sum() raises:
    """Both arguments are huge and their sum is not."""
    _check(
        _complex("4E1100", "0.5"),
        _complex("-4E1100", "-0.75"),
        20,
        _complex("2.4366368468417724250E-1102", "3.1087016903428966370E-1102"),
        "a moderate sum",
        RoundingMode.ROUND_HALF_EVEN,
    )
    _check(
        _complex("2E1100", "0.5"),
        _complex("-2E1100", "1E-1200"),
        20,
        _complex("-1.7587020684343235394E+99", "-2.4624265329830248455E+99"),
        "a tiny change of a moderate sum",
        RoundingMode.ROUND_HALF_EVEN,
    )


def test_tiny_parts_that_decide_a_part() raises:
    """The imaginary part comes from the tiny changes alone."""
    # `0.3 - 2E+1100`.
    var left = BigDecimal("0.3").subtract(BigDecimal("2E+1100"))
    _check(
        _complex("0.3", "1E-1500"),
        _complex("7E1100", "0"),
        20,
        _complex("1.6686667430248696809E-330", "-4.2355635056672575542E-1827"),
        "a tiny part next to a huge argument",
    )
    _check(
        _complex("0.3", "1E-1500"),
        _complex("-7.25E1100", "3E-1300"),
        20,
        _complex("9.7054640610068489149E-331", "-1.4173729417241426124E+969"),
        "two tiny parts and a huge argument",
    )
    _check(
        _complex("1E-1200", "0"),
        _complex("3", "1E-1300"),
        20,
        _complex("1.0000000000000000000E+1200", "-3.9493406684822643647E-1301"),
        "two integers, one a pole",
    )
    _check(
        _complex("2E1100", "0"),
        BigComplex(left, BigDecimal("1E-1200")),
        20,
        _complex("7.9904678550080884417E-771", "2.0253892515141935088E-1967"),
        "a tiny part of a moderate sum",
    )


def test_what_the_series_leave_out() raises:
    """No digit is given that the terms left out of a series can change."""
    # The derivatives of `digamma` do not become small far to the left. The
    # imaginary part starts to differ from the first terms after 305 digits.
    var far = BigDecimal("-1E+1001").subtract(BigDecimal("0.3"))
    var z = _complex("1E-303", "0")
    var w = BigComplex(far, BigDecimal("1"))
    _check(
        z,
        w,
        12,
        _complex("1E+303", "-3.13794911242"),
        "far to the left",
    )
    with testing.assert_raises(contains="could not be decided"):
        _ = z.beta(320, other=w)
    # The same next to a negative integer.
    z = _complex("0", "1E-1000")
    w = BigComplex(BigDecimal("-1E+1003").add(BigDecimal("1E-303")))
    with testing.assert_raises(contains="could not be decided"):
        _ = z.beta(1250, other=w)
    # The sum of `1 / z` and `1 / w` is real here, but close to a pole the rest
    # is not.
    z = _complex("1E-1002", "2E-290")
    w = BigComplex(
        BigDecimal("-2").add(BigDecimal("1E-290")), BigDecimal("-1E-290")
    )
    with testing.assert_raises(contains="could not be decided"):
        _ = z.beta(1300, other=w)


def test_short_results() raises:
    """Values that are next to a short number are rounded to the right side."""
    # `beta(1, w)` is `1 / w`, and the tiny part adds a little to it.
    var one = _complex("1", "1E-2000")
    var w = _complex("0.5", "1E-3000")
    var up = one.beta(5, RoundingMode.ROUND_UP, other=w)
    var down = one.beta(5, RoundingMode.ROUND_DOWN, other=w)
    testing.assert_true(up.real == BigDecimal("2"), String(up))
    testing.assert_true(down.real == BigDecimal("1.9999"), String(down))
    # The square of the first tiny part takes the value below `1E+1100`.
    var near = _complex("-1", "2E-1100")
    w = _complex("3", "1E-1300")
    up = near.beta(5, RoundingMode.ROUND_UP, other=w)
    down = near.beta(5, RoundingMode.ROUND_DOWN, other=w)
    testing.assert_true(up.imag == BigDecimal("1E+1100"), String(up))
    testing.assert_true(down.imag == BigDecimal("9.9999E+1099"), String(down))
    # Next to zero it is `1 / z + 1 / w`.
    var z = _complex("1E-1000000000000", "0")
    _check(
        z,
        _complex("1E-1000000000000", "1E-1000000000000"),
        10,
        _complex("1.5E+1000000000000", "-5E+999999999999"),
        "two tiny values",
    )


def test_the_largest_exponents() raises:
    """Exponents next to the end of the range do not wrap around."""
    _check(
        _complex("7.25E-2300000000000000000", "0"),
        _complex("-1E+1100", "-7.25E-1100000000000000000"),
        5,
        _complex("1.3793E+2299999999999999999", "1.3793E+1099999999999999999"),
        "a tiny value and a huge pole",
    )
    _check(
        _complex("-3E-1000000000", "7E-1000000000"),
        _complex("3E-1000000000", "7E-1000000000"),
        5,
        _complex("-2.3560E-1999999998", "-2.4138E+999999999"),
        "a sum on the imaginary axis",
    )


def test_tiny_parts_at_the_end_of_the_range() raises:
    """Terms far below the smallest exponent keep their ratio."""
    # The real part is `-2 (1 + 0.684 b^2 + ...)` for an imaginary part `b`.
    var w = BigComplex("-0.5")
    for text in ["1E-2000", "1E-1700000000000000000", "1E-2200000000000000000"]:
        var z = _complex("1", text)
        var down = z.beta(5, RoundingMode.ROUND_DOWN, other=w)
        var up = z.beta(5, RoundingMode.ROUND_UP, other=w)
        testing.assert_true(down.real == BigDecimal("-2"), String(down))
        testing.assert_true(up.real == BigDecimal("-2.0001"), String(up))
    # `1 / z + psi(1) - psi(w)`, where `psi'(3)` is `pi^2 / 6 - 5 / 4`.
    _check(
        _complex("-3E-2300000000000000000", "0"),
        _complex("3", "1E-1100000000000000000"),
        5,
        _complex(
            "-3.3333E+2299999999999999999", "-3.9493E-1100000000000000001"
        ),
        "a tiny change of a tiny value",
    )
    # The angle of the huge value is below the smallest exponent. With `u` for
    # its size and `b` for its imaginary part, the value is
    # `gamma(z) u^-z sin(pi z) / (pi b i)`.
    _check(
        _complex("0.5", "1"),
        _complex("-1E+1200000000000000000", "1E-1200000000000000000"),
        12,
        _complex(
            "1.71516681410E+600000000000000000",
            "8.64890818312E+599999999999999999",
        ),
        "a huge value just above the negative axis",
    )


def test_a_huge_value_off_the_axes() raises:
    """Both parts may be too large to be squared. It is `gamma(z) w^-z`."""
    _check(
        _complex("0.5", "0"),
        _complex("1E+1152921504606846976", "1E+1152921504606846976"),
        12,
        _complex(
            "1.37699633185E-576460752303423488",
            "-5.70370555992E-576460752303423489",
        ),
        "from the first exponent on",
    )
    _check(
        _complex("-0.5", "0"),
        _complex("2.5E+1600000000000000000", "-8.031415E+1600000000000000001"),
        12,
        _complex(
            "-2.28162457081E+800000000000000001",
            "2.21170780546E+800000000000000001",
        ),
        "a large result",
    )
    with testing.assert_raises(contains="too small to represent"):
        _ = BigComplex("1.5").beta(
            other=_complex("1E+2300000000000000000", "3E+2300000000000000000")
        )


def test_a_zero_part_of_extreme_values() raises:
    """A part that is exactly zero is found at any exponent."""
    # The value for a conjugate pair is real.
    for text in ["1E-1200000000000000000", "1E-100001", "1E-2000"]:
        var z = _complex(text, "2")
        var value = z.beta(5, other=z.conjugate())
        testing.assert_true(value.imag.is_zero(), text)
        testing.assert_true(not value.real.is_zero(), text)
    # For a sum of one it is `pi / sin(pi z)`.
    var part = BigDecimal("1E+100001")
    _check(
        BigComplex(-part, BigDecimal("3")),
        BigComplex(part.add(BigDecimal.one()), BigDecimal("-3")),
        5,
        _complex("0", "-0.00050705"),
        "a sum of one",
    )


def test_a_long_exact_numerator() raises:
    """The width grows as long as the denominator gains from it."""
    var root = BigDecimal(2).sqrt(100001)
    var w = BigComplex(root.add(BigDecimal("1E-100")), BigDecimal("1E-1500"))
    _check(
        BigComplex("1"),
        w,
        5,
        _complex("0.70710", "-4.9999E-1501"),
        "one over a long number",
        RoundingMode.ROUND_DOWN,
    )


def test_a_sum_that_is_a_pole() raises:
    """The value is zero if only the sum is zero or a negative integer."""
    for text in ["1E+5000", "1E+2300000000000000000", "1E-5000"]:
        var part = BigDecimal(text)
        var z = BigComplex(BigDecimal("0.5"), part)
        var w = BigComplex(BigDecimal("-2.5"), -part)
        testing.assert_true(z.beta(other=w).is_zero(), text)


def test_conjugate_arguments() raises:
    """The value for conjugate arguments is the conjugate."""
    var texts: List[String] = ["0.3", "2E-1500", "7E+1200", "-2.5", "3", "-4"]
    for i in range(len(texts)):
        var z = _complex(texts[i], "3E-1400")
        var w = _complex("1.25", "0.5")
        var one = z.beta(12, other=w)
        var other = z.conjugate().beta(12, other=w.conjugate())
        testing.assert_true(one == other.conjugate(), texts[i])


def test_every_rounding_mode() raises:
    """The modes give one of the two neighbours, on the right side."""
    var z = _complex("0.3", "1E-1500")
    var w = _complex("-7E+1100", "2.5")
    var low = z.beta(15, RoundingMode.ROUND_FLOOR, other=w)
    var high = z.beta(15, RoundingMode.ROUND_CEILING, other=w)
    var wide = z.beta(60, other=w)
    testing.assert_true(low.real < wide.real and wide.real < high.real)
    testing.assert_true(low.imag < wide.imag and wide.imag < high.imag)
    for mode in [
        RoundingMode.ROUND_DOWN,
        RoundingMode.ROUND_UP,
        RoundingMode.ROUND_HALF_UP,
        RoundingMode.ROUND_HALF_DOWN,
        RoundingMode.ROUND_HALF_EVEN,
    ]:
        var got = z.beta(15, mode, other=w)
        testing.assert_true(
            got.real == wide.real.add(BigDecimal(), 15, mode)
            and got.imag == wide.imag.add(BigDecimal(), 15, mode)
        )


def test_arguments_that_raise() raises:
    """Values out of range, and values whose digits cannot be found."""
    with testing.assert_raises(contains="too small to represent"):
        _ = _complex("1E+1100", "1").beta(other=_complex("2E+1100", "1"))
    with testing.assert_raises(contains="too large to represent"):
        _ = _complex("-1E+5000", "3").beta(other=_complex("2.5E+5001", "7"))
    # The digits past the first terms in one over the huge value.
    with testing.assert_raises(contains="could not be decided"):
        _ = _complex("0.3", "1").beta(2050, other=_complex("7E+1001", "1"))
    # On the imaginary axis the huge terms of the logarithm cancel.
    with testing.assert_raises(contains="too large or too close to a pole"):
        _ = _complex("0.5", "1E+5000").beta(other=_complex("0.5", "2E+5000"))


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
