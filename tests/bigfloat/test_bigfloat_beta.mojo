# ===----------------------------------------------------------------------=== #
# Copyright 2025-2026 Yuhao Zhu
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
# ===----------------------------------------------------------------------=== #


"""
Tests `beta()` of `BigFloat`.

The results in the table come from mpmath, or from exact fractions where the
value is rational or extremely close to it. Most rows are ones that the
deciding loop cannot settle, or that the kernel takes in its own way: small
integers, arguments next to one or two integers, and very large arguments.

The other tests need no reference: the recurrence, the symmetry, and the
kernel against itself at a larger width.
"""

from std import testing
from std.testing import assert_equal, assert_true

from decimo.bigfloat.arithmetics import add, divide, multiply, subtract
from decimo.bigfloat.beta import (
    BETA_SLACK,
    BetaArguments,
    _as_scaled,
    beta,
    beta_at_width,
)
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.constants import euler_gamma_at_width
from decimo.bigfloat.exponential import ln_at_width
from decimo.bigint.bigint import BigInt
from decimo.rounding_mode import RoundingMode


@fieldwise_init
struct _Row(Copyable):
    """One result: two arguments `m * 2^e`, and what `beta` rounds to."""

    var a: String
    var a_exponent: Int
    var b: String
    var b_exponent: Int
    var precision: Int
    var significand: Int
    """The result rounded toward zero, with its sign."""
    var exponent: Int
    var nearest: String
    """`exact`, or whether the nearest modes take this value (`below`) or its
    neighbour further from zero (`above`)."""

    def check(self, mode: RoundingMode) raises:
        """Asserts that `beta` gives this row under `mode`, both ways round."""
        var a = _float(self.a, self.a_exponent)
        var b = _float(self.b, self.b_exponent)
        var negative = self.significand < 0
        var away = (
            mode == RoundingMode.ROUND_UP
            or (mode == RoundingMode.ROUND_CEILING and not negative)
            or (mode == RoundingMode.ROUND_FLOOR and negative)
        )
        if (
            mode == RoundingMode.ROUND_HALF_UP
            or mode == RoundingMode.ROUND_HALF_DOWN
            or mode == RoundingMode.ROUND_HALF_EVEN
        ):
            away = self.nearest == "above"
        var significand = self.significand
        if away and self.nearest != "exact":
            significand += -1 if negative else 1
        var expected = BigFloat.from_int(significand, 63).scaleb(self.exponent)
        for value in [
            beta(a, b, self.precision, mode),
            beta(b, a, self.precision, mode),
        ]:
            assert_equal(value.precision, self.precision)
            assert_true(
                value == expected,
                "beta of "
                + self.a
                + " * 2^"
                + String(self.a_exponent)
                + " and "
                + self.b
                + " * 2^"
                + String(self.b_exponent)
                + " under "
                + String(mode)
                + " gave "
                + String(value.significand)
                + " * 2^"
                + String(value.exponent),
            )


def _float(significand: String, exponent: Int) raises -> BigFloat:
    """The value `significand * 2^exponent`, exactly."""
    return BigFloat.from_bigint_exactly(BigInt(significand)).scaleb(exponent)


def _modes() -> List[RoundingMode]:
    """All seven of them."""
    return [
        RoundingMode.ROUND_DOWN,
        RoundingMode.ROUND_UP,
        RoundingMode.ROUND_CEILING,
        RoundingMode.ROUND_FLOOR,
        RoundingMode.ROUND_HALF_UP,
        RoundingMode.ROUND_HALF_DOWN,
        RoundingMode.ROUND_HALF_EVEN,
    ]


def _assert_within(
    left: BigFloat, right: BigFloat, width: Int, units: Int, what: String
) raises:
    """Asserts that two values agree to `units` in the last of `width` bits."""
    var difference = abs(subtract(left, right, width + 8))
    if difference.is_zero():
        return
    var unit = BigFloat.power_of_two(left.exponent + left.precision - width)
    assert_true(
        difference <= multiply(BigFloat.from_int(units, 53), unit, 53),
        what + " is off by " + String(divide(difference, unit, 20)) + " units",
    )


