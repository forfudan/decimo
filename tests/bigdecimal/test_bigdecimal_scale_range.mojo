"""
Scales at the edge of what a `BigDecimal` holds.

A scale is an `Int`, and `Int` wraps silently. A parsed exponent past it came
out as a small one -- `1E18446744073709551916` read as `1E+300` -- and a scale
doubled by squaring wrapped the same way, so `10 ** 1E+19` printed
`1E-8446744073709551616`. Scales now stay within `MAX_SCALE`, a quarter of
`Int.MAX`, and a result past it raises `OverflowError`.

A rounded sum used to be built from the exact one, and with two operands
`10^18` digits apart that allocation took the process down. It is now formed
from the operands and the precision alone.
"""

from std import testing
from std.testing import assert_equal, assert_raises, assert_true

from decimo.bigdecimal.arithmetics import add, add_inplace, subtract
from decimo.bigdecimal.bigdecimal import BDec
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigint.bigint import BigInt
from decimo.rounding_mode import RoundingMode
from decimo.str import MAX_SCALE


def test_an_exponent_past_the_limit_is_refused() raises:
    """The parser raises rather than wrap, for every type that uses it."""
    for text in [
        "1E18446744073709551916",
        "1E-18446744073709551916",
        "1E+9223372036854775808",
        "1E+" + String(MAX_SCALE + 1),
        "0.5E-" + String(MAX_SCALE),
    ]:
        with assert_raises(contains="beyond"):
            _ = BDec(text)
        with assert_raises():
            _ = BigInt(text)
        with assert_raises():
            _ = BigFloat(text)
    assert_equal(
        String(BDec("1E+" + String(MAX_SCALE))),
        "1E+" + String(MAX_SCALE),
    )
    assert_equal(
        String(BDec("1E-" + String(MAX_SCALE))),
        "1E-" + String(MAX_SCALE),
    )


