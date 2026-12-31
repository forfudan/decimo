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
from decimo.bigdecimal.spec import remainder_near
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


def test_the_smallest_results_are_not_refused() raises:
    """The digits to spare do not fit there, but the answer does. The limits
    are from mpmath."""
    var exps = {1: "-5309399739799983625", 28: "-5309399739799983562"}
    var sevens = {1: "-2728491725261597230", 28: "-2728491725261597198"}
    for digits in [1, 28]:
        var x = BDec(exps[digits])
        assert_true(x.exp(digits).scale <= MAX_SCALE)
        with assert_raises(contains="too small"):
            _ = (x - BDec(1)).exp(digits)
        var n = BDec(sevens[digits])
        assert_true(BDec(7).power(digits, exponent=n).scale <= MAX_SCALE)
        with assert_raises(contains="too small"):
            _ = BDec(7).power(digits, exponent=n - BDec(1))


def test_the_other_functions_past_the_limit_are_refused() raises:
    """They returned a value with a scale beyond the limit."""
    var beyond = BDec("5309399739799983850")
    with assert_raises(contains="too large"):
        _ = beyond.cosh(10)
    with assert_raises(contains="too large"):
        _ = (-beyond).sinh(10)
    # Eleven digits reach the largest exponent. Ten keep a zero to reach it.
    var large = BDec("5309399739799983650")
    assert_equal(large.cosh(11).scale, -MAX_SCALE)
    assert_equal(large.sinh(11).scale, -MAX_SCALE)
    assert_equal(large.cosh(10).scale, -MAX_SCALE)
    assert_equal(large.cosh(10), large.cosh(11).round_to_precision(10))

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


def test_rounding_at_the_largest_exponent_keeps_zeros() raises:
    """`2E+(M+4)` has no scale to hold it, and `20000E+M` is the same value.

    They returned the first, which other operations then refused.
    """
    var most = String(MAX_SCALE)
    var large = BDec("20089E+" + most)
    var expected = BDec("20000E+" + most)
    var least = BDec("1E-" + most)
    var answers: List[BDec] = [
        large.round_to_precision(1),
        large.add(least, 1),
        large.subtract(least, 1),
        large.multiply(BDec(1), 1),
        large.true_divide(BDec(1), 1),
        BDec("20000E+" + most).normalize(),
    ]
    for answer in answers:
        assert_equal(answer.scale, -MAX_SCALE)
        assert_equal(String(answer.coefficient), "20000")
        assert_equal(answer, expected)
    # A carry into a new digit, and a value that needs only some of its zeros.
    assert_equal(
        String(BDec("999E+" + most).round_to_precision(1).coefficient), "1000"
    )
    assert_equal(
        String(BDec("12345E+" + String(MAX_SCALE - 2)).round_to_precision(1)),
        String(BDec("100E+" + most)),
    )
    # Elsewhere nothing is kept.
    assert_equal(String(BDec("20089E+5").round_to_precision(1)), "2E+9")
    assert_equal(String(BDec("20000E+5").normalize()), "2E+9")


def test_a_quotient_is_checked_after_its_digits() raises:
    """The digits of a quotient move its scale, in either direction."""
    var most = String(MAX_SCALE)
    var large = BDec("1E+" + most)
    var least = BDec("1E-" + most)
    # These returned a scale past the limit.
    for digits in [1, 5, 28]:
        with assert_raises(contains="too small"):
            _ = least.true_divide(BDec(3), digits)
        with assert_raises(contains="too small"):
            _ = least.true_divide_inexact_by_word(3, digits)
        with assert_raises(contains="too small"):
            _ = least.true_divide_inexact(BDec(3), digits)
        with assert_raises(contains="too small"):
            _ = BDec("3E+" + most).power(digits, exponent=BDec(-1))
    with assert_raises(contains="too small"):
        _ = least / BDec(3)
    # These raised, although the quotient has a scale in range.
    var third = large.true_divide(BDec("0.3"), 5)
    assert_equal(String(third.coefficient), "33333")
    assert_equal(third.scale, 4 - MAX_SCALE)
    var tenfold = large.true_divide(BDec("0.1"), 5)
    assert_equal(String(tenfold.coefficient), "10")
    assert_equal(tenfold.scale, -MAX_SCALE)
    # An operand long enough to be cut before the division.
    var long = BDec("3" * 300 + "E+" + most)
    var ratio = BDec("6" * 300 + "E+" + most).true_divide(long, 5)
    assert_equal(String(ratio), "2")
    var tiny = BDec("6" * 300 + "E-" + most)
    var other = BDec("3" * 300 + "E-20")
    assert_equal(String(tiny.true_divide(other, 5).coefficient), "2")
    assert_equal(tiny.true_divide(other, 5).scale, MAX_SCALE - 20)
    with assert_raises(contains="too large"):
        _ = large / least
    with assert_raises(contains="too small"):
        _ = least / large