def test_beta_against_the_table() raises:
    """Every mode, against mpmath and exact fractions."""
    var rows: List[_Row] = [
        _Row("2", 0, "3", 0, 53, 6004799503160661, -56, "below"),
        _Row("1", -1, "1", -1, 62, 3622009729038561421, -60, "below"),
        _Row("-1", -1, "2", 0, 24, -8388608, -21, "exact"),
        _Row("-1", 0, "1", 0, 53, -4503599627370496, -52, "exact"),
        _Row("-2", 0, "2", 0, 53, 4503599627370496, -53, "exact"),
        _Row("-3", -1, "-9", -2, 53, -8655993363153052, -49, "below"),
        _Row("5", -1, "-29", -2, 53, -7207479062860956, -59, "above"),
        _Row("1", 60, "1", 0, 53, 4503599627370496, -112, "exact"),
        _Row("7", 0, "5", -1, 53, 4625145915721185, -59, "above"),
        _Row("3", -2, "1", -1, 1, 1, 1, "below"),
        _Row("100000", 0, "200001", -1, 53, 4569408127084497, -200059, "above"),
        _Row("1", 60, "5", -1, 53, 5986816876852111, -202, "above"),
        _Row(
            "1", 58, "1", 57, 53, 5848606778819954, -397021130502113149, "above"
        ),
        _Row(
            "1",
            62,
            "1",
            61,
            53,
            5388447041734232,
            -6352338088033809197,
            "above",
        ),
        _Row(
            "401734511064747568885638331914704996553866831655904592122945",
            -140,
            "2503155504993241601315571986085849",
            -54,
            53,
            7874487502698418,
            -388748960808819159,
            "below",
        ),
        _Row(
            "3",
            45,
            "-70368744177665",
            -1,
            53,
            -6289793617926061,
            96928986938918,
            "below",
        ),
        _Row("-70368744177665", -1, "-140737488355331", -1, 53, 0, 0, "exact"),
        _Row("70368744177665", -1, "-140737488355331", -1, 53, 0, 0, "exact"),
        _Row(
            "1606938044258990275541962092341162602522202993782792835301377",
            -200,
            "1",
            -2,
            53,
            9007199254740991,
            -51,
            "above",
        ),
        _Row(
            "1606938044258990275541962092341162602522202993782792835301377",
            -200,
            "1",
            2,
            53,
            9007199254740991,
            -55,
            "above",
        ),
        _Row(
            "3213876088517980551083924184682325205044405987565585670602753",
            -200,
            "-1",
            -1,
            53,
            -4503599627370496,
            -50,
            "below",
        ),
        _Row("1", -200, "5", -1, 53, 9007199254740991, 147, "above"),
        _Row(
            "-1606938044258990275541962092341162602522202993782792835301375",
            -200,
            "9",
            -3,
            53,
            -4503599627370496,
            145,
            "below",
        ),
        _Row(
            "-3213876088517980551083924184682325205044405987565585670602751",
            -200,
            "1",
            -1,
            53,
            6755399441055744,
            146,
            "below",
        ),
        _Row("1", -300, "1", -300, 53, 9007199254740991, 248, "above"),
        _Row("1", -300, "-1", -301, 53, -4503599627370496, 248, "below"),
        _Row("-1", -300, "-1", -300, 53, -9007199254740991, 248, "above"),
        _Row(
            "2037035976334486086268445688409378161051468393665936250636140449354381299763336706183397377",
            -300,
            "2037035976334486086268445688409378161051468393665936250636140449354381299763336706183397375",
            -300,
            53,
            4503599627370496,
            -52,
            "below",
        ),
        _Row(
            "2037035976334486086268445688409378161051468393665936250636140449354381299763336706183397377",
            -300,
            "4074071952668972172536891376818756322102936787331872501272280898708762599526673412366794749",
            -300,
            53,
            4503599627370496,
            -53,
            "below",
        ),
        _Row(
            "-4149515568880992958512407863691161151012446232242436899995657329690652811412908146399707048947103794288197886611300789182395151075411775307886874834113963687061181803401509523685377",
            -599,
            "4149515568880992958512407863691161151012446232242436899995657329690652811412908146399707048947103794288197886611300789182395151075411775307886874834113963687061181803401509523685375",
            -600,
            53,
            -6755399441055743,
            -53,
            "above",
        ),
        _Row(
            "-2037035976334486086268445688409378161051468393665936250636140449354381299763336706183397375",
            -300,
            "3",
            0,
            53,
            -4503599627370496,
            249,
            "below",
        ),
        _Row(
            "-4074071952668972172536891376818756322102936787331872501272280898708762599526673412366794751",
            -300,
            "-2037035976334486086268445688409378161051468393665936250636140449354381299763336706183397379",
            -300,
            24,
            8388608,
            278,
            "below",
        ),
        _Row("1", -400, "1", -100, 53, 4503599627370496, 348, "below"),
        _Row("3", -300, "-3", -301, 53, -6004799503160661, 246, "below"),
        _Row("1", -100000, "1", -1000, 53, 4503599627370496, 99948, "below"),
        _Row("1", -100000, "-1", -1000, 53, 9007199254740991, 99947, "above"),
        _Row("2", 0, "1", 100000, 53, 9007199254740991, -200053, "above"),
        _Row("2", 0, "-1", 100000, 53, 4503599627370496, -200052, "below"),
        _Row("3", 0, "1", 100000, 53, 9007199254740991, -300052, "above"),
        _Row("1", 0, "1", 100000, 53, 4503599627370496, -100052, "exact"),
        _Row(
            "-1361129467683753853853498429727072845823",
            -130,
            "1",
            -1000,
            53,
            4503599627370496,
            948,
            "below",
        ),
        _Row(
            "-1361129467683753853853498429727072845823",
            -130,
            "1",
            -100000,
            53,
            4503599627370496,
            99948,
            "below",
        ),
        _Row("1", -100000, "1", -10, 53, 4503599627370496, 99948, "below"),
        _Row("1", -100000, "5", -1, 53, 9007199254740991, 99947, "above"),
        _Row("1", -100000, "1", 100000, 53, 9007199254740991, 99947, "above"),
        _Row("1", -100000, "1", -100000, 53, 9007199254740991, 99948, "above"),
        _Row("1", 100000, "-1", 100000, 53, 4503599627370496, -100052, "exact"),
        _Row("2", 0, "1", 2097152, 53, 9007199254740991, -4194357, "above"),
        _Row("2", 0, "-1", 2097152, 53, 4503599627370496, -4194356, "below"),
        _Row("3", 0, "-1", 2097152, 53, -4503599627370496, -6291507, "below"),
    ]
    for row in rows:
        for mode in _modes():
            row.check(mode)