def test_a_product_past_the_limit_is_refused() raises:
    """Multiplying and dividing check the scale they form."""
    var huge = BDec("1E+" + String(MAX_SCALE // 2 + 1))
    with assert_raises(contains="too large"):
        _ = huge.multiply(huge)
    with assert_raises(contains="too large"):
        _ = huge * huge
    var tiny = BDec("1E-" + String(MAX_SCALE // 2 + 1))
    with assert_raises(contains="too small"):
        _ = tiny * tiny
    with assert_raises(contains="too small"):
        _ = tiny / huge


def test_a_power_past_the_range_is_refused() raises:
    """Powers whose answer has no scale to hold it, by either route."""
    var cases: List[Tuple[String, String, String]] = [
        ("10", "1E+19", "too large"),
        ("1E+1000", "1E+1000", "too large"),
        ("1.5", "1E+1000", "too large"),
        ("2", "123456789012345678901234567890", "too large"),
        ("1.0000001", "1E+30", "too large"),
        ("0.0001", "1E+1000", "too small"),
        ("10", "-1E+19", "too small"),
    ]
    for item in cases:
        var base = BDec(item[0])
        var exponent = BDec(item[1])
        with assert_raises(contains=item[2]):
            _ = base**exponent
        with assert_raises(contains=item[2]):
            _ = base.power(exponent=exponent)
        with assert_raises(contains=item[2]):
            _ = base.power(28, RoundingMode.ROUND_DOWN, exponent=exponent)


def test_a_power_with_a_long_whole_exponent() raises:
    """A base of one digit and a scale, raised past a thousand million."""
    assert_equal(String(BDec(-1).power(exponent=BDec(1000000000))), "1")
    assert_equal(
        String(
            BDec(-1).power(
                28, RoundingMode.ROUND_DOWN, exponent=BDec(1000000001)
            )
        ),
        "-1",
    )
    assert_equal(
        String(
            BDec(-1).power(28, RoundingMode.ROUND_UP, exponent=BDec("1E+20"))
        ),
        "1",
    )
    assert_equal(String(BDec(-1) ** BDec("1E+20")), "1")
    assert_equal(
        String(BDec(10).power(exponent=BDec(1000000000))), "1E+1000000000"
    )
    assert_equal(
        String(BDec("0.1").power(exponent=BDec(1000000000))), "1E-1000000000"
    )


def test_a_power_with_a_large_product_keeps_its_digits() raises:
    """`y * ln(x)` in the thousands of millions, against Python's `decimal`.

    The exponential turns the product's absolute error into the answer's
    relative error, so its integer digits have to be carried as well.
    """
    var cases: List[Tuple[String, String, String]] = [
        ("2", "1E+12", "9.576244231492743284805059496E+301029995663"),
        ("2", "-1E+12", "1.044250726930468202952436781E-301029995664"),
        (
            "2",
            "1000000000000000.5",
            "2.216811351907101362435154942E+301029995663981",
        ),
        ("2", "10000000000", "4.363268634556242898858291088E+3010299956"),
    ]
    for item in cases:
        var base = BDec(item[0])
        var exponent = BDec(item[1])
        assert_equal(
            String(base**exponent), item[2], item[0] + "**" + item[1]
        )
        assert_equal(
            String(base.power(exponent=exponent)),
            item[2],
            item[0] + "^" + item[1],
        )


def test_a_rounded_sum_beside_a_huge_gap() raises:
    """Operands `MAX_SCALE` digits apart, which used to abort the process."""
    var huge = BDec("1E+" + String(MAX_SCALE))
    var tiny = BDec("1E-" + String(MAX_SCALE))
    var one = BDec(1)
    var huge_text = "1.000000000000000000000000000E+" + String(MAX_SCALE)
    assert_equal(String(huge + one), huge_text)
    assert_equal(String(huge - one), huge_text)
    assert_equal(String(one + tiny), "1.000000000000000000000000000")
    assert_equal(
        String(add(one, tiny, 28, RoundingMode.ROUND_UP)),
        "1.000000000000000000000000001",
    )
    assert_equal(
        String(subtract(one, tiny, 28, RoundingMode.ROUND_DOWN)),
        "0.9999999999999999999999999999",
    )
    assert_equal(
        String(BDec("0E-" + String(MAX_SCALE)) + one),
        "1.000000000000000000000000000",
    )
    var x = BDec(1)
    x += tiny
    assert_equal(String(x), "1.000000000000000000000000000")
    x -= huge
    assert_equal(String(x), "-" + huge_text)


def test_a_rounded_sum_beside_a_far_operand_matches_the_exact_sum() raises:
    """The shortcut against rounding the exact sum, near every boundary.

    The near operands end in tails that sit on, just below and just above a
    midpoint, and on a power of ten, so that a stand-in placed one digit too
    high would move a rounding. The far operands run from just past where the
    shortcut starts to well past it, with both signs.
    """
    var nears: List[String] = [
        "1",
        "1000",
        "-1000",
        "12345",
        "1234.5",
        "12344.5",
        "1.23449999",
        "1.234500000000001",
        "99999",
        "-99999.5",
        "100000",
        "0.00012345",
    ]
    var modes: List[RoundingMode] = [
        RoundingMode.ROUND_DOWN,
        RoundingMode.ROUND_UP,
        RoundingMode.ROUND_HALF_UP,
        RoundingMode.ROUND_HALF_DOWN,
        RoundingMode.ROUND_HALF_EVEN,
        RoundingMode.ROUND_CEILING,
        RoundingMode.ROUND_FLOOR,
    ]
    for near_text in nears:
        var near = BDec(near_text)
        for gap in range(3, 30):
            for far_text in ["1", "-1", "9", "-5", "4.99"]:
                var far = BDec(far_text + "E" + String(near.adjusted() - gap))
                for precision in [1, 3, 5, 8]:
                    for mode in modes:
                        var exact = add(near, far)
                        exact.round_to_precision_inplace(
                            precision,
                            mode,
                            remove_extra_digit_due_to_rounding=True,
                            fill_zeros_to_precision=False,
                        )
                        var label = (
                            near_text
                            + " + "
                            + String(far)
                            + " at "
                            + String(precision)
                            + " in "
                            + String(mode)
                        )
                        assert_equal(
                            String(add(near, far, precision, mode)),
                            String(exact),
                            label,
                        )
                        assert_equal(
                            String(add(far, near, precision, mode)),
                            String(exact),
                            label + ", swapped",
                        )
                        var accumulated = near.copy()
                        add_inplace(accumulated, far, precision, mode)
                        assert_equal(
                            String(accumulated), String(exact), label + ", +="
                        )
                        assert_equal(
                            String(subtract(near, -far, precision, mode)),
                            String(exact),
                            label + ", as a subtraction",
                        )


def test_functions_of_a_huge_or_tiny_argument() raises:
    """None of them forms a value with as many digits as the exponent, which
    aborted the process."""
    var huge = BDec("1E+1000000000000000000")
    var tiny = BDec("3E-1000000000000000000")
    for item in [
        (huge.ln(40), "2302585092994045684.017991454684364207601"),
        (huge.log1p(28), "2302585092994045684.017991455"),
        (huge.log1p(40), "2302585092994045684.017991454684364207601"),
        (huge.log10(40), "1000000000000000000"),
        (huge.arcsinh(28), "2302585092994045684.711138635"),
        ((-huge).arcsinh(28), "-2302585092994045684.711138635"),
        (huge.arccosh(28), "2302585092994045684.711138635"),
        (tiny.ln(40), "-2302585092994045682.919379166016254516206"),
        (tiny.log10(40), "-999999999999999999.5228787452803375627050"),
        (tiny.arccos(28), "1.570796326794896619231321692"),
        ((-tiny).arccos(60).round(20), "1.57079632679489661923"),
        (
            BDec("5.3E+18").expm1(28),
            "3.556176193260543543187242820E+2301760754087234686",
        ),
    ]:
        assert_equal(String(item[0]), item[1])
    assert_equal(
        String(BigFloat("3E-1000000000000000000").arccos()),
        String(BigFloat("0").arccos()),
    )


def test_a_huge_argument_outside_the_domain() raises:
    """It raises the function's own error."""
    for text in ["1E+1000000000000000000", "-1E+1000000000000000000"]:
        for digits in [28, 60]:
            with assert_raises(contains="arcsin() is defined on"):
                _ = BDec(text).arcsin(digits)
            with assert_raises(contains="arccos() is defined on"):
                _ = BDec(text).arccos(digits)
    for digits in [28, 60]:
        with assert_raises(contains="log1p() is defined for"):
            _ = BDec("-1E+1000000000000000000").log1p(digits)


def test_exp_past_the_limit_is_refused() raises:
    """At any precision and in any mode. It returned zero from `-1E+20` down,
    and past 255 digits a scale beyond the limit."""
    for digits in [28, 300]:
        for text in ["5.4E+18", "9E+19", "1E+20", "1E+30"]:
            with assert_raises(contains="too large"):
                _ = BDec(text).exp(digits)
            with assert_raises(contains="too small"):
                _ = BDec("-" + text).exp(digits, RoundingMode.ROUND_UP)
    # `MAX_SCALE * ln(10)` is about 5309399739799983625. The digits of the
    # answer move the limit by up to `ln(10)` each.
    var edge = BDec("5309399739799983625")
    for digits in [5, 28, 300]:
        var room = 3 * digits + 20
        for step in range(-1000, 1001, 100):
            for x in [edge + BDec(step), -(edge + BDec(step))]:
                var scale = 0
                var message = String()
                try:
                    scale = x.exp(digits).scale
                except e:
                    message = String(e)
                assert_true(abs(scale) <= MAX_SCALE, String(x))
                if step > room:
                    assert_true("OverflowError" in message, String(x))
                elif step < -room:
                    assert_equal(message, "", String(x))


def test_the_other_functions_past_the_limit_are_refused() raises:
    """They returned a value with a scale beyond the limit."""
    var large = BDec("5309399739799983650")
    with assert_raises(contains="too large"):
        _ = large.cosh(10)
    with assert_raises(contains="too large"):
        _ = (-large).sinh(10)
    # One more digit brings the scale back to the limit.
    assert_equal(large.cosh(11).scale, -MAX_SCALE)
    assert_equal(large.sinh(11).scale, -MAX_SCALE)

    var least = BDec("1E-" + String(MAX_SCALE))
    var down = RoundingMode.ROUND_DOWN
    var up = RoundingMode.ROUND_UP
    with assert_raises(contains="too small"):
        _ = least.sin(10, down)
    with assert_raises(contains="too small"):
        _ = least.tan(10, up)
    with assert_raises(contains="too small"):
        _ = least.sinh(10, up)
    with assert_raises(contains="too small"):
        _ = least.tanh(10, down)
    with assert_raises(contains="too small"):
        _ = least.arctan(10, down)
    with assert_raises(contains="too small"):
        _ = least.arcsin(10, up)
    # One digit is enough for the argument itself.
    assert_equal(least.sin(1), least)
    assert_equal(least.sinh(1), least)


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
