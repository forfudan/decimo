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
Tests `zeta()` of `BigFloat`.

The results in the table come from mpmath, at far more bits. They hold ordinary
arguments, and the ones a deciding loop cannot settle: next to zero, next to the
pole at one, and large ones, where the result is next to one.

The other tests need no reference: the value at the even integers, the
reflection formula, and the kernel against itself at a larger width.
"""

from std import testing
from std.testing import assert_equal, assert_true

from decimo.bigfloat.arithmetics import add, divide, multiply, subtract
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.constants import pi
from decimo.bigfloat.gamma import gamma
from decimo.bigfloat.power import power
from decimo.bigfloat.trigonometric import cos
from decimo.bigfloat.zeta import ZETA_SLACK, _zeta_kernel, zeta
from decimo.bigint.bigint import BigInt
from decimo.rounding_mode import RoundingMode


@fieldwise_init
struct _Row(Copyable):
    """One result: the argument `m * 2^e`, and what `zeta` rounds to."""

    var argument: String
    var argument_exponent: Int
    var precision: Int
    var significand: Int
    """The result rounded toward zero, with its sign."""
    var exponent: Int
    var nearest: String
    """`exact`, or whether the nearest modes take this value (`below`) or its
    neighbour further from zero (`above`)."""

    def check(self, mode: RoundingMode) raises:
        """Asserts that `zeta` gives this row under `mode`."""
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
        var value = zeta(
            BigFloat.from_bigint_exactly(BigInt(self.argument)).scaleb(
                self.argument_exponent
            ),
            self.precision,
            mode,
        )
        assert_equal(value.precision, self.precision)
        assert_true(
            value == BigFloat.from_int(significand, 63).scaleb(self.exponent),
            "zeta of "
            + self.argument
            + " * 2^"
            + String(self.argument_exponent)
            + " under "
            + String(mode)
            + " gave "
            + String(value),
        )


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


def test_zeta_against_the_table() raises:
    """Every mode, against mpmath."""
    var rows: List[_Row] = [
        _Row("2", 0, 53, 7408124450506707, -52, "below"),
        _Row("3", 0, 62, 2771754506827612784, -61, "below"),
        _Row("1", -1, 53, -6576852021703678, -52, "above"),
        _Row("5", -1, 53, 6041521511877499, -52, "below"),
        _Row("-1", 0, 53, -6004799503160661, -56, "below"),
        _Row("-3", 0, 53, 4803839602528529, -59, "below"),
        _Row("-1", -1, 53, -7489890602747784, -55, "above"),
        _Row("-5", -1, 62, 2513753687344270707, -68, "below"),
        _Row("0", 0, 53, -4503599627370496, -53, "exact"),
        _Row("-4", 0, 53, 0, 0, "exact"),
        _Row("-2001", -1, 53, -5975842346111451, 5827, "above"),
        _Row("41", 0, 24, 8388608, -23, "below"),
        _Row("53", 0, 53, 4503599627370496, -52, "above"),
        _Row("56", 0, 53, 4503599627370496, -52, "below"),
        _Row("57", 0, 53, 4503599627370496, -52, "below"),
        _Row("58", 0, 53, 4503599627370496, -52, "below"),
        _Row("90", 0, 53, 4503599627370496, -52, "below"),
        _Row("12", 0, 1, 1, 0, "below"),
        _Row("1", -3, 53, -5699536124395714, -53, "below"),
        _Row("1", -50, 53, -4503599627370503, -53, "below"),
        _Row("1", -300, 53, -4503599627370496, -53, "below"),
        _Row("-1", -300, 53, -9007199254740991, -54, "above"),
        _Row("3", -300, 53, -4503599627370496, -53, "below"),
        _Row(
            "1606938044258990275541962092341162602522202993782792835301377",
            -200,
            53,
            4503599627370496,
            148,
            "below",
        ),
        _Row(
            "1606938044258990275541962092341162602522202993782792835301375",
            -200,
            53,
            -9007199254740991,
            147,
            "above",
        ),
        _Row(
            "1606938044258990275541962092341162602522202993782792835301379",
            -200,
            53,
            6004799503160661,
            146,
            "below",
        ),
        _Row("1073741825", -30, 53, 4503599629791513, -22, "above"),
        _Row(
            "-3213876088517980551083924184682325205044405987565585670602753",
            -200,
            53,
            8776170231179934,
            -258,
            "above",
        ),
        _Row(
            "-3213876088517980551083924184682325205044405987565585670602751",
            -200,
            53,
            -8776170231179934,
            -258,
            "above",
        ),
        _Row(
            "-4820814132776970826625886277023487807566608981348378505904127",
            -200,
            24,
            8947848,
            -30,
            "above",
        ),
        _Row(
            "-9641628265553941653251772554046975615133217962696757011808261",
            -200,
            53,
            8502448985700496,
            -258,
            "above",
        ),
        _Row(
            "42391158275216203514294433201",
            -93,
            53,
            4797746836493568,
            -52,
            "below",
        ),
        _Row("35184372088835", -45, 53, 6004799503160956, -9, "above"),
        _Row("-91", -1, 53, -5354782458424321, 14, "below"),
        _Row("-1", -50, 53, -9007199254740977, -54, "below"),
    ]
    for row in rows:
        for mode in _modes():
            row.check(mode)


def test_special_values() raises:
    """Zeros, the pole, infinities and a NaN."""
    var one = BigFloat.from_int(1, 20)
    var infinity = BigFloat.infinity(20, False)
    assert_true(zeta(one, 53) == infinity)
    assert_true(zeta(infinity, 53) == one)
    assert_true(zeta(infinity, 53, RoundingMode.ROUND_UP) == one)
    assert_true(zeta(-infinity, 53).is_nan())
    assert_true(zeta(BigFloat.nan(20), 53).is_nan())
    assert_true(zeta(-BigFloat.zero(20), 53) == BigFloat("-0.5", 20))
    assert_true(zeta(-BigFloat.power_of_two(Int.max), 53).is_zero())
    with testing.assert_raises(contains="ValueError"):
        _ = zeta(one, 0)


def test_the_ends_of_the_exponent_range() raises:
    """The largest and the smallest arguments."""
    var up = RoundingMode.ROUND_UP
    var next = BigFloat.from_int((1 << 52) + 1, 53)
    assert_true(
        zeta(BigFloat.power_of_two(Int.max), 53, up) == next.scaleb(-52)
    )
    assert_true(
        zeta(BigFloat.power_of_two(Int.min), 53, up) == -next.scaleb(-53)
    )
    for text in ["-1e18", "-1e30"]:
        # Not an integer, so not a zero.
        var x = add(BigFloat(text, 200), BigFloat("0.5", 1), 200)
        with testing.assert_raises(contains="OverflowError"):
            _ = zeta(x, 53)


def test_long_arguments() raises:
    """Arguments with far more bits than the result, answered at once."""
    var one = BigFloat.from_int(1, 1)
    var down = RoundingMode.ROUND_DOWN
    var tiny = BigFloat.power_of_two(-200000)
    var above = add(one, tiny, 200002)
    assert_true(zeta(above, 53, down) == BigFloat.power_of_two(200000))
    var below = subtract(one, tiny, 200002)
    assert_true(zeta(below, 53) == -BigFloat.power_of_two(200000))
    assert_true(
        zeta(below, 53, down)
        == -BigFloat.from_int((1 << 53) - 1, 53).scaleb(200000 - 53)
    )


def test_high_precisions() raises:
    """Integers of a size where few powers are needed, and many bits."""
    for item in [(217, 1024), (183, 856), (357, 2048), (365, 2048)]:
        var s = BigFloat.from_int(item[0], 10)
        var wide = zeta(s, item[1] + 500)
        assert_true(
            zeta(s, item[1])
            == BigFloat.from_rounded_parts(
                wide.significand, wide.exponent, item[1], False
            ),
            "zeta of " + String(item[0]),
        )
    for width in [40, 100, 333, 856, 1024]:
        for s in range(2, width + 20):
            _ = _zeta_kernel(BigFloat.from_int(s, 12), width)


def test_the_even_integers() raises:
    """`zeta(2)` is `pi^2 / 6`, `zeta(4)` is `pi^4 / 90`, and so on."""
    var numerators = [1, 1, 1, 1, 1, 691]
    var denominators = [6, 90, 945, 9450, 93555, 638512875]
    var square = multiply(pi(600), pi(600), 600)
    var product = BigFloat.from_int(1, 1)
    for i in range(len(numerators)):
        product = multiply(product, square, 600)
        var expected = divide(
            multiply(product, BigFloat.from_int(numerators[i], 53), 600),
            BigFloat.from_int(denominators[i], 53),
            600,
        )
        _assert_within(
            zeta(BigFloat.from_int(2 * i + 2, 10), 500),
            expected,
            499,
            1,
            "zeta of an even integer",
        )


def test_the_reflection_formula() raises:
    """`zeta(1 - t)` is `2 (2 pi)^(-t) cos(pi t / 2) gamma(t) zeta(t)`."""
    var one = BigFloat.from_int(1, 1)
    for text in ["0.3", "0.5", "1.7", "3.9", "24.6"]:
        var t = BigFloat(text, 100)
        var turn = pi(400)
        var right = multiply(
            power(add(turn, turn, 400), -t, 400),
            cos(multiply(turn, t, 400).scaleb(-1), 400),
            400,
        )
        right = multiply(right, gamma(t, 400), 400)
        right = multiply(right, zeta(t, 400), 400).scaleb(1)
        _assert_within(
            zeta(subtract(one, t, 200), 300),
            right,
            299,
            1,
            "zeta of 1 - " + text,
        )


def test_the_kernel_keeps_to_its_bound() raises:
    """The kernel against itself at more than twice the width."""
    for text in [
        "1e-9",
        "0.7",
        "0.99999",
        "1.00001",
        "3",
        "7.3",
        "61",
        "150.2",
        "-0.001",
        "-0.4",
        "-1",
        "-2.00001",
        "-55.2",
        "-3001.3",
        "-10000000000001.3",
    ]:
        var s = BigFloat(text, 100)
        for width in [2, 64, 200, 900]:
            _assert_within(
                _zeta_kernel(s, width),
                _zeta_kernel(s, 2 * width + 200),
                width,
                ZETA_SLACK // 2,
                "the kernel at " + text,
            )


def test_the_methods() raises:
    """The methods give what the function gives."""
    var x = BigFloat("2.6", 80)
    assert_true(x.zeta() == zeta(x, 80))
    assert_true(
        x.zeta(40, RoundingMode.ROUND_UP) == zeta(x, 40, RoundingMode.ROUND_UP)
    )


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