def test_special_values() raises:
    """Zeros, poles, infinities and a NaN."""
    var zero = BigFloat.zero(20)
    var infinity = BigFloat.infinity(20, False)
    var one = BigFloat.from_int(1, 20)
    var half = BigFloat("0.5", 20)
    var minus_two = BigFloat.from_int(-2, 20)

    # Only the sum is a pole of `gamma`.
    assert_true(beta(half, BigFloat("-2.5", 20), 53).is_zero())
    assert_true(beta(-half, half, 53).is_zero())
    # An argument is.
    assert_true(beta(minus_two, half, 53).is_nan())
    assert_true(beta(minus_two, BigFloat.from_int(3, 20), 53).is_nan())
    assert_true(beta(minus_two, minus_two, 53).is_nan())
    var far = BigFloat.power_of_two(1 << 60)
    assert_true(beta(-far, half, 53).is_nan())
    assert_true(beta(-far, add(far, far, 53), 53).is_nan())
    # A zero.
    for other in [one.copy(), half.copy(), -half]:
        assert_true(beta(zero, other, 53) == infinity)
        assert_true(beta(other, -zero, 53) == -infinity)
    assert_true(beta(zero, zero, 53) == infinity)
    assert_true(beta(-zero, -zero, 53) == -infinity)
    assert_true(beta(zero, -zero, 53).is_nan())
    assert_true(beta(zero, minus_two, 53).is_nan())
    # An infinity.
    assert_true(beta(infinity, half, 53).is_zero())
    assert_true(beta(infinity, infinity, 53).is_zero())
    assert_true(beta(-half, infinity, 53) == infinity)
    assert_true(beta(BigFloat("-1.5", 20), infinity, 53) == -infinity)
    assert_true(beta(infinity, zero, 53).is_nan())
    assert_true(beta(infinity, minus_two, 53).is_nan())
    assert_true(beta(infinity, -infinity, 53).is_nan())
    assert_true(beta(-infinity, half, 53).is_nan())
    assert_true(beta(-infinity, one, 53).is_zero())
    assert_true(beta(BigFloat.nan(20), one, 53).is_nan())
    with testing.assert_raises(contains="ValueError"):
        _ = beta(one, half, 0)


