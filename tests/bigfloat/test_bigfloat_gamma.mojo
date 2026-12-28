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
Tests `gamma()`, `lgamma()` and `digamma()` of `BigFloat`, and the tables
under them.

The three tables of results come from mpmath at 3000 bits, rounded in exact
integers. They hold ordinary arguments, and the ones a deciding loop cannot
settle: next to an integer, next to a pole, and next to a zero of `lgamma` or
`digamma`.

The other tests need no reference: the recurrence, the reflection formula, and
each kernel against itself at a larger width.
"""

from std import testing
from std.testing import assert_equal, assert_true

from decimo.bigfloat.arithmetics import add, divide, multiply, subtract
from decimo.bigfloat.bernoulli import BernoulliTable, bernoulli_table
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.constants import (
    euler_gamma_at_width,
    ln_two_pi_at_width,
    pi,
)
from decimo.bigfloat.exponential import exp, ln
from decimo.bigfloat.gamma import (
    GAMMA_SLACK,
    digamma,
    digamma_at_width,
    gamma,
    gamma_at_width,
    lgamma,
    lgamma_at_width,
)
from decimo.bigfloat.trigonometric import sin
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


def test_gamma_against_the_table() raises:
    """Every mode, against mpmath."""
    var rows: List[_Row] = [
        _Row(0, 1, 1, 53, 7982422502469482, -52, True),
        _Row(3, 1, 1, 62, 3831562801185351674, -60, False),
        _Row(0, -1, 1, 53, -7982422502469482, -51, True),
        _Row(-3, -1, 1, 62, 2491124005342095310, -63, True),
        _Row(0, 1, 3, 1, 1, 2, True),
        _Row(100, 1, 1, 62, 3130853766821582469, 460, False),
        _Row(1, 1, 200, 53, 9007199254740991, -53, True),
        _Row(1, -1, 200, 53, 4503599627370496, -52, False),
        _Row(3, 1, 100, 24, 8388608, -22, False),
        _Row(3, -1, 100, 24, 16777215, -23, True),
        _Row(0, 1, 300, 53, 9007199254740991, 247, True),
        _Row(0, -1, 300, 53, -4503599627370496, 248, False),
        _Row(0, 3, 300, 53, 6004799503160661, 246, False),
        _Row(-1, 1, 90, 24, -8388608, 67, False),
        _Row(-2, 1, 90, 24, 8388608, 66, False),
        _Row(-2, -1, 90, 24, -16777215, 65, True),
        _Row(-3, 1, 90, 24, -11184810, 64, True),
        _Row(26, 0, 0, 11, 1642, 73, False),
        _Row(1073741824, 1, 3, 53, 5925580484799395, 30663172653, False),
    ]
    for row in rows:
        for mode in _modes():
            row.check(gamma(row.argument(), row.precision, mode), mode, "gamma")


def test_lgamma_against_the_table() raises:
    """Every mode, against mpmath."""
    var rows: List[_Row] = [
        _Row(0, 1, 1, 53, 5155405087351229, -53, False),
        _Row(1, 1, 2, 53, -7081232094244673, -56, False),
        _Row(1, 1, 1, 62, -4456078052614677146, -65, False),
        _Row(-2, -1, 1, 53, -8105573781147413, -57, True),
        _Row(-3, -1, 1, 62, -3018363913605198027, -61, True),
        _Row(1, 1, 30, 53, -5199096499826559, -83, False),
        _Row(1, 1, 80, 53, -5199096506725912, -133, True),
        _Row(1, -1, 80, 53, 5199096506725912, -133, True),
        _Row(2, 1, 80, 53, 7616205496030158, -134, False),
        _Row(1, 1, 500, 53, -5199096506725912, -553, True),
        _Row(2, -1, 500, 53, -7616205496030158, -554, False),
        _Row(3, 0, 0, 53, 6243314768165359, -53, False),
        _Row(0, 1, 300, 53, 7316384493943780, -45, False),
        _Row(0, -1, 300, 53, 7316384493943780, -45, False),
        _Row(1152921504606846976, 0, 0, 53, 5712370106799696, 13, False),
        _Row(100, 1, 1, 62, 3255521930738274247, -53, True),
        _Row(-1, 1, 90, 24, 16353393, -18, True),
    ]
    for row in rows:
        for mode in _modes():
            row.check(
                lgamma(row.argument(), row.precision, mode), mode, "lgamma"
            )


def test_digamma_against_the_table() raises:
    """Every mode, against mpmath."""
    var rows: List[_Row] = [
        _Row(1, 0, 0, 53, -5199096506725912, -53, True),
        _Row(0, 1, 1, 62, -4527545867022497631, -61, True),
        _Row(10, 0, 0, 53, 5070496060525717, -51, False),
        _Row(0, -1, 1, 53, 5258759462805642, -57, False),
        _Row(-3, -1, 2, 62, 2574632749369671400, -59, True),
        _Row(1, 1, 1, 53, 5258759462805642, -57, False),
        _Row(0, 1, 300, 53, -4503599627370496, 248, False),
        _Row(0, -1, 300, 53, 9007199254740991, 247, True),
        _Row(0, 3, 300, 53, -6004799503160661, 246, False),
        _Row(-1, 1, 90, 24, -16777215, 66, True),
        _Row(-1, -1, 90, 24, 8388608, 67, False),
        _Row(-7, 1, 90, 24, -16777215, 66, True),
        _Row(-7, -1, 90, 1, 1, 90, False),
        _Row(-1000000007, -1, 120, 53, 4503599627370496, 68, False),
        _Row(-7, 3, 90, 24, -11184810, 65, True),
        _Row(1000000007, 1, 7, 53, 5833080770655010, -48, True),
        _Row(1152921504606846976, 0, 0, 53, 5853107595155024, -47, False),
        _Row(-100, 1, 1, 62, 2654702271777761697, -59, False),
        _Row(0, 1, 20, 53, -4503602106486161, -32, True),
        _Row(0, 1, 35, 53, -4503599627446152, -17, True),
        _Row(0, -1, 35, 53, 9007199254589678, -18, False),
        _Row(0, 1, 100000, 53, -4503599627370496, 99948, False),
        _Row(0, -1, 100000, 53, 9007199254740991, 99947, True),
    ]
    for row in rows:
        for mode in _modes():
            row.check(
                digamma(row.argument(), row.precision, mode), mode, "digamma"
            )


def test_digamma_of_an_integer_and_a_half() raises:
    """`psi(n)` is `1 + 1/2 + ... + 1/(n - 1)` less Euler's constant."""
    var sum = BigFloat.zero(300)
    for n in range(1, 60):
        _assert_within(
            digamma(BigFloat.from_int(n, 20), 200),
            subtract(sum, euler_gamma_at_width(300), 300),
            190,
            1,
            "digamma of an integer",
        )
        sum = add(
            sum,
            divide(BigFloat.from_int(1, 1), BigFloat.from_int(n, 20), 300),
            300,
        )
    # The reflection formula has nothing to add half way between two poles.
    for n in range(1, 10):
        var x = BigFloat.from_int(2 * n - 1, 20).scaleb(-1)
        assert_true(
            digamma(subtract(BigFloat.from_int(1, 1), x, 60), 100)
            == digamma(x, 100)
        )


