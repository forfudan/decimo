"""
Test the circular functions at long arguments close to a multiple of `π/2`.

There a function that is zero at the multiple is as small as the distance
`d` to it, and the reduction has to keep that many more digits. `cos(3π/2)`
with 150 digits of `π` returned digits that were all wrong, and `tan` did the
same from about 200.

The expected values need no second implementation. `sin(d)` and `tan(d)` are
`d` less a part in `d^2`, so for a `d` of `10^-100` or less they equal `d` to
far more digits than are compared here.
"""

from std import testing

from decimo.bigdecimal.bigdecimal import BigDecimal
import decimo.bigdecimal.trigonometric as trigonometric
from decimo.rounding_mode import RoundingMode


comptime _DIGITS = 20


def _assert_close(got: BigDecimal, want: BigDecimal, label: String) raises:
    """Asserts that two values differ by at most four units of digit 20."""
    var gap = abs(got.subtract(want))
    testing.assert_true(
        got.sign == want.sign
        and (gap.is_zero() or gap.adjusted() <= want.adjusted() - _DIGITS + 1),
        label + ": got " + String(got) + ", expected " + String(want),
    )


def test_small_answers_near_a_multiple() raises:
    """Every function, rounded and as the decimal kernel returns it."""
    var multiples: List[Int] = [1, 2, 3, 4, 5, -1, -3, 101, 1000001]
    for digits in [110, 150, 300, 1000]:
        var pi = BigDecimal.pi(precision=2 * digits + 40)
        for k in multiples:
            var exact = pi.multiply(BigDecimal(k)).multiply(BigDecimal("0.5"))
            var x = exact.add(BigDecimal(), digits)
            var d = x.subtract(exact).add(BigDecimal(), 40)
            var label = String(k) + " * pi/2 to " + String(digits)
            var inverse = BigDecimal(1).true_divide(d, 40)
            # `k mod 4`, for a negative `k` too.
            var quarter = ((k % 4) + 4) % 4
            if quarter % 2 == 1:
                # The cosine is `-d` past `π/2` and `d` past `3π/2`.
                var cosine = -d if quarter == 1 else d.copy()
                _assert_close(x.cos(_DIGITS), cosine, "cos " + label)
                _assert_close(
                    trigonometric.cos(x, _DIGITS), cosine, "cos kernel " + label
                )
                _assert_close(x.tan(_DIGITS), -inverse, "tan " + label)
                _assert_close(
                    trigonometric.tan(x, _DIGITS),
                    -inverse,
                    "tan kernel " + label,
                )
                _assert_close(x.cot(_DIGITS), -d, "cot " + label)
            else:
                var sine = d.copy() if quarter == 0 else -d
                _assert_close(x.sin(_DIGITS), sine, "sin " + label)
                _assert_close(
                    trigonometric.sin(x, _DIGITS), sine, "sin kernel " + label
                )
                _assert_close(x.tan(_DIGITS), d, "tan " + label)
                _assert_close(x.cot(_DIGITS), inverse, "cot " + label)


def test_answers_next_to_one() raises:
    """The other function is then one less `d^2 / 2`, which directed rounding
    has to see: near `10^-2000` for the longest argument here."""
    var down = RoundingMode.ROUND_DOWN
    var up = RoundingMode.ROUND_UP
    for digits in [110, 300, 1000]:
        var pi = BigDecimal.pi(precision=digits)
        testing.assert_equal(String(pi.cos(5, down)), "-0.99999")
        testing.assert_equal(pi.cos(5, up) == BigDecimal(-1), True)
        var half = pi.multiply(BigDecimal("0.5"))
        testing.assert_equal(String(half.sin(5, down)), "0.99999")
        testing.assert_equal(half.sin(5, up) == BigDecimal(1), True)


def test_an_angle_next_to_a_short_number() raises:
    """`arctan2` of a long `tan(1)` is within `10^-n` of one, for `n` digits.
    It raised from about 400."""
    for digits in [100, 500, 1000]:
        var tangent = BigDecimal(1).tan(digits, RoundingMode.ROUND_DOWN)
        var angle = tangent.arctan2(
            5, RoundingMode.ROUND_DOWN, other=BigDecimal(1)
        )
        testing.assert_equal(String(angle), "0.99999")


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