def test_a_product_is_checked_after_rounding() raises:
    """Rounding can bring the scale of an exact product back in range."""
    var x = BDec("123456E-10")
    var y = BDec("5E-" + String(MAX_SCALE - 8))
    with assert_raises(contains="too small"):
        _ = x.multiply(y)
    var product = x.multiply(y, 4)
    assert_equal(String(product.coefficient), "6173")
    assert_equal(product.scale, MAX_SCALE)
    var kept = x.copy()
    with assert_raises(contains="too small"):
        kept.multiply_inplace(y)
    # A product that is refused leaves the operand as it was.
    assert_equal(String(kept), String(x))
    kept.multiply_inplace(y, 4)
    assert_equal(kept, product)


def test_scaleb_past_the_limit_is_refused() raises:
    """It moved the scale without a check, and could wrap."""
    var one = BDec(1)
    assert_equal(one.scaleb(MAX_SCALE).scale, -MAX_SCALE)
    assert_equal(one.scaleb(-MAX_SCALE).scale, MAX_SCALE)
    var least = one.scaleb(-MAX_SCALE)
    assert_equal(least.scaleb(2 * MAX_SCALE).scale, -MAX_SCALE)
    for n in [MAX_SCALE + 1, Int.max]:
        with assert_raises(contains="too large"):
            _ = one.scaleb(n)
    with assert_raises(contains="too large"):
        _ = least.scaleb(2 * MAX_SCALE + 1)
    for n in [-MAX_SCALE - 1, Int.min]:
        with assert_raises(contains="too small"):
            _ = one.scaleb(n)
    with assert_raises(contains="too large"):
        _ = one.round(-MAX_SCALE - 1)


def test_arctan2_of_exponents_far_apart() raises:
    """The quotient of the two may have no scale when the angle does."""
    var large = BDec("1E+" + String(MAX_SCALE))
    var least = BDec("1E-" + String(MAX_SCALE))
    assert_equal(String(least.arctan2(5, other=-large)), "3.1416")
    assert_equal(
        String(
            least.arctan2(5, RoundingMode.ROUND_UP, other=-large),
        ),
        "3.1416",
    )
    assert_equal(String((-least).arctan2(5, other=-large)), "-3.1416")
    assert_equal(String(large.arctan2(5, other=-least)), "1.5708")
    assert_equal(String(large.arctan2(5, other=least)), "1.5708")
    var long = BDec("22472" + "0" * 28 + "E+" + String(MAX_SCALE))
    for x in [large.copy(), long.copy()]:
        with assert_raises(contains="too small"):
            _ = least.arctan2(5, RoundingMode.ROUND_DOWN, other=x)
    # The digits to spare do not fit here, but the answer does.
    var angle = BDec(5).arctan2(1, other=BDec("4265E+" + String(MAX_SCALE - 5)))
    assert_equal(String(angle.coefficient), "1")
    assert_equal(angle.scale, MAX_SCALE - 2)