def test_digamma_next_to_its_zeros() raises:
    """The positive zero, and the one between -1 and 0."""
    var zeros = [
        "1.46163214496836234126265954232572132846819620400644635129599",
        "-0.50408300826445540925826930453330249895538518236857984517727",
    ]
    for text in zeros:
        for bits in [20, 60, 150]:
            var x = BigFloat(text, bits)
            var value = digamma(x, 100)
            assert_true(value.logb() < BigInt(6 - bits))
            _assert_within(value, digamma(x, 900), 99, 1, "digamma at a zero")


def test_long_arguments_next_to_a_zero() raises:
    """A few bits of a result that is as small as the argument is long."""
    for start in ["1.4616321449683623", "-2.4570247382208006"]:
        var log = start.startswith("-")
        # The secant method, until the value is below `2^-6300`.
        var a = BigFloat(start, 6400)
        var b = a + BigFloat("1e-16", 6400)
        var at_a = a.lgamma() if log else a.digamma()
        var at_b = b.lgamma() if log else b.digamma()
        while at_b.logb() > BigInt(-6300):
            var next = b - at_b * (b - a) / (at_b - at_a)
            a = b.copy()
            at_a = at_b.copy()
            b = next.copy()
            at_b = b.lgamma() if log else b.digamma()
        var x = BigFloat.from_rounded_parts(
            b.significand, b.exponent, 6000, b.sign
        )
        var more = lgamma(x, 200) if log else digamma(x, 200)
        assert_true(more.logb() < BigInt(-5980))
        for width in [1, 24, 53]:
            var few = lgamma(x, width) if log else digamma(x, width)
            _assert_within(few, more, width, 1, "next to the zero at " + start)


