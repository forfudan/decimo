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
"""Implements the square root, exponential and logarithm of `BigComplex`.

Each part of an answer is correctly rounded on its own. A part is worked out
a few digits wider than asked, and taken once every value within the error
bound rounds to it. Otherwise the width grows, or, for the square root, the
side of the rounding boundary is found exactly.

Growing the width never settles a part that lies on a boundary, or closer to
one than any reasonable width can show. Those parts are answered directly:
`exp(1E-1000000000 + 1j * 1E-1000000000)` is one and a hair.
"""

from decimo.bigcomplex.bigcomplex import (
    _EXACT_SPREAD,
    BigComplex,
    _boundary_within,
    _power_of_ten,
    _rounded,
    _sign_of_sum,
    _spread,
)
from decimo.bigdecimal.arithmetics import true_divide_general
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigdecimal.exponential import (
    EXP_SLACK,
    LN_SLACK,
    LOG1P_SLACK,
    _exponential_in_binary,
    _guard_digits,
    _logarithm_in_binary,
    _logarithm_of_one_plus_in_binary,
    _rounded_beside,
    _settled_answer,
    _significant_digits,
    _square_term_is_below_a_guard_unit,
)
from decimo.bigdecimal.trigonometric import (
    TRIG_SLACK,
    _cosine_in_binary,
    _sine_in_binary,
)
from decimo.errors import BaseError, RuntimeError, ValueError
from decimo.rounding_mode import RoundingMode


comptime _START = 6
"""Digits beyond the precision on the first attempt."""

comptime _ROOT_SLACK = 16
"""Units in the last place a part of a square root may be off.

Up to four roundings, half a unit each relative to the value, reach the
part. Together that is under two units of the leading digit.
"""

comptime _EXP_SLACK = 10 * (EXP_SLACK + TRIG_SLACK + 1)
"""Units in the last place the product of `exp(a)` and `cos(b)` may be off.

The two bounds and the rounding of the product add up as relative errors. A
relative error is worth up to ten times as many units after the leading
digit of the product changes.
"""

comptime _LN_SLACK = 10 * (LN_SLACK + LOG1P_SLACK + 2)
"""Units in the last place half a logarithm may be off.

It covers the bound of either logarithm, the rounding of its argument, and
the halving.
"""


def _widest(z: BigComplex, precision: Int) -> Int:
    """Returns the width at which a deciding loop gives up.

    A part can lie as close to a boundary as the digits of the argument let
    it: `exp(1j * x)` with `x` close to `π` is close to `-1`. So the limit
    grows with them.

    Args:
        z: The argument.
        precision: The significant digits wanted.

    Returns:
        The number of digits.
    """
    var digits = z.real.number_of_digits() + z.imag.number_of_digits()
    return 4 * (precision + digits) + 4096


def _check_precision(precision: Int, function: String) raises BaseError:
    """Raises unless the precision is positive.

    Args:
        precision: The significant digits asked for.
        function: The name of the function.

    Raises:
        ValueError: If the precision is zero or negative.
    """
    if precision < 1:
        raise ValueError(
            message="The precision must be at least 1.", function=function
        )


def _undecided(function: String) -> BaseError:
    """Returns the error for a part whose rounding was not decided.

    Args:
        function: The name of the function.

    Returns:
        The error.
    """
    return RuntimeError(
        function
        + ": the rounding of a part could not be decided; it is too close to"
        " a rounding boundary"
    )


# ===----------------------------------------------------------------------=== #
# Square root
# ===----------------------------------------------------------------------=== #