def test_a_result_with_too_many_digits_is_refused() raises:
    """An exact result that no memory holds raises instead of aborting."""
    var one = BDec(1)
    var far = BDec("1E+1000000000000")
    var near_zero = BDec("1E-1000000000000")
    with assert_raises(contains="OverflowError"):
        _ = far // one
    with assert_raises(contains="OverflowError"):
        _ = one // near_zero
    with assert_raises(contains="OverflowError"):
        _ = far.__divmod__(BDec(7))
    with assert_raises(contains="OverflowError"):
        _ = one.quantize(near_zero)
    with assert_raises(contains="OverflowError"):
        _ = one.round(1_000_000_000_000)
    with assert_raises(contains="OverflowError"):
        _ = far.add(one, precision=0)
    with assert_raises(contains="OverflowError"):
        _ = one.subtract(far, precision=0)
    with assert_raises(contains="OverflowError"):
        var total = far.copy()
        add_inplace(total, one)
    with assert_raises(contains="OverflowError"):
        _ = far.fma(one, one)

    # A length that fits is not refused.
    var long = BDec("9E+200000")
    assert_equal((long // BDec(7)).coefficient.number_of_digits(), 200001)
    assert_equal(
        long.add(one, precision=0).coefficient.number_of_digits(), 200001
    )
    assert_equal(one.round(200000).coefficient.number_of_digits(), 200001)

    # The zeros are not needed here, so nothing is refused.
    assert_equal(String(BDec(-1) // -far), "0")
    assert_equal(String(BDec(0).round(1_000_000_000_000)), "0E-1000000000000")
    assert_equal(
        String(BDec(0).hypot(precision=3, other=-far)), "1.00E+1000000000000"
    )
    assert_equal(
        String((-far).hypot(precision=3, other=BDec(0))), "1.00E+1000000000000"
    )
    assert_equal(
        String(BDec("0E-1000000000000").hypot(precision=3, other=one)), "1.00"
    )
    assert_equal(
        String(
            BDec("0E-3").hypot(
                precision=2, rounding_mode=.ROUND_UP, other=BDec("-1.21")
            )
        ),
        "1.3",
    )
    assert_equal(String(one // far), "0")
    assert_equal(String(BDec(-1) // far), "-0")
    assert_equal(String(BDec(0).quantize(near_zero)), "0E-1000000000000")
    assert_equal(String(BDec("0E+1000000000000").add(one, precision=0)), "1")
    assert_equal(String(far.multiply(one)), "1E+1000000000000")


def test_a_zero_argument_is_refused_for_what_it_is() raises:
    """A zero with a tiny exponent is outside the domain, not too long."""
    with assert_raises(contains="ValueError"):
        _ = BDec("0E-1000000000000").ln()
    with assert_raises(contains="at least one digit"):
        _ = BDec(3).hypot(precision=0, other=BDec(0))


def test_a_quotient_of_operands_with_the_same_leading_exponent() raises:
    """Far-apart scales with equal magnitudes: the quotient is one digit."""
    var nine = BDec("9E+2000")
    var seven = BDec("7" + String("0") * 2000)
    assert_equal(String(nine // seven), "1")
    assert_equal(String(seven // nine), "0")
    assert_equal(String(nine // BDec("9" + String("0") * 2000)), "1")
    assert_equal(String(-nine // BDec("4" + String("0") * 2000)), "-2")


def test_the_remainder_of_a_distant_dividend() raises:
    """`%` does not write out the quotient, and agrees with the short way."""
    # 10 ** 1000000000000 is 4 modulo 7: the powers of ten repeat every 6.
    var far = BDec("1E+1000000000000")
    assert_equal(String(far % BDec(7)), "4")
    assert_equal(String(-far % BDec(7)), "-4")
    assert_equal(String(far % BDec(-7)), "4")
    assert_equal(String(far % BDec(5)), "0")
    assert_equal(String(-far % BDec(5)), "0")
    assert_equal(String(far % BDec("0.7")), "0.5")
    assert_equal(String(BDec(1) % far), "1")
    assert_equal(String(BDec("1E-1000000000000") % BDec(7)), "1E-1000000000000")

    # A zero keeps its sign, near or far.
    assert_equal(String(BDec("-0E+1000") % BDec(3)), "-0")
    assert_equal(String(BDec("-0E+1002") % BDec(3)), "-0")

    # Just above and below the length where the method changes.
    var divisor = BDec("-98765432109876543210.123")
    for zeros in range(990, 1010):
        var x = BDec("-12345678901234567890123E+" + String(zeros))
        var written = BDec(
            "-12345678901234567890123" + String("0") * zeros + ".000"
        )
        assert_equal(String(x % divisor), String(written % divisor))
        assert_equal(
            String(remainder_near(x, divisor)),
            String(remainder_near(written, divisor)),
        )


def test_the_nearest_remainder_goes_to_the_even_multiple() raises:
    """A tie looks at whether the quotient is odd, however long it is."""
    # x / y -> n, and x - y * n
    for row in [
        ("1", "2", "1"),
        ("1", "-2", "1"),
        ("3", "2", "-1"),
        ("5", "2", "1"),
        ("-1", "2", "-1"),
        ("-3", "2", "1"),
        ("3", "-2", "-1"),
        ("7", "2", "-1"),
    ]:
        assert_equal(String(remainder_near(BDec(row[0]), BDec(row[1]))), row[2])


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