def test_digamma_special_values() raises:
    """Zeros, poles, infinities and a NaN."""
    var zero = BigFloat.zero(20)
    var infinity = BigFloat.infinity(20, False)
    assert_true(digamma(zero, 53).is_infinite() and digamma(zero, 53).sign)
    assert_true(digamma(-zero, 53).is_infinite())
    assert_true(not digamma(-zero, 53).sign)
    assert_true(digamma(infinity, 53).is_infinite())
    assert_true(not digamma(infinity, 53).sign)
    assert_true(digamma(-infinity, 53).is_nan())
    assert_true(digamma(BigFloat.nan(20), 53).is_nan())
    assert_true(digamma(BigFloat.from_int(-3, 20), 53).is_nan())
    # Far out it is the logarithm.
    var huge = BigFloat.power_of_two(Int.max)
    assert_true(digamma(huge, 53) == ln(huge, 53))
    assert_true(
        digamma(BigFloat.power_of_two(Int.min + 1), 53)
        == -BigFloat.power_of_two(Int.max)
    )
    # Its leading bit is above `Int.max`.
    huge = BigFloat(
        significand=BigInt(3), exponent=Int.max, precision=2, sign=False
    )
    assert_true(digamma(huge, 53) == ln(huge, 53))
    with testing.assert_raises(contains="OverflowError"):
        _ = lgamma(huge, 53)


def test_gamma_of_an_integer_is_a_factorial() raises:
    """Exact where it fits, in every mode, and rounded once where not."""
    for n in range(1, 60):
        var factorial = BigInt(n - 1).factorial()
        for mode in _modes():
            assert_true(
                gamma(BigFloat.from_int(n), 300, mode)
                == BigFloat.from_bigint_exactly(factorial)
            )
            for precision in [1, 2, 11, 53]:
                assert_true(
                    gamma(BigFloat.from_int(n), precision, mode)
                    == BigFloat.from_bigint(factorial, precision, mode),
                    String(n) + " at " + String(precision),
                )


def test_poles_and_special_values() raises:
    """The same answers as C gives."""
    var nan = BigFloat.nan(53)
    var up = BigFloat.infinity(53, False)
    var down = BigFloat.infinity(53, True)
    assert_true(gamma(nan, 53).is_nan())
    assert_true(gamma(down, 53).is_nan())
    assert_true(gamma(up, 53) == up)
    assert_true(gamma(BigFloat.zero(53, False), 53) == up)
    assert_true(gamma(BigFloat.zero(53, True), 53) == down)
    assert_true(gamma(BigFloat.from_int(-4), 53).is_nan())
    assert_true(gamma(BigFloat.from_int(-1).scaleb(200), 53).is_nan())

    assert_true(lgamma(nan, 53).is_nan())
    assert_true(lgamma(down, 53) == up)
    assert_true(lgamma(up, 53) == up)
    assert_true(lgamma(BigFloat.zero(53, True), 53) == up)
    assert_true(lgamma(BigFloat.from_int(-4), 53) == up)
    for n in [1, 2]:
        var zero = lgamma(BigFloat.from_int(n), 53)
        assert_true(zero.is_zero() and not zero.sign)


def test_a_result_out_of_range_raises() raises:
    """Too large and too small both raise, without using much memory."""
    for text in ["1e18", "2e17", "-200000000000000000.5"]:
        with testing.assert_raises(contains="OverflowError"):
            _ = gamma(BigFloat(text, 80), 53)
    with testing.assert_raises(contains="OverflowError"):
        _ = gamma(BigFloat.power_of_two(1 << 60), 53)
    # The logarithm of the same values is an ordinary number.
    assert_true(lgamma(BigFloat("1e18", 80), 53) > BigFloat("4e19", 53))


def test_recurrence_and_reflection() raises:
    """`gamma(x + 1) = x gamma(x)`, and the product with `gamma(1 - x)`."""
    var one = BigFloat.from_int(1)
    for text in ["0.3", "1.7", "12.25", "-0.6", "-7.1", "345.125", "1e-9"]:
        for width in [53, 300, 1100]:
            var x = BigFloat(text, 60)
            var wide = width + 80
            var value = gamma(x, wide)
            _assert_within(
                gamma(add(x, one, wide), wide),
                multiply(x, value, wide),
                width,
                1,
                "gamma(x + 1) for x = " + text,
            )
            _assert_within(
                multiply(value, gamma(subtract(one, x, wide), wide), wide),
                divide(pi(wide), sin(multiply(pi(wide), x, wide), wide), wide),
                width,
                1,
                "the reflection for x = " + text,
            )
            _assert_within(
                lgamma(x, wide),
                ln(abs(value), wide),
                width,
                1,
                "lgamma for x = " + text,
            )


