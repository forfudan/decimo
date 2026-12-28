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
Tests `erf()` and `erfc()` of `BigFloat`.

The two tables of results come from mpmath at 6000 bits, rounded in exact
integers. They hold ordinary arguments, and the ones a deciding loop cannot
settle, where the result is next to 1, 2 or -1.

The other tests need no reference: the two functions against each other, and
each kernel against itself at a larger width.
"""

from std import testing
from std.testing import assert_equal, assert_true

from decimo.bigfloat.arithmetics import add, divide, multiply, subtract
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.erf import (
    ERF_SLACK,
    erf,
    erf_at_width,
    erfc,
    erfc_at_width,
)
from decimo.bigint.bigint import BigInt
from decimo.rounding_mode import RoundingMode


@fieldwise_init
struct _Row(Copyable):
    """One result: `x = whole + part * 2^-places`, and what it rounds to."""

    var whole: Int
    var part: Int
    var places: Int
    var precision: Int
    var significand: Int
    """The result rounded toward zero, with its sign."""
    var exponent: Int
    var nearest_is_away: Bool
    """Whether the nearest modes take the neighbour further from zero."""

    def argument(self) raises -> BigFloat:
        """The argument, exactly."""
        return BigFloat.from_bigint_exactly(
            (BigInt(self.whole) << self.places) + BigInt(self.part)
        ).scaleb(-self.places)

    def check(
        self, value: BigFloat, mode: RoundingMode, function: String
    ) raises:
        """Asserts that `value` is this row's result under `mode`."""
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
            away = self.nearest_is_away
        var significand = self.significand
        if away:
            significand += -1 if negative else 1
        var expected = BigFloat.from_int(significand, 63).scaleb(self.exponent)
        assert_equal(value.precision, self.precision)
        assert_true(
            value == expected,
            function
            + " of "
            + String(self.whole)
            + " + "
            + String(self.part)
            + " * 2^-"
            + String(self.places)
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


def test_erf_against_the_table() raises:
    """Every mode, against mpmath."""
    var rows: List[_Row] = [
        _Row(0, 1, 1, 53, 4688246111530450, -53, False),
        _Row(1, 0, 0, 62, 3886271464563873165, -62, True),
        _Row(-1, -1, 2, 53, -8312745347431936, -53, True),
        _Row(3, 0, 0, 24, 16776845, -24, False),
        _Row(0, 1, 300, 53, 5081767996463981, -352, False),
        _Row(0, -1, 300, 53, -5081767996463981, -352, False),
        _Row(4, 1, 1, 24, 16777215, -24, True),
        _Row(5, 1, 2, 62, 4611686018426866307, -62, True),
        _Row(-6, 0, 0, 53, -9007199254740991, -53, True),
        _Row(7, 0, 0, 24, 16777215, -24, True),
        _Row(-7, 0, 0, 62, -4611686018427387903, -62, True),
        _Row(12, 0, 0, 53, 9007199254740991, -53, True),
        _Row(-30, 0, 0, 53, -9007199254740991, -53, True),
        _Row(0, 5, 20, 62, 3252331517712298065, -79, False),
        _Row(6, 0, 0, 62, 4611686018427387804, -62, True),
        _Row(-5, -1, 1, 53, -9007199254740925, -53, True),
    ]
    for row in rows:
        for mode in _modes():
            row.check(erf(row.argument(), row.precision, mode), mode, "erf")


def test_erfc_against_the_table() raises:
    """Every mode, against mpmath."""
    var rows: List[_Row] = [
        _Row(0, 1, 1, 53, 8637906286421083, -54, True),
        _Row(1, 0, 0, 62, 2901658215454058953, -64, False),
        _Row(-1, -1, 2, 53, 8659972301086464, -52, False),
        _Row(3, 0, 0, 24, 12144379, -39, False),
        _Row(0, 1, 60, 53, 9007199254740991, -53, True),
        _Row(0, -1, 60, 53, 4503599627370496, -52, False),
        _Row(0, 1, 300, 53, 9007199254740991, -53, True),
        _Row(0, -1, 300, 53, 4503599627370496, -52, False),
        _Row(5, 1, 2, 62, 4588008128492418169, -105, False),
        _Row(6, 1, 3, 53, 6014266210463585, -110, False),
        _Row(7, 0, 0, 24, 13259072, -98, True),
        _Row(-7, 0, 0, 62, 4611686018427387903, -61, True),
        _Row(12, 0, 0, 53, 8040668893890399, -265, False),
        _Row(-12, 0, 0, 53, 9007199254740991, -52, True),
        _Row(-3, 0, 0, 11, 2047, -10, True),
        _Row(30, 0, 0, 62, 4130505763407024401, -1366, False),
        _Row(0, 3, 56, 53, 9007199254740991, -53, True),
        _Row(0, 1, 46, 53, 9007199254740847, -53, True),
        _Row(0, -1, 46, 53, 4503599627370568, -52, False),
        _Row(2000000001, 0, 0, 11, 1831, -5770780169326633837, False),
        _Row(0, 1, 100000, 53, 9007199254740991, -53, True),
        _Row(0, -1, 100000, 53, 4503599627370496, -52, False),
        _Row(-1099511627776, 0, 0, 53, 9007199254740991, -52, True),
    ]
    for row in rows:
        for mode in _modes():
            row.check(erfc(row.argument(), row.precision, mode), mode, "erfc")


def test_special_values() raises:
    """Zeros, infinities and a NaN, as in C."""
    var zero = BigFloat.zero(20)
    var infinity = BigFloat.infinity(20, False)
    var one = BigFloat.from_int(1, 53)
    assert_true(erf(zero, 53).is_zero() and not erf(zero, 53).sign)
    assert_true(erf(-zero, 53).is_zero() and erf(-zero, 53).sign)
    assert_true(erf(infinity, 53) == one)
    assert_true(erf(-infinity, 53) == -one)
    assert_true(erf(BigFloat.nan(20), 53).is_nan())
    assert_true(erfc(zero, 53) == one)
    assert_true(erfc(infinity, 53).is_zero())
    assert_true(erfc(-infinity, 53) == BigFloat.from_int(2, 53))
    assert_true(erfc(BigFloat.nan(20), 53).is_nan())
    with testing.assert_raises(contains="ValueError"):
        _ = erf(one, 0)


def test_a_huge_argument() raises:
    """`erf` is next to one, and `erfc` runs out of exponents."""
    var huge = BigFloat.power_of_two(Int.max)
    var below = BigFloat.from_int((1 << 53) - 1, 53).scaleb(-53)
    assert_true(erf(huge, 53) == BigFloat.from_int(1, 53))
    assert_true(erf(huge, 53, RoundingMode.ROUND_DOWN) == below)
    assert_true(erf(-huge, 53, RoundingMode.ROUND_CEILING) == -below)
    assert_true(erfc(-huge, 53) == BigFloat.from_int(2, 53))
    # The smallest exponent is `-2^63`, and `x^2 / ln 2` is below it from
    # about 2.5285E+9 on.
    assert_true(not erfc(BigFloat("2528000000", 53), 53).is_zero())
    for x in [BigFloat("2529000000", 53), BigFloat("4e9", 53), huge.copy()]:
        with testing.assert_raises(contains="OverflowError"):
            _ = erfc(x, 53)


def test_the_two_add_up_to_one() raises:
    """`erf(x) + erfc(x)` is one, on both sides of the switch of series."""
    var one = BigFloat.from_int(1, 300)
    for text in ["1e-9", "0.4", "-0.9", "1.7", "5", "9.1", "9.3", "9.5", "11"]:
        var x = BigFloat(text, 90)
        _assert_within(
            subtract(one, erf(x, 400), 400), erfc(x, 200), 150, 1, "1 - erf"
        )
        assert_true(erf(-x, 200) == -erf(x, 200))


def test_the_kernels_keep_to_their_bound() raises:
    """Each kernel against itself at more than twice the width."""
    for text in ["1e-30", "0.01", "0.7", "-2.3", "3.1", "6.6", "14.2", "45.6"]:
        for width in [2, 20, 64, 257, 1000, 3000]:
            var x = BigFloat(text, 90)
            _assert_within(
                erf_at_width(x, width),
                erf_at_width(x, 2 * width + 200),
                width,
                ERF_SLACK // 2,
                "erf_at_width of " + text,
            )
            _assert_within(
                erfc_at_width(x, width),
                erfc_at_width(x, 2 * width + 200),
                width,
                ERF_SLACK // 2,
                "erfc_at_width of " + text,
            )


def test_the_methods() raises:
    """The methods give what the functions give."""
    var x = BigFloat("0.3", 80)
    assert_true(x.erf() == erf(x, 80))
    assert_true(
        x.erf(40, RoundingMode.ROUND_UP) == erf(x, 40, RoundingMode.ROUND_UP)
    )
    assert_true(x.erfc() == erfc(x, 80))
    assert_true(
        x.erfc(40, RoundingMode.ROUND_UP) == erfc(x, 40, RoundingMode.ROUND_UP)
    )


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