def sqrt(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns the principal square root, each part correctly rounded.

    The real part is never negative, and the imaginary part has the sign of
    `z.imag`, zeros included, as in Python's `cmath.sqrt()`.

    Args:
        z: The value.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The square root.

    Raises:
        ValueError: If the precision is not positive.
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    _check_precision(precision, "BigComplex.sqrt()")
    if z.imag.is_zero():
        var zero = _signed_zero(z.imag.sign)
        if z.real.is_zero():
            return BigComplex(BigDecimal(), zero)
        if not z.real.sign:
            return BigComplex(z.real.sqrt(precision, rounding_mode), zero)
        var mode = _mirrored(rounding_mode) if z.imag.sign else rounding_mode
        var root = z.real.copy_negate().sqrt(precision, mode)
        root.sign = z.imag.sign
        return BigComplex(BigDecimal(), root)

    var real = _root_part(z.real, z.imag, precision, rounding_mode)
    var mode = _mirrored(rounding_mode) if z.imag.sign else rounding_mode
    var imag = _root_part(z.real.copy_negate(), z.imag, precision, mode)
    imag.sign = z.imag.sign
    return BigComplex(real, imag)


def _signed_zero(sign: Bool) -> BigDecimal:
    """Returns `-0` or `0`.

    Args:
        sign: Whether the zero is negative.

    Returns:
        The zero.
    """
    var zero = BigDecimal()
    zero.sign = sign
    return zero^


def _mirrored(mode: RoundingMode) -> RoundingMode:
    """Returns the mode that rounds `-x` as `mode` rounds `x`, negated.

    Args:
        mode: The rounding mode.

    Returns:
        Floor for ceiling, ceiling for floor, and any other mode unchanged.
    """
    if mode == RoundingMode.ROUND_FLOOR:
        return RoundingMode.ROUND_CEILING
    if mode == RoundingMode.ROUND_CEILING:
        return RoundingMode.ROUND_FLOOR
    return mode


def _root_part(
    a: BigDecimal, b: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigDecimal:
    """Returns `sqrt((sqrt(a^2 + b^2) + a) / 2)`, correctly rounded.

    This is the real part of `sqrt(a + bi)`, and with `-a` for `a` the size
    of its imaginary part. It is the only positive root `x` of
    `4x^4 - 4ax^2 - b^2`, which is negative below the root and positive
    above. So where a rounding boundary lies within the error bound, the sign
    of that polynomial at the boundary says which side the part is on, and
    zero says that the part is exact.

    Args:
        a: The real part, or its negative.
        b: The imaginary part, not zero.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The part, not negative.

    Raises:
        OverflowError: If the part is too small to represent.
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    var width = precision + _START
    var half = BigDecimal("0.5")
    var sum = a.hypot(width, other=b).add(abs(a), width)
    var wide = sum.multiply(half).sqrt(width)
    if a.sign:
        # `sqrt(a^2 + b^2) + a` would cancel. The two parts multiply to
        # `|b| / 2`, so this one is `|b|` over twice the other.
        wide = true_divide_general(abs(b), wide.add(wide), width)

    var reach = _power_of_ten(wide.adjusted() - width + 1, _ROOT_SLACK)
    var low = wide.subtract(reach)
    var high = wide.add(reach)
    var boundary = _boundary_within(low, high, precision, rounding_mode)
    if not boundary:
        var answer = _rounded(low, precision, rounding_mode)
        if (
            answer.number_of_trailing_zeros() > 0
            and _side_of_root(answer, a, b) == 0
        ):
            return _without_trailing_zeros(answer)
        return answer^

    var edge = boundary.take()
    var side = _side_of_root(edge, a, b)
    if side == 0:
        var answer = _rounded(edge, precision, rounding_mode)
        # On a tie the part is exact but its rounding is not.
        return _without_trailing_zeros(answer) if answer == edge else answer^
    var hair = _power_of_ten(edge.adjusted() - width - 5)
    if side > 0:
        return _rounded(edge.subtract(hair), precision, rounding_mode)
    return _rounded(edge.add(hair), precision, rounding_mode)


def _side_of_root(
    x: BigDecimal, a: BigDecimal, b: BigDecimal
) raises BaseError -> Int:
    """Returns the sign of `4x^4 - 4ax^2 - b^2`.

    Args:
        x: A positive value.
        a: The real part, or its negative.
        b: The imaginary part.

    Returns:
        `1` if `x` is above the part `_root_part()` looks for, `-1` if it is
        below, and `0` if it is that part.

    Raises:
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    var square = x.multiply(x)
    var four = BigDecimal(4)
    var terms: List[BigDecimal] = [
        square.multiply(square).multiply(four),
        square.multiply(a).multiply(four).copy_negate(),
        b.multiply(b).copy_negate(),
    ]
    return _sign_of_sum(terms^)


def _without_trailing_zeros(x: BigDecimal) raises BaseError -> BigDecimal:
    """Returns the same value without zeros at the end of its fraction.

    An exact root then reads as one: `2`, not `2.000`.

    Args:
        x: The value.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var count = min(x.number_of_trailing_zeros(), x.scale)
    if count <= 0:
        return x.copy()
    return BigDecimal(
        x.coefficient.floor_divide_by_power_of_ten(count),
        x.scale - count,
        x.sign,
    )


# ===----------------------------------------------------------------------=== #
# Exponential
# ===----------------------------------------------------------------------=== #


def exp(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns `e^z`, each part correctly rounded.

    `e^(a + bi)` is `e^a cos(b) + i e^a sin(b)`. A real `z` stays real, and
    its imaginary part keeps the sign of the zero, as in Python's
    `cmath.exp()`.

    Args:
        z: The exponent.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The exponential.

    Raises:
        ValueError: If the precision is not positive.
        OverflowError: If a part is too large or too small to hold.
        BaseError: Propagated from the `BigDecimal` functions.
    """
    _check_precision(precision, "BigComplex.exp()")
    if z.imag.is_zero():
        return BigComplex(
            z.real.exp(precision, rounding_mode), _signed_zero(z.imag.sign)
        )
    if z.real.is_zero():
        return BigComplex(
            z.imag.cos(precision, rounding_mode),
            z.imag.sin(precision, rounding_mode),
        )
    return BigComplex(
        _exp_part[True](z, precision, rounding_mode),
        _exp_part[False](z, precision, rounding_mode),
    )


def _exp_part[
    is_real: Bool
](
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigDecimal:
    """Returns `e^a cos(b)` or `e^a sin(b)`, correctly rounded.

    For an `a` and `b` other than zero neither is ever rational, so the
    deciding loop ends. But close to zero the first is close to `1` and the
    second to `b`, both of which can be boundaries. When the difference is
    too small to reach the last digit, only its sign counts.

    Parameters:
        is_real: Whether to return the real part.

    Args:
        z: The exponent, with neither part zero.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The part.

    Raises:
        OverflowError: If the part is too large or too small to hold.
        BaseError: If the rounding could not be decided.
    """
    ref a = z.real
    ref b = z.imag
    var limit = BigDecimal.one() if is_real else b.copy()

    # The part is `limit * (1 + v)` with `|v|` below `10^size`.
    var size = max(a.adjusted() + 1, 2 * b.adjusted() + 2) + 1
    var room = _significant_digits(limit) + _guard_digits(limit, precision)
    if size <= -room:
        var side = _sign_of_small_exponent[is_real](a, b)
        if side != 0:
            return _rounded_beside(limit, precision, rounding_mode, side < 0)

    var width = precision + _START
    var widest = _widest(z, precision)
    while width <= widest:
        # A tiny `a` or `b` leaves its factor at `1`, or at `b`, to the last
        # digit of this width. The kernels would add it to `1` exactly, and
        # `1 + 1E-10000000000` is ten thousand million digits long.
        var power = BigDecimal.one()
        if a.adjusted() >= -width - 1:
            power = _exponential_in_binary(a, width)
        var angle = limit.copy()
        if 2 * b.adjusted() >= -width - 1:
            comptime if is_real:
                angle = _cosine_in_binary(b, width)
            else:
                angle = _sine_in_binary(b, width)
        var settled = _settled_answer(
            power.multiply(angle, width),
            width,
            _EXP_SLACK,
            precision,
            rounding_mode,
        )
        if settled:
            return settled.take()
        width += width - precision
    raise _undecided("BigComplex.exp()")


def _sign_of_small_exponent[
    is_real: Bool
](a: BigDecimal, b: BigDecimal) raises BaseError -> Int:
    """Returns the sign of `a + ln(cos(b))`, or of `a + ln(sin(b) / b)`.

    It says whether `e^a cos(b)` is above or below `1`, and `e^a sin(b)`
    above or below `b`. The two logarithms are

        -(b^2 / 2 + b^4 / 12 + b^6 / 45 + ...)
        -(b^2 / 6 + b^4 / 180 + b^6 / 2835 + ...)

    and for a `b` below `0.1` everything after the second term is below `b^2`
    times the second. So the sign follows from `a` against the first term,
    and if they are nearly equal from the rest against the second.

    Parameters:
        is_real: Whether to look at the cosine rather than the sine.

    Args:
        a: The real part, not zero.
        b: The imaginary part, below `0.1` in size and not zero.

    Returns:
        `1` or `-1`, or `0` when the two terms do not settle it.

    Raises:
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    if a.sign:
        return -1
    # Far apart, the exponents settle it, and `b^6` may be too small to hold.
    var gap = a.adjusted() - 2 * b.adjusted()
    if gap > 3:
        return 1
    if gap < -3:
        return -1
    # Everything times 12 or 180, which clears the denominators.
    var scale = BigDecimal(12 if is_real else 180)
    var first = BigDecimal(6 if is_real else 30)
    var square = b.multiply(b)
    var fourth = square.multiply(square)
    var terms: List[BigDecimal] = [
        a.multiply(scale),
        square.multiply(first).copy_negate(),
        fourth.copy_negate(),
    ]
    if _sign_of_sum(terms.copy()) <= 0:
        return -1
    terms.append(fourth.multiply(square).copy_negate())
    if _sign_of_sum(terms^) >= 0:
        return 1
    return 0


# ===----------------------------------------------------------------------=== #
# Logarithm
# ===----------------------------------------------------------------------=== #


def ln(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns the principal logarithm, each part correctly rounded.

    The real part is `ln(|z|)` and the imaginary part is `arg(z)`, in
    `[-π, π]`. The sign of a zero imaginary part picks the side of the
    negative real axis, as in Python's `cmath.log()`.

    Args:
        z: The value.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The logarithm.

    Raises:
        ValueError: If `z` is zero, or the precision is not positive.
        BaseError: Propagated from the `BigDecimal` functions.
    """
    _check_precision(precision, "BigComplex.ln()")
    if z.is_zero():
        raise ValueError(
            message="Cannot compute the logarithm of zero.",
            function="BigComplex.ln()",
        )
    return BigComplex(
        _ln_modulus(z, precision, rounding_mode),
        z.arg(precision, rounding_mode),
    )


comptime _LARGEST_SQUARED = 1_000_000_000_000_000_000
"""The largest exponent, up or down, of a value that is squared as it is."""


def _ln_modulus(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigDecimal:
    """Returns `ln(|z|)`, correctly rounded.

    That is half of `ln(a^2 + b^2)`. Near the unit circle the logarithm is
    small and its argument close to one, so there the difference
    `a^2 + b^2 - 1` is formed first, from exact products, and goes to
    `log1p()`. It is exactly zero on the circle, as for `0.6+0.8j`.

    Args:
        z: The value, not zero.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The logarithm of the modulus.

    Raises:
        BaseError: If the rounding could not be decided.
    """
    var larger = abs(z.real)
    var smaller = abs(z.imag)
    if larger < smaller:
        swap(larger, smaller)
    if smaller.is_zero():
        return larger.ln(precision, rounding_mode)
    # The smaller part adds about `(smaller / larger)^2 / 2`. When no width
    # the loop reaches would show that, it only matters next to `ln(1)`.
    var gap = larger.adjusted() - smaller.adjusted()
    if larger != BigDecimal.one() and 2 * gap > _widest(z, precision):
        return larger.ln(precision, rounding_mode)

    # The square of an extreme value is out of range. `10^places` comes out of
    # both parts first.
    var places = 0
    if abs(larger.adjusted()) > _LARGEST_SQUARED:
        places = larger.adjusted()
        larger.scale += places
        smaller.scale += places

    var large_square = larger.multiply(larger)
    var small_square = smaller.multiply(smaller)
    var about = large_square.add(small_square, 5)
    var near_one = (
        places == 0 and about > BigDecimal("0.5") and about < BigDecimal(2)
    )

    # `large_square - 1` cannot be long here: `larger` is at least `0.5`.
    var above = BigDecimal()
    var exact = False
    if near_one:
        above = large_square.subtract(BigDecimal.one())
        exact = _spread(above, small_square) <= precision + _EXACT_SPREAD
    if exact:
        above = above.add(small_square)
        if above.is_zero():
            return BigDecimal()
        # `ln(1 + 2h) / 2` is `h - h^2 + ...`.
        var half_above = above.multiply(BigDecimal("0.5"))
        if _square_term_is_below_a_guard_unit(half_above, precision):
            return _rounded_beside(
                half_above, precision, rounding_mode, not half_above.sign
            )

    var width = precision + _START
    var widest = _widest(z, precision)
    while width <= widest:
        var twice: BigDecimal
        if exact:
            twice = _logarithm_of_one_plus_in_binary(above, width)
        elif near_one:
            twice = _logarithm_of_one_plus_in_binary(
                above.add(small_square, width), width
            )
        else:
            twice = _logarithm_in_binary(
                large_square.add(small_square, width), width
            )
            if places != 0:
                var ten = BigDecimal(10).ln(width + 5)
                twice = twice.add(
                    ten.multiply(BigDecimal(2)).multiply(BigDecimal(places)),
                    width + 5,
                )
        var settled = _settled_answer(
            twice.multiply(BigDecimal("0.5"), width),
            width,
            _LN_SLACK,
            precision,
            rounding_mode,
        )
        if settled:
            return settled.take()
        width += width - precision
    raise _undecided("BigComplex.ln()")
