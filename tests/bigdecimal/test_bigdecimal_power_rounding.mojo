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
Tests that `BigDecimal`'s power rounds in the mode it was asked for.

An integer power used to be computed by `power()` -- which rounds to the
precision it was given -- and then rounded again, which is a rounding of an
already rounded value and leaves every mode with the same answer. `7 ** 31`
at fifteen digits ended in `846` in all seven modes, where truncation has to
end in `845`.

The expectations are exact. Each one is `base ** exponent` as a rational,
rounded to the precision asked for by a short program working in
`fractions.Fraction`, so the table holds the correctly rounded answer rather
than a transcription of a decimal one. The comparison is of values and not of
representations, because a trailing zero may sit in the coefficient or in the
scale without changing what the number is; the representation is pinned
separately, below, where it is part of the answer.
"""

from std import testing
from std.testing import assert_equal

from decimo.bigdecimal.bigdecimal import BigDecimal
import decimo.bigdecimal.exponential as bigdecimal_exponential
from decimo.biguint.biguint import BigUInt
from decimo.rounding_mode import RoundingMode


def _modes() -> List[RoundingMode]:
    """The seven modes, in the order the tables index them."""
    return [
        RoundingMode.ROUND_DOWN,
        RoundingMode.ROUND_UP,
        RoundingMode.ROUND_CEILING,
        RoundingMode.ROUND_FLOOR,
        RoundingMode.ROUND_HALF_UP,
        RoundingMode.ROUND_HALF_DOWN,
        RoundingMode.ROUND_HALF_EVEN,
    ]


def _same_value(
    got: BigDecimal, coefficient: BigUInt, scale: Int, negative: Bool
) raises -> Bool:
    """Whether a result is the value the table says, whatever its scale.

    Args:
        got: The result.
        coefficient: The expected coefficient.
        scale: The expected scale.
        negative: The expected sign.

    Returns:
        True when the two are the same number.

    Raises:
        Error: Propagated from the arithmetic.
    """
    if got.coefficient.is_zero() and coefficient.is_zero():
        return True
    if got.sign != negative:
        return False
    var left = got.coefficient.copy()
    var right = coefficient.copy()
    if got.scale < scale:
        left = left.multiply_by_power_of_ten(scale - got.scale)
    elif scale < got.scale:
        right = right.multiply_by_power_of_ten(got.scale - scale)
    return left == right


def test_an_integer_power_rounds_in_the_mode_asked_for() raises:
    """Twenty integer powers in all seven modes, against exact rationals.

    The bases cover both signs, values above and below one, and coefficients
    with and without a scale; the exponents cover both signs and reach fifty,
    where the exact power is far longer than any of these precisions keeps.
    """
    var modes = _modes()
    # base exponent precision mode expected_coefficient expected_scale negative
    var cases = [
        "3 50 20 0 71789798769185258877 -4 0",
        "3 50 20 1 71789798769185258878 -4 0",
        "3 50 20 2 71789798769185258878 -4 0",
        "3 50 20 3 71789798769185258877 -4 0",
        "3 50 20 4 71789798769185258877 -4 0",
        "3 50 20 5 71789798769185258877 -4 0",
        "3 50 20 6 71789798769185258877 -4 0",
        "7 31 15 0 157775382034845 -12 0",
        "7 31 15 1 157775382034846 -12 0",
        "7 31 15 2 157775382034846 -12 0",
        "7 31 15 3 157775382034845 -12 0",
        "7 31 15 4 157775382034846 -12 0",
        "7 31 15 5 157775382034846 -12 0",
        "7 31 15 6 157775382034846 -12 0",
        "2 -7 1 0 7 3 0",
        "2 -7 1 1 8 3 0",
        "2 -7 1 2 8 3 0",
        "2 -7 1 3 7 3 0",
        "2 -7 1 4 8 3 0",
        "2 -7 1 5 8 3 0",
        "2 -7 1 6 8 3 0",
        "2 10 20 0 10240000000000000000 16 0",
        "2 10 20 1 10240000000000000000 16 0",
        "2 10 20 2 10240000000000000000 16 0",
        "2 10 20 3 10240000000000000000 16 0",
        "2 10 20 4 10240000000000000000 16 0",
        "2 10 20 5 10240000000000000000 16 0",
        "2 10 20 6 10240000000000000000 16 0",
        "5 3 2 0 12 -1 0",
        "5 3 2 1 13 -1 0",
        "5 3 2 2 13 -1 0",
        "5 3 2 3 12 -1 0",
        "5 3 2 4 13 -1 0",
        "5 3 2 5 12 -1 0",
        "5 3 2 6 12 -1 0",
        "3 -5 20 0 41152263374485596707 22 0",
        "3 -5 20 1 41152263374485596708 22 0",
        "3 -5 20 2 41152263374485596708 22 0",
        "3 -5 20 3 41152263374485596707 22 0",
        "3 -5 20 4 41152263374485596708 22 0",
        "3 -5 20 5 41152263374485596708 22 0",
        "3 -5 20 6 41152263374485596708 22 0",
        "1.5 17 5 0 98526 2 0",
        "1.5 17 5 1 98527 2 0",
        "1.5 17 5 2 98527 2 0",
        "1.5 17 5 3 98526 2 0",
        "1.5 17 5 4 98526 2 0",
        "1.5 17 5 5 98526 2 0",
        "1.5 17 5 6 98526 2 0",
        "-3 31 15 0 617673396283947 0 1",
        "-3 31 15 1 617673396283947 0 1",
        "-3 31 15 2 617673396283947 0 1",
        "-3 31 15 3 617673396283947 0 1",
        "-3 31 15 4 617673396283947 0 1",
        "-3 31 15 5 617673396283947 0 1",
        "-3 31 15 6 617673396283947 0 1",
        "-1.5 7 3 0 170 1 1",
        "-1.5 7 3 1 171 1 1",
        "-1.5 7 3 2 170 1 1",
        "-1.5 7 3 3 171 1 1",
        "-1.5 7 3 4 171 1 1",
        "-1.5 7 3 5 171 1 1",
        "-1.5 7 3 6 171 1 1",
        "0.5 -10 5 0 10240 1 0",
        "0.5 -10 5 1 10240 1 0",
        "0.5 -10 5 2 10240 1 0",
        "0.5 -10 5 3 10240 1 0",
        "0.5 -10 5 4 10240 1 0",
        "0.5 -10 5 5 10240 1 0",
        "0.5 -10 5 6 10240 1 0",
        "123.456 5 10 0 2867880216 -1 0",
        "123.456 5 10 1 2867880217 -1 0",
        "123.456 5 10 2 2867880217 -1 0",
        "123.456 5 10 3 2867880216 -1 0",
        "123.456 5 10 4 2867880217 -1 0",
        "123.456 5 10 5 2867880217 -1 0",
        "123.456 5 10 6 2867880217 -1 0",
        "9.99 11 8 0 98905483 -3 0",
        "9.99 11 8 1 98905484 -3 0",
        "9.99 11 8 2 98905484 -3 0",
        "9.99 11 8 3 98905483 -3 0",
        "9.99 11 8 4 98905484 -3 0",
        "9.99 11 8 5 98905484 -3 0",
        "9.99 11 8 6 98905484 -3 0",
        "10 2 20 0 10000000000000000000 17 0",
        "10 2 20 1 10000000000000000000 17 0",
        "10 2 20 2 10000000000000000000 17 0",
        "10 2 20 3 10000000000000000000 17 0",
        "10 2 20 4 10000000000000000000 17 0",
        "10 2 20 5 10000000000000000000 17 0",
        "10 2 20 6 10000000000000000000 17 0",
        "0.0625 -3 6 0 409600 2 0",
        "0.0625 -3 6 1 409600 2 0",
        "0.0625 -3 6 2 409600 2 0",
        "0.0625 -3 6 3 409600 2 0",
        "0.0625 -3 6 4 409600 2 0",
        "0.0625 -3 6 5 409600 2 0",
        "0.0625 -3 6 6 409600 2 0",
        "2.5 13 12 0 149011611938 6 0",
        "2.5 13 12 1 149011611939 6 0",
        "2.5 13 12 2 149011611939 6 0",
        "2.5 13 12 3 149011611938 6 0",
        "2.5 13 12 4 149011611938 6 0",
        "2.5 13 12 5 149011611938 6 0",
        "2.5 13 12 6 149011611938 6 0",
        "-0.25 5 4 0 9765 7 1",
        "-0.25 5 4 1 9766 7 1",
        "-0.25 5 4 2 9765 7 1",
        "-0.25 5 4 3 9766 7 1",
        "-0.25 5 4 4 9766 7 1",
        "-0.25 5 4 5 9766 7 1",
        "-0.25 5 4 6 9766 7 1",
        "1.25 8 3 0 596 2 0",
        "1.25 8 3 1 597 2 0",
        "1.25 8 3 2 597 2 0",
        "1.25 8 3 3 596 2 0",
        "1.25 8 3 4 596 2 0",
        "1.25 8 3 5 596 2 0",
        "1.25 8 3 6 596 2 0",
        "0.8 -9 7 0 7450580 6 0",
        "0.8 -9 7 1 7450581 6 0",
        "0.8 -9 7 2 7450581 6 0",
        "0.8 -9 7 3 7450580 6 0",
        "0.8 -9 7 4 7450581 6 0",
        "0.8 -9 7 5 7450581 6 0",
        "0.8 -9 7 6 7450581 6 0",
        "7 -3 2 0 29 4 0",
        "7 -3 2 1 30 4 0",
        "7 -3 2 2 30 4 0",
        "7 -3 2 3 29 4 0",
        "7 -3 2 4 29 4 0",
        "7 -3 2 5 29 4 0",
        "7 -3 2 6 29 4 0",
        "1.0001 200 28 0 1020200319893934137968089116 27 0",
        "1.0001 200 28 1 1020200319893934137968089117 27 0",
        "1.0001 200 28 2 1020200319893934137968089117 27 0",
        "1.0001 200 28 3 1020200319893934137968089116 27 0",
        "1.0001 200 28 4 1020200319893934137968089116 27 0",
        "1.0001 200 28 5 1020200319893934137968089116 27 0",
        "1.0001 200 28 6 1020200319893934137968089116 27 0",
    ]
    for row in cases:
        var field = row.split(" ")
        var got = bigdecimal_exponential.power_rounded(
            BigDecimal(String(field[0])),
            BigDecimal(String(field[1])),
            Int(String(field[2])),
            modes[Int(String(field[3]))],
        )
        assert_equal(
            _same_value(
                got,
                BigUInt(String(field[4])),
                Int(String(field[5])),
                field[6] == "1",
            ),
            True,
            String("case ") + row + String(", got ") + String(got),
        )


def test_an_exact_power_keeps_the_shape_it_had() raises:
    """An exact answer arrives with the scale the multiplication gives it.

    A scale is part of what a `BigDecimal` is, so `10 ** 2` is `100` and not
    `1E+2`, and an exact power has to be built from the coefficient as it
    came rather than from a normalized one.
    """
    var modes = _modes()
    for index in range(7):
        assert_equal(
            String(
                bigdecimal_exponential.power_rounded(
                    BigDecimal("10"), BigDecimal("2"), 20, modes[index]
                )
            ),
            "100",
            "10 ** 2 is one hundred, with the scale it was built with",
        )
        assert_equal(
            String(
                bigdecimal_exponential.power_rounded(
                    BigDecimal("2"), BigDecimal("10"), 20, modes[index]
                )
            ),
            "1024",
            "2 ** 10 is exact in every mode",
        )


def test_a_power_of_ten_is_answered_however_large() raises:
    """`10 ** 400` is one digit and a scale, so no length declines it.

    The exact value is representable, which is the one thing the deciding
    loop cannot settle on, so it has to be formed rather than decided -- and
    the count that decides whether to form it has to ignore the zeros in the
    coefficient, or a power of ten looks as long as its exponent.
    """
    var modes = _modes()
    for index in range(7):
        var got = bigdecimal_exponential.power_rounded(
            BigDecimal("10"), BigDecimal("400"), 20, modes[index]
        )
        assert_equal(
            _same_value(got, BigUInt("1"), -400, False),
            True,
            String("10 ** 400 in mode ") + String(index),
        )


def test_a_tie_is_broken_by_the_mode() raises:
    """`5 ** 3` is `125`, the midpoint of `120` and `130` at two digits.

    A midpoint is the other value the deciding loop cannot settle on, and it
    is where the half modes part company: to even gives `120`, up gives
    `130`, down gives `120`.
    """
    assert_equal(
        _same_value(
            bigdecimal_exponential.power_rounded(
                BigDecimal("5"),
                BigDecimal("3"),
                2,
                RoundingMode.ROUND_HALF_EVEN,
            ),
            BigUInt("12"),
            -1,
            False,
        ),
        True,
        "half to even takes 125 down to 120",
    )
    assert_equal(
        _same_value(
            bigdecimal_exponential.power_rounded(
                BigDecimal("5"), BigDecimal("3"), 2, RoundingMode.ROUND_HALF_UP
            ),
            BigUInt("13"),
            -1,
            False,
        ),
        True,
        "half up takes 125 to 130",
    )


def test_a_fractional_exponent_with_an_exact_answer() raises:
    """`4 ** 0.5` is two, and the loop could never settle on it.

    An exact answer is not confined to whole exponents. `4 ** 0.5` is two,
    `16 ** 0.25` is two, `32 ** 0.2` is two, `0.25 ** -0.5` is two. Every
    directed mode has to return those, and before they were recognized the
    deciding loop widened to its limit and raised instead -- of 1856 swept
    cases, 172 raised.

    The exponent is `p / q` in lowest terms, so the answer is the `q`-th root
    of the base raised to `p`, and the root is exact or the answer is not.
    These rows include the bases where it is not, so that a root is not
    claimed where there is none.
    """
    var modes = _modes()
    # base exponent precision mode expected_coefficient expected_scale negative
    var cases = [
        "4 0.5 2 0 20 1 0",
        "4 0.5 2 1 20 1 0",
        "4 0.5 2 2 20 1 0",
        "4 0.5 2 3 20 1 0",
        "4 0.5 2 4 20 1 0",
        "4 0.5 2 5 20 1 0",
        "4 0.5 2 6 20 1 0",
        "4 0.5 20 0 20000000000000000000 19 0",
        "4 0.5 20 1 20000000000000000000 19 0",
        "4 0.5 20 2 20000000000000000000 19 0",
        "4 0.5 20 3 20000000000000000000 19 0",
        "4 0.5 20 4 20000000000000000000 19 0",
        "4 0.5 20 5 20000000000000000000 19 0",
        "4 0.5 20 6 20000000000000000000 19 0",
        "4 0.5 28 0 2000000000000000000000000000 27 0",
        "4 0.5 28 1 2000000000000000000000000000 27 0",
        "4 0.5 28 2 2000000000000000000000000000 27 0",
        "4 0.5 28 3 2000000000000000000000000000 27 0",
        "4 0.5 28 4 2000000000000000000000000000 27 0",
        "4 0.5 28 5 2000000000000000000000000000 27 0",
        "4 0.5 28 6 2000000000000000000000000000 27 0",
        "16 0.25 2 0 20 1 0",
        "16 0.25 2 1 20 1 0",
        "16 0.25 2 2 20 1 0",
        "16 0.25 2 3 20 1 0",
        "16 0.25 2 4 20 1 0",
        "16 0.25 2 5 20 1 0",
        "16 0.25 2 6 20 1 0",
        "16 0.25 20 0 20000000000000000000 19 0",
        "16 0.25 20 1 20000000000000000000 19 0",
        "16 0.25 20 2 20000000000000000000 19 0",
        "16 0.25 20 3 20000000000000000000 19 0",
        "16 0.25 20 4 20000000000000000000 19 0",
        "16 0.25 20 5 20000000000000000000 19 0",
        "16 0.25 20 6 20000000000000000000 19 0",
        "16 0.25 28 0 2000000000000000000000000000 27 0",
        "16 0.25 28 1 2000000000000000000000000000 27 0",
        "16 0.25 28 2 2000000000000000000000000000 27 0",
        "16 0.25 28 3 2000000000000000000000000000 27 0",
        "16 0.25 28 4 2000000000000000000000000000 27 0",
        "16 0.25 28 5 2000000000000000000000000000 27 0",
        "16 0.25 28 6 2000000000000000000000000000 27 0",
        "16 0.5 2 0 40 1 0",
        "16 0.5 2 1 40 1 0",
        "16 0.5 2 2 40 1 0",
        "16 0.5 2 3 40 1 0",
        "16 0.5 2 4 40 1 0",
        "16 0.5 2 5 40 1 0",
        "16 0.5 2 6 40 1 0",
        "16 0.5 20 0 40000000000000000000 19 0",
        "16 0.5 20 1 40000000000000000000 19 0",
        "16 0.5 20 2 40000000000000000000 19 0",
        "16 0.5 20 3 40000000000000000000 19 0",
        "16 0.5 20 4 40000000000000000000 19 0",
        "16 0.5 20 5 40000000000000000000 19 0",
        "16 0.5 20 6 40000000000000000000 19 0",
        "16 0.5 28 0 4000000000000000000000000000 27 0",
        "16 0.5 28 1 4000000000000000000000000000 27 0",
        "16 0.5 28 2 4000000000000000000000000000 27 0",
        "16 0.5 28 3 4000000000000000000000000000 27 0",
        "16 0.5 28 4 4000000000000000000000000000 27 0",
        "16 0.5 28 5 4000000000000000000000000000 27 0",
        "16 0.5 28 6 4000000000000000000000000000 27 0",
        "32 0.2 2 0 20 1 0",
        "32 0.2 2 1 20 1 0",
        "32 0.2 2 2 20 1 0",
        "32 0.2 2 3 20 1 0",
        "32 0.2 2 4 20 1 0",
        "32 0.2 2 5 20 1 0",
        "32 0.2 2 6 20 1 0",
        "32 0.2 20 0 20000000000000000000 19 0",
        "32 0.2 20 1 20000000000000000000 19 0",
        "32 0.2 20 2 20000000000000000000 19 0",
        "32 0.2 20 3 20000000000000000000 19 0",
        "32 0.2 20 4 20000000000000000000 19 0",
        "32 0.2 20 5 20000000000000000000 19 0",
        "32 0.2 20 6 20000000000000000000 19 0",
        "32 0.2 28 0 2000000000000000000000000000 27 0",
        "32 0.2 28 1 2000000000000000000000000000 27 0",
        "32 0.2 28 2 2000000000000000000000000000 27 0",
        "32 0.2 28 3 2000000000000000000000000000 27 0",
        "32 0.2 28 4 2000000000000000000000000000 27 0",
        "32 0.2 28 5 2000000000000000000000000000 27 0",
        "32 0.2 28 6 2000000000000000000000000000 27 0",
        "1024 0.1 2 0 20 1 0",
        "1024 0.1 2 1 20 1 0",
        "1024 0.1 2 2 20 1 0",
        "1024 0.1 2 3 20 1 0",
        "1024 0.1 2 4 20 1 0",
        "1024 0.1 2 5 20 1 0",
        "1024 0.1 2 6 20 1 0",
        "1024 0.1 20 0 20000000000000000000 19 0",
        "1024 0.1 20 1 20000000000000000000 19 0",
        "1024 0.1 20 2 20000000000000000000 19 0",
        "1024 0.1 20 3 20000000000000000000 19 0",
        "1024 0.1 20 4 20000000000000000000 19 0",
        "1024 0.1 20 5 20000000000000000000 19 0",
        "1024 0.1 20 6 20000000000000000000 19 0",
        "1024 0.1 28 0 2000000000000000000000000000 27 0",
        "1024 0.1 28 1 2000000000000000000000000000 27 0",
        "1024 0.1 28 2 2000000000000000000000000000 27 0",
        "1024 0.1 28 3 2000000000000000000000000000 27 0",
        "1024 0.1 28 4 2000000000000000000000000000 27 0",
        "1024 0.1 28 5 2000000000000000000000000000 27 0",
        "1024 0.1 28 6 2000000000000000000000000000 27 0",
        "100 0.5 2 0 10 0 0",
        "100 0.5 2 1 10 0 0",
        "100 0.5 2 2 10 0 0",
        "100 0.5 2 3 10 0 0",
        "100 0.5 2 4 10 0 0",
        "100 0.5 2 5 10 0 0",
        "100 0.5 2 6 10 0 0",
        "100 0.5 20 0 10000000000000000000 18 0",
        "100 0.5 20 1 10000000000000000000 18 0",
        "100 0.5 20 2 10000000000000000000 18 0",
        "100 0.5 20 3 10000000000000000000 18 0",
        "100 0.5 20 4 10000000000000000000 18 0",
        "100 0.5 20 5 10000000000000000000 18 0",
        "100 0.5 20 6 10000000000000000000 18 0",
        "100 0.5 28 0 1000000000000000000000000000 26 0",
        "100 0.5 28 1 1000000000000000000000000000 26 0",
        "100 0.5 28 2 1000000000000000000000000000 26 0",
        "100 0.5 28 3 1000000000000000000000000000 26 0",
        "100 0.5 28 4 1000000000000000000000000000 26 0",
        "100 0.5 28 5 1000000000000000000000000000 26 0",
        "100 0.5 28 6 1000000000000000000000000000 26 0",
        "0.25 -0.5 2 0 20 1 0",
        "0.25 -0.5 2 1 20 1 0",
        "0.25 -0.5 2 2 20 1 0",
        "0.25 -0.5 2 3 20 1 0",
        "0.25 -0.5 2 4 20 1 0",
        "0.25 -0.5 2 5 20 1 0",
        "0.25 -0.5 2 6 20 1 0",
        "0.25 -0.5 20 0 20000000000000000000 19 0",
        "0.25 -0.5 20 1 20000000000000000000 19 0",
        "0.25 -0.5 20 2 20000000000000000000 19 0",
        "0.25 -0.5 20 3 20000000000000000000 19 0",
        "0.25 -0.5 20 4 20000000000000000000 19 0",
        "0.25 -0.5 20 5 20000000000000000000 19 0",
        "0.25 -0.5 20 6 20000000000000000000 19 0",
        "0.25 -0.5 28 0 2000000000000000000000000000 27 0",
        "0.25 -0.5 28 1 2000000000000000000000000000 27 0",
        "0.25 -0.5 28 2 2000000000000000000000000000 27 0",
        "0.25 -0.5 28 3 2000000000000000000000000000 27 0",
        "0.25 -0.5 28 4 2000000000000000000000000000 27 0",
        "0.25 -0.5 28 5 2000000000000000000000000000 27 0",
        "0.25 -0.5 28 6 2000000000000000000000000000 27 0",
        "256 0.125 2 0 20 1 0",
        "256 0.125 2 1 20 1 0",
        "256 0.125 2 2 20 1 0",
        "256 0.125 2 3 20 1 0",
        "256 0.125 2 4 20 1 0",
        "256 0.125 2 5 20 1 0",
        "256 0.125 2 6 20 1 0",
        "256 0.125 20 0 20000000000000000000 19 0",
        "256 0.125 20 1 20000000000000000000 19 0",
        "256 0.125 20 2 20000000000000000000 19 0",
        "256 0.125 20 3 20000000000000000000 19 0",
        "256 0.125 20 4 20000000000000000000 19 0",
        "256 0.125 20 5 20000000000000000000 19 0",
        "256 0.125 20 6 20000000000000000000 19 0",
        "256 0.125 28 0 2000000000000000000000000000 27 0",
        "256 0.125 28 1 2000000000000000000000000000 27 0",
        "256 0.125 28 2 2000000000000000000000000000 27 0",
        "256 0.125 28 3 2000000000000000000000000000 27 0",
        "256 0.125 28 4 2000000000000000000000000000 27 0",
        "256 0.125 28 5 2000000000000000000000000000 27 0",
        "256 0.125 28 6 2000000000000000000000000000 27 0",
        "729 0.5 2 0 27 0 0",
        "729 0.5 2 1 27 0 0",
        "729 0.5 2 2 27 0 0",
        "729 0.5 2 3 27 0 0",
        "729 0.5 2 4 27 0 0",
        "729 0.5 2 5 27 0 0",
        "729 0.5 2 6 27 0 0",
        "729 0.5 20 0 27000000000000000000 18 0",
        "729 0.5 20 1 27000000000000000000 18 0",
        "729 0.5 20 2 27000000000000000000 18 0",
        "729 0.5 20 3 27000000000000000000 18 0",
        "729 0.5 20 4 27000000000000000000 18 0",
        "729 0.5 20 5 27000000000000000000 18 0",
        "729 0.5 20 6 27000000000000000000 18 0",
        "729 0.5 28 0 2700000000000000000000000000 26 0",
        "729 0.5 28 1 2700000000000000000000000000 26 0",
        "729 0.5 28 2 2700000000000000000000000000 26 0",
        "729 0.5 28 3 2700000000000000000000000000 26 0",
        "729 0.5 28 4 2700000000000000000000000000 26 0",
        "729 0.5 28 5 2700000000000000000000000000 26 0",
        "729 0.5 28 6 2700000000000000000000000000 26 0",
        "15625 0.2 2 0 68 1 0",
        "15625 0.2 2 1 69 1 0",
        "15625 0.2 2 2 69 1 0",
        "15625 0.2 2 3 68 1 0",
        "15625 0.2 2 4 69 1 0",
        "15625 0.2 2 5 69 1 0",
        "15625 0.2 2 6 69 1 0",
        "15625 0.2 20 0 68986483073060741619 19 0",
        "15625 0.2 20 1 68986483073060741620 19 0",
        "15625 0.2 20 2 68986483073060741620 19 0",
        "15625 0.2 20 3 68986483073060741619 19 0",
        "15625 0.2 20 4 68986483073060741620 19 0",
        "15625 0.2 20 5 68986483073060741620 19 0",
        "15625 0.2 20 6 68986483073060741620 19 0",
        "15625 0.2 28 0 6898648307306074161950317321 27 0",
        "15625 0.2 28 1 6898648307306074161950317322 27 0",
        "15625 0.2 28 2 6898648307306074161950317322 27 0",
        "15625 0.2 28 3 6898648307306074161950317321 27 0",
        "15625 0.2 28 4 6898648307306074161950317321 27 0",
        "15625 0.2 28 5 6898648307306074161950317321 27 0",
        "15625 0.2 28 6 6898648307306074161950317321 27 0",
        "4 1.5 2 0 80 1 0",
        "4 1.5 2 1 80 1 0",
        "4 1.5 2 2 80 1 0",
        "4 1.5 2 3 80 1 0",
        "4 1.5 2 4 80 1 0",
        "4 1.5 2 5 80 1 0",
        "4 1.5 2 6 80 1 0",
        "4 1.5 20 0 80000000000000000000 19 0",
        "4 1.5 20 1 80000000000000000000 19 0",
        "4 1.5 20 2 80000000000000000000 19 0",
        "4 1.5 20 3 80000000000000000000 19 0",
        "4 1.5 20 4 80000000000000000000 19 0",
        "4 1.5 20 5 80000000000000000000 19 0",
        "4 1.5 20 6 80000000000000000000 19 0",
        "4 1.5 28 0 8000000000000000000000000000 27 0",
        "4 1.5 28 1 8000000000000000000000000000 27 0",
        "4 1.5 28 2 8000000000000000000000000000 27 0",
        "4 1.5 28 3 8000000000000000000000000000 27 0",
        "4 1.5 28 4 8000000000000000000000000000 27 0",
        "4 1.5 28 5 8000000000000000000000000000 27 0",
        "4 1.5 28 6 8000000000000000000000000000 27 0",
        "4 -0.5 2 0 50 2 0",
        "4 -0.5 2 1 50 2 0",
        "4 -0.5 2 2 50 2 0",
        "4 -0.5 2 3 50 2 0",
        "4 -0.5 2 4 50 2 0",
        "4 -0.5 2 5 50 2 0",
        "4 -0.5 2 6 50 2 0",
        "4 -0.5 20 0 50000000000000000000 20 0",
        "4 -0.5 20 1 50000000000000000000 20 0",
        "4 -0.5 20 2 50000000000000000000 20 0",
        "4 -0.5 20 3 50000000000000000000 20 0",
        "4 -0.5 20 4 50000000000000000000 20 0",
        "4 -0.5 20 5 50000000000000000000 20 0",
        "4 -0.5 20 6 50000000000000000000 20 0",
        "4 -0.5 28 0 5000000000000000000000000000 28 0",
        "4 -0.5 28 1 5000000000000000000000000000 28 0",
        "4 -0.5 28 2 5000000000000000000000000000 28 0",
        "4 -0.5 28 3 5000000000000000000000000000 28 0",
        "4 -0.5 28 4 5000000000000000000000000000 28 0",
        "4 -0.5 28 5 5000000000000000000000000000 28 0",
        "4 -0.5 28 6 5000000000000000000000000000 28 0",
        "16 0.75 2 0 80 1 0",
        "16 0.75 2 1 80 1 0",
        "16 0.75 2 2 80 1 0",
        "16 0.75 2 3 80 1 0",
        "16 0.75 2 4 80 1 0",
        "16 0.75 2 5 80 1 0",
        "16 0.75 2 6 80 1 0",
        "16 0.75 20 0 80000000000000000000 19 0",
        "16 0.75 20 1 80000000000000000000 19 0",
        "16 0.75 20 2 80000000000000000000 19 0",
        "16 0.75 20 3 80000000000000000000 19 0",
        "16 0.75 20 4 80000000000000000000 19 0",
        "16 0.75 20 5 80000000000000000000 19 0",
        "16 0.75 20 6 80000000000000000000 19 0",
        "16 0.75 28 0 8000000000000000000000000000 27 0",
        "16 0.75 28 1 8000000000000000000000000000 27 0",
        "16 0.75 28 2 8000000000000000000000000000 27 0",
        "16 0.75 28 3 8000000000000000000000000000 27 0",
        "16 0.75 28 4 8000000000000000000000000000 27 0",
        "16 0.75 28 5 8000000000000000000000000000 27 0",
        "16 0.75 28 6 8000000000000000000000000000 27 0",
        "390625 0.125 2 0 50 1 0",
        "390625 0.125 2 1 50 1 0",
        "390625 0.125 2 2 50 1 0",
        "390625 0.125 2 3 50 1 0",
        "390625 0.125 2 4 50 1 0",
        "390625 0.125 2 5 50 1 0",
        "390625 0.125 2 6 50 1 0",
        "390625 0.125 20 0 50000000000000000000 19 0",
        "390625 0.125 20 1 50000000000000000000 19 0",
        "390625 0.125 20 2 50000000000000000000 19 0",
        "390625 0.125 20 3 50000000000000000000 19 0",
        "390625 0.125 20 4 50000000000000000000 19 0",
        "390625 0.125 20 5 50000000000000000000 19 0",
        "390625 0.125 20 6 50000000000000000000 19 0",
        "390625 0.125 28 0 5000000000000000000000000000 27 0",
        "390625 0.125 28 1 5000000000000000000000000000 27 0",
        "390625 0.125 28 2 5000000000000000000000000000 27 0",
        "390625 0.125 28 3 5000000000000000000000000000 27 0",
        "390625 0.125 28 4 5000000000000000000000000000 27 0",
        "390625 0.125 28 5 5000000000000000000000000000 27 0",
        "390625 0.125 28 6 5000000000000000000000000000 27 0",
        "2 0.5 2 0 14 1 0",
        "2 0.5 2 1 15 1 0",
        "2 0.5 2 2 15 1 0",
        "2 0.5 2 3 14 1 0",
        "2 0.5 2 4 14 1 0",
        "2 0.5 2 5 14 1 0",
        "2 0.5 2 6 14 1 0",
        "2 0.5 20 0 14142135623730950488 19 0",
        "2 0.5 20 1 14142135623730950489 19 0",
        "2 0.5 20 2 14142135623730950489 19 0",
        "2 0.5 20 3 14142135623730950488 19 0",
        "2 0.5 20 4 14142135623730950488 19 0",
        "2 0.5 20 5 14142135623730950488 19 0",
        "2 0.5 20 6 14142135623730950488 19 0",
        "2 0.5 28 0 1414213562373095048801688724 27 0",
        "2 0.5 28 1 1414213562373095048801688725 27 0",
        "2 0.5 28 2 1414213562373095048801688725 27 0",
        "2 0.5 28 3 1414213562373095048801688724 27 0",
        "2 0.5 28 4 1414213562373095048801688724 27 0",
        "2 0.5 28 5 1414213562373095048801688724 27 0",
        "2 0.5 28 6 1414213562373095048801688724 27 0",
        "3 0.5 2 0 17 1 0",
        "3 0.5 2 1 18 1 0",
        "3 0.5 2 2 18 1 0",
        "3 0.5 2 3 17 1 0",
        "3 0.5 2 4 17 1 0",
        "3 0.5 2 5 17 1 0",
        "3 0.5 2 6 17 1 0",
        "3 0.5 20 0 17320508075688772935 19 0",
        "3 0.5 20 1 17320508075688772936 19 0",
        "3 0.5 20 2 17320508075688772936 19 0",
        "3 0.5 20 3 17320508075688772935 19 0",
        "3 0.5 20 4 17320508075688772935 19 0",
        "3 0.5 20 5 17320508075688772935 19 0",
        "3 0.5 20 6 17320508075688772935 19 0",
        "3 0.5 28 0 1732050807568877293527446341 27 0",
        "3 0.5 28 1 1732050807568877293527446342 27 0",
        "3 0.5 28 2 1732050807568877293527446342 27 0",
        "3 0.5 28 3 1732050807568877293527446341 27 0",
        "3 0.5 28 4 1732050807568877293527446342 27 0",
        "3 0.5 28 5 1732050807568877293527446342 27 0",
        "3 0.5 28 6 1732050807568877293527446342 27 0",
        "10 0.5 2 0 31 1 0",
        "10 0.5 2 1 32 1 0",
        "10 0.5 2 2 32 1 0",
        "10 0.5 2 3 31 1 0",
        "10 0.5 2 4 32 1 0",
        "10 0.5 2 5 32 1 0",
        "10 0.5 2 6 32 1 0",
        "10 0.5 20 0 31622776601683793319 19 0",
        "10 0.5 20 1 31622776601683793320 19 0",
        "10 0.5 20 2 31622776601683793320 19 0",
        "10 0.5 20 3 31622776601683793319 19 0",
        "10 0.5 20 4 31622776601683793320 19 0",
        "10 0.5 20 5 31622776601683793320 19 0",
        "10 0.5 20 6 31622776601683793320 19 0",
        "10 0.5 28 0 3162277660168379331998893544 27 0",
        "10 0.5 28 1 3162277660168379331998893545 27 0",
        "10 0.5 28 2 3162277660168379331998893545 27 0",
        "10 0.5 28 3 3162277660168379331998893544 27 0",
        "10 0.5 28 4 3162277660168379331998893544 27 0",
        "10 0.5 28 5 3162277660168379331998893544 27 0",
        "10 0.5 28 6 3162277660168379331998893544 27 0",
    ]
    for row in cases:
        var field = row.split(" ")
        var got = bigdecimal_exponential.power_rounded(
            BigDecimal(String(field[0])),
            BigDecimal(String(field[1])),
            Int(String(field[2])),
            modes[Int(String(field[3]))],
        )
        assert_equal(
            _same_value(
                got,
                BigUInt(String(field[4])),
                Int(String(field[5])),
                field[6] == "1",
            ),
            True,
            String("case ") + row + String(", got ") + String(got),
        )


def test_a_fractional_exponent_with_many_places() raises:
    """Ten places and more can still have an exact answer, and seven must not
    take long.

    `0.0009765625` is `1 / 1024`. The search for an exact root stopped at nine
    places, so the directed modes raised. With seven to nine it padded the
    base with up to a thousand million zeros.
    """
    var exponent = BigDecimal("0.0009765625")
    for base in [BigDecimal(3), BigDecimal("0.7"), BigDecimal(120)]:
        var power = base.power(4000, exponent=1024)
        for mode in _modes():
            testing.assert_true(
                power.power(5, mode, exponent=exponent) == base, String(base)
            )
    assert_equal(
        String(BigDecimal("2.5") ** BigDecimal("0.1234567")),
        "1.119768793921339077417234885",
    )
    assert_equal(
        String(BigDecimal("2.5") ** BigDecimal("0.123456789")),
        "1.119768885238348127232636764",
    )


def test_a_power_of_ten_near_the_largest_scale() raises:
    """The answer is a power of ten, so every mode gives it."""
    var cases: List[Tuple[String, String, String]] = [
        ("10", "1E+18", "1E+1000000000000000000"),
        ("-10", "1000000000000000001", "-1E+1000000000000000001"),
        ("100", "-1E+18", "1E-2000000000000000000"),
        ("1E+1000000000000000000", "1.55", "1E+1550000000000000000"),
        ("1E-1000000000000000000", "1.21", "1E-1210000000000000000"),
    ]
    for row in cases:
        for mode in _modes():
            testing.assert_true(
                BigDecimal(row[0]).power(5, mode, exponent=BigDecimal(row[1]))
                == BigDecimal(row[2]),
                row[0] + " ** " + row[1],
            )
    with testing.assert_raises(contains="OverflowError"):
        _ = BigDecimal(10) ** BigDecimal("-2305843009213693950.5")


def test_a_logarithm_of_a_value_with_a_leading_one() raises:
    """With 18 decimal places the leading `1` is a word of its own, and the
    value was taken for one."""
    var x = BigDecimal("1.123456789012345678")
    assert_equal(String(x.log10()), "0.05055637301292183506571636691")
    assert_equal(
        String(x.log(base=BigDecimal(3))), "0.1059612677339783544193369890"
    )
    assert_equal(
        String(BigDecimal(3).log(base=x)), "9.437410682085793081194441819"
    )
    assert_equal(String(BigDecimal("1.00").log10()), "0")
    assert_equal(String(BigDecimal("1.00").log(base=BigDecimal(3))), "0")
    with testing.assert_raises(contains="base 1"):
        _ = x.log(base=BigDecimal("1.000"))
    # An exact answer longer than the precision is rounded too.
    assert_equal(
        String(BigDecimal("1E-21").log10(1, RoundingMode.ROUND_FLOOR)), "-3E+1"
    )


def test_a_root_is_not_claimed_where_there_is_none() raises:
    """An exponent that reduces to a root the base does not have.

    `2 ** 0.5` has `q` of two and two is not a perfect square, so the search
    has to come back empty and leave the answer to the series. The test is
    that the two sides of the last place differ: an answer wrongly called
    exact would be the same in every mode.
    """
    var down = bigdecimal_exponential.power_rounded(
        BigDecimal("2"), BigDecimal("0.5"), 20, RoundingMode.ROUND_DOWN
    )
    var up = bigdecimal_exponential.power_rounded(
        BigDecimal("2"), BigDecimal("0.5"), 20, RoundingMode.ROUND_UP
    )
    assert_equal(
        String(down) == String(up),
        False,
        "an irrational root rounds two ways, so it was not called exact",
    )


def test_an_exponent_past_a_thousand_million() raises:
    """Where the squaring's error outgrew the buffer digits.

    `integer_power()` rounds every product down, and a squaring doubles the
    error it is given, so the cost of `log2(n)` squarings is about `n` units
    and not `log2(n)`. Nine buffer digits covered an exponent up to a few
    thousand million and no further; these four were each a unit out in the
    last digit.

    The expectations come from CPython's `decimal` at 240 digits, where the
    argument to `exp` carries more than two hundred spare digits, and were
    confirmed a second way by binary exponentiation of exact `Decimal`
    multiplies at 120 digits, which touches neither `exp` nor `ln`.
    """
    var cases = [
        [
            String("7"),
            String("500000000003"),
            String("10"),
            String("4.610090767E+422549020009"),
        ],
        [
            String("7"),
            String("999999999989"),
            String("10"),
            String("9.135919666E+845098040004"),
        ],
        [
            String("11"),
            String("8765432109871"),
            String("10"),
            String("4.858994556E+9128256881470"),
        ],
        [
            String("3"),
            String("8765432109871"),
            String("16"),
            String("4.672339242320086E+4182173966421"),
        ],
    ]
    for row in cases:
        assert_equal(
            String(
                bigdecimal_exponential.power_rounded(
                    BigDecimal(row[0]),
                    BigDecimal(row[1]),
                    Int(row[2]),
                    RoundingMode.ROUND_HALF_EVEN,
                )
            ),
            row[3],
            row[0] + " ** " + row[1],
        )


def test_the_bound_on_forming_an_exact_power() raises:
    """A power long enough to be worth forming, and one just past it.

    Whether an integer power is formed exactly or put through the deciding
    loop turns on a length, and that length is what lets an exactly
    representable answer be returned at all. Nothing pinned it: halving it
    left the suite green and made `2 ** 100` at thirty-four digits start
    raising instead of answering.

    Two to the hundredth is thirty-one digits, so at thirty-four it is exact
    and every mode has to give it.
    """
    var modes = _modes()
    for index in range(7):
        assert_equal(
            String(
                bigdecimal_exponential.power_rounded(
                    BigDecimal("2"), BigDecimal("100"), 34, modes[index]
                )
            ),
            "1267650600228229401496703205376",
            String("two to the hundredth in mode ") + String(index),
        )
    # And a power of ten keeps the scale it is built with, however long.
    assert_equal(
        _same_value(
            bigdecimal_exponential.power_rounded(
                BigDecimal("10"),
                BigDecimal("64"),
                15,
                RoundingMode.ROUND_HALF_EVEN,
            ),
            BigUInt("1"),
            -64,
            False,
        ),
        True,
        "ten to the sixty-fourth",
    )


def main() raises:
    testing.TestSuite.discover_tests[__functions_in_module()]().run()