def test_the_ends_of_the_exponent_range() raises:
    """Arguments whose products would leave the range."""
    var tiny = BigFloat.power_of_two(-(1 << 62))
    var below = BigFloat.from_int((1 << 53) - 1, 53)
    assert_true(
        beta(tiny, tiny, 53, RoundingMode.ROUND_DOWN)
        == below.scaleb((1 << 62) + 1 - 53)
    )
    var huge = BigFloat.power_of_two(Int.max - 100)
    assert_true(
        beta(huge, BigFloat.from_int(1, 1), 53)
        == BigFloat.power_of_two(100 - Int.max)
    )
    assert_true(
        beta(huge, BigFloat.power_of_two(-(1 << 61)), 53)
        == BigFloat.power_of_two(1 << 61)
    )
    for other in ["2", "1.5", "1e30"]:
        with testing.assert_raises(contains="OverflowError"):
            _ = beta(huge, BigFloat(other, 53), 53)


def test_the_recurrence() raises:
    """`beta(a, b)` is `beta(a + 1, b) + beta(a, b + 1)`."""
    var one = BigFloat.from_int(1, 1)
    for text in ["0.3 0.4", "-0.7 5.2", "-3.4 -8.1", "12.5 -20.3", "1e13 2.7"]:
        var parts = text.split(" ")
        var a = BigFloat(String(parts[0]), 80)
        var b = BigFloat(String(parts[1]), 80)
        var sum = add(
            beta(add(a, one, 200), b, 300),
            beta(a, add(b, one, 200), 300),
            300,
        )
        _assert_within(beta(a, b, 300), sum, 200, 1, "beta of " + text)


def test_the_kernel_keeps_to_its_bound() raises:
    """The kernel against itself at more than twice the width."""
    var texts = [
        "1e-20",
        "0.7",
        "-0.4",
        "-6.71",
        "55.2",
        "1e13",
        "-1e13",
        "1e17",
        "3e25",
    ]
    for i in range(len(texts)):
        for j in range(i, len(texts) - 1):
            var arguments = BetaArguments[2](
                _as_scaled(BigFloat(texts[i], 100)),
                _as_scaled(BigFloat(texts[j], 100)),
            )
            if arguments.is_at_a_pole() or arguments.is_a_zero():
                continue
            for width in [2, 64, 700]:
                _assert_within(
                    beta_at_width(arguments, width),
                    beta_at_width(arguments, 2 * width + 200),
                    width,
                    BETA_SLACK // 2,
                    "beta_at_width of " + texts[i] + " and " + texts[j],
                )


def test_corrections_that_cancel() raises:
    """Arguments chosen so that the first corrections to a fraction cancel."""
    var one = BigFloat.from_int(1, 1)
    # `beta(2 + u, b)` is `b^-2 (1 + u (psi(2) - ln b) - 1/b + ...)`.
    var b = BigFloat.power_of_two(200)
    var slope = subtract(
        subtract(one, euler_gamma_at_width(900), 900), ln_at_width(b, 900), 900
    )
    var u = divide(one, multiply(b, slope, 900), 800)
    # `beta(1 + v, 2 - 3 v)` has no correction of the first order in `v`.
    var v = BigFloat.power_of_two(-300)
    var thrice = BigFloat.from_int(-3, 2)
    # The rest of the first order is far below the second, on either side.
    for change in [
        one.copy(),
        add(one, BigFloat.power_of_two(-400), 600),
        subtract(one, BigFloat.power_of_two(-400), 600),
    ]:
        var a = add(BigFloat.from_int(2, 2), multiply(u, change, 1500), 2000)
        var c = add(one, multiply(v, change, 600), 1000)
        var d = add(BigFloat.from_int(2, 2), multiply(v, thrice, 2), 1000)
        for pair in [(a.copy(), b.copy()), (c.copy(), d.copy())]:
            var wide = beta(pair[0], pair[1], 3000)
            for mode in _modes():
                assert_true(
                    beta(pair[0], pair[1], 53, mode)
                    == BigFloat.from_rounded_parts(
                        wide.significand, wide.exponent, 53, False, mode
                    )
                )


def test_the_methods() raises:
    """The methods give what the function gives."""
    var x = BigFloat("0.3", 80)
    var y = BigFloat("2.6", 70)
    assert_true(x.beta(other=y) == beta(x, y, 80))
    assert_true(
        x.beta(40, RoundingMode.ROUND_UP, other=y)
        == beta(x, y, 40, RoundingMode.ROUND_UP)
    )


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