def test_next_to_a_zero_of_lgamma() raises:
    """The digits survive however much the parts cancel.

    `-2.4570247...` is a zero, given here to 60, 200 and 400 bits. The result
    is compared with the logarithm of `gamma`, which does not cancel.
    """
    var root = BigFloat(-2.5)
    # Newton's method on `gamma(x) + 1`, with a difference for the slope.
    # `gamma` is -1 there.
    var wide = 1000
    var step = BigFloat.power_of_two(-300)
    var one = BigFloat.from_int(1)
    for _ in range(12):
        var value = gamma(root, wide)
        var slope = divide(
            subtract(gamma(add(root, step, wide), wide), value, wide),
            step,
            wide,
        )
        root = subtract(root, divide(add(value, one, wide), slope, wide), wide)
    for bits in [60, 200, 400]:
        var x = BigFloat.from_rounded_parts(
            root.significand, root.exponent, bits, root.sign
        )
        var expected = ln(abs(gamma(x, wide)), wide - bits)
        assert_true(expected.exponent + expected.precision < 8 - bits)
        _assert_within(lgamma(x, 200), expected, 199, 1, "lgamma at a zero")


def test_the_kernels_keep_to_their_bound() raises:
    """Each kernel against itself 200 bits wider."""
    for text in ["0.7", "1.0001", "2.9999", "-3.3", "41.5", "1e6", "1e-3"]:
        for width in [2, 20, 64, 257, 1000, 3000]:
            var x = BigFloat(text, 90)
            _assert_within(
                gamma_at_width(x, width),
                gamma_at_width(x, width + 200),
                width,
                GAMMA_SLACK // 2,
                "gamma_at_width of " + text,
            )
            _assert_within(
                lgamma_at_width(x, width),
                lgamma_at_width(x, width + 200),
                width,
                GAMMA_SLACK // 2,
                "lgamma_at_width of " + text,
            )
            _assert_within(
                digamma_at_width(x, width),
                digamma_at_width(x, width + 200),
                width,
                GAMMA_SLACK // 2,
                "digamma_at_width of " + text,
            )


def test_bernoulli_numbers() raises:
    """The first few, the irregular one, and a table built longer."""
    var numerators = [1, 1, 1, 1, 5, 691, 7, 3617, 43867, 174611, 854513]
    var denominators = [6, 30, 42, 30, 66, 2730, 6, 510, 798, 330, 138]
    var table = bernoulli_table(1)
    for k in range(len(numerators)):
        assert_true(table[].numerator[k] == BigInt(numerators[k]))
        assert_true(table[].denominator[k] == BigInt(denominators[k]))
    var longer = bernoulli_table(100)
    assert_true(longer[].count() >= 100)
    # What was handed out before is not changed by a longer table.
    assert_true(table[].numerator[10] == longer[].numerator[10])
    var alone = BernoulliTable(1)
    assert_equal(alone.count(), 1)
    assert_true(alone.numerator[0] == BigInt(1))


def test_the_two_constants() raises:
    """Euler's constant and the logarithm of `2 pi`, to forty digits."""
    assert_equal(
        String(euler_gamma_at_width(160).to_bigdecimal_rounded(40)),
        "0.5772156649015328606065120900824024310422",
    )
    assert_equal(
        String(ln_two_pi_at_width(160).to_bigdecimal_rounded(40)),
        "1.837877066409345483560659472811235279723",
    )
    for width in [1, 7, 64, 700, 2500]:
        _assert_within(
            euler_gamma_at_width(width),
            euler_gamma_at_width(width + 3000),
            width,
            2,
            "Euler's constant",
        )


def test_the_methods() raises:
    """The methods give what the functions give."""
    var x = BigFloat("0.3", 80)
    assert_true(x.gamma() == gamma(x, 80))
    assert_true(x.gamma(40) == gamma(x, 40))
    assert_true(x.lgamma() == lgamma(x, 80))
    assert_true(
        x.lgamma(40, RoundingMode.ROUND_UP)
        == lgamma(x, 40, RoundingMode.ROUND_UP)
    )
    assert_true(x.digamma() == digamma(x, 80))
    assert_true(
        x.digamma(40, RoundingMode.ROUND_UP)
        == digamma(x, 40, RoundingMode.ROUND_UP)
    )


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
