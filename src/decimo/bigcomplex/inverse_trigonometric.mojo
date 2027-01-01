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
"""Implements the inverse circular and hyperbolic functions of `BigComplex`.

Every part of the six functions is, up to its sign, one of five functions of
the sizes `x` and `y` of the two parts of the argument. With `u + vi` for
`arcsin(x + yi)`, they are

- `u`, the real part of `arcsin`;
- `v`, the imaginary part of `arcsin`;
- `pi / 2 - u`, the real part of `arccos`;
- `ln(1 + 4x / ((1 - x)^2 + y^2)) / 4`, the real part of `arctanh`;
- the angle of `1 - x^2 - y^2 + 2yi`, halved, its imaginary part.

For the first three, let `m` be `x^2 + y^2 - 1` and `d` be
`sqrt(m^2 + 4y^2)`. Then `sinh(v)^2` is `(d + m) / 2` and `cos(u)^2` is
`(d - m) / 2`, and their product is `y^2`. So the one that does not cancel
gives the other by a division. `m` itself can cancel, when `x + yi` is next
to the unit circle, but its error is then small next to `y`, and so to `d`.

With neither `x` nor `y` zero, all five are transcendental, so a deciding
loop always ends. But a part close to zero is close to an algebraic value,
such as `y / sqrt(1 - x^2)`, and that can be a rounding boundary. Those parts
are answered from the side they are on.
"""

from decimo.bigcomplex.bigcomplex import BigComplex
from decimo.bigcomplex.exponential import (
    _START,
    _check_precision,
    _mirrored,
    _signed_zero,
    _undecided,
    _widest,
)
from decimo.bigcomplex.trigonometric import _over, _side_of_squares, _times
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigdecimal.exponential import (
    _logarithm_in_binary,
    _logarithm_of_one_plus_in_binary,
    _rounded_beside,
    _settled_answer,
)
from decimo.bigdecimal.hyperbolic import arcsinh as _arcsinh
from decimo.bigdecimal.trigonometric import _arctangent_in_binary
from decimo.errors import BaseError, ValueError
from decimo.rounding_mode import RoundingMode


comptime _ARCSIN_REAL = 0
"""The real part of `arcsin(x + yi)`, between `0` and `pi / 2`."""

comptime _ARCSIN_IMAG = 1
"""The imaginary part of `arcsin(x + yi)`, not negative."""

comptime _ARCCOS_REAL = 2
"""The real part of `arccos(x + yi)`, between `0` and `pi / 2`."""

comptime _ARCTANH_REAL = 3
"""The real part of `arctanh(x + yi)`, not negative."""

comptime _ARCTANH_IMAG = 4
"""The imaginary part of `arctanh(x + yi)`, between `0` and `pi / 2`."""

comptime _EXTRA = 4
"""Digits a part is worked out with beyond the width asked for."""

comptime _INVERSE_SLACK = 2
"""Units in the last place a part may be off at the width asked for.

A part takes fewer than thirty roundings and one kernel, each off by at most
a few units as a relative error, and none of the steps makes an earlier error
more than a few times larger. That is less than a thousand units in all, and
`_EXTRA` makes one unit ten thousand times smaller than the last place.
"""

comptime _FAR = 1 << 60
"""A bound on exponents, so that four of them can be added.

A precision is never this large.
"""


# ===----------------------------------------------------------------------=== #
# The six functions
# ===----------------------------------------------------------------------=== #


def arcsin(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns the inverse sine, each part correctly rounded.

    The branch cuts are on the real axis outside `[-1, 1]`. The sign of a
    zero imaginary part picks the side, as in Python's `cmath.asin()`.

    Args:
        z: The value.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The inverse sine.

    Raises:
        ValueError: If the precision is not positive.
        OverflowError: If a part is too small to hold.
        BaseError: Propagated from the `BigDecimal` functions.
    """
    _check_precision(precision, "BigComplex.arcsin()")
    return BigComplex(
        _signed[_ARCSIN_REAL](
            z.real, z.imag, z.real.sign, precision, rounding_mode
        ),
        _signed[_ARCSIN_IMAG](
            z.real, z.imag, z.imag.sign, precision, rounding_mode
        ),
    )


def arccos(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns the inverse cosine, each part correctly rounded.

    The branch cuts are those of `arcsin()`. The real part is between `0` and
    `pi`.

    Args:
        z: The value.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The inverse cosine.

    Raises:
        ValueError: If the precision is not positive.
        OverflowError: If a part is too small to hold.
        BaseError: Propagated from the `BigDecimal` functions.
    """
    _check_precision(precision, "BigComplex.arccos()")
    return BigComplex(
        _arccos_real(z.real, z.imag, precision, rounding_mode),
        _signed[_ARCSIN_IMAG](
            z.real, z.imag, not z.imag.sign, precision, rounding_mode
        ),
    )


def arctan(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns the inverse tangent, each part correctly rounded.

    This is `arctanh(iz) / i`. The branch cuts are on the imaginary axis
    outside `[-i, i]`. The sign of a zero real part picks the side, as in
    Python's `cmath.atan()`.

    Args:
        z: The value.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The inverse tangent.

    Raises:
        ValueError: If the precision is not positive, or `z` is `i` or `-i`.
        OverflowError: If a part is too small to hold.
        BaseError: Propagated from the `BigDecimal` functions.
    """
    _check_precision(precision, "BigComplex.arctan()")
    if z.real.is_zero() and abs(z.imag) == BigDecimal.one():
        raise ValueError(
            message="The inverse tangent of i and -i is not defined.",
            function="BigComplex.arctan()",
        )
    return BigComplex(
        _signed[_ARCTANH_IMAG](
            z.imag, z.real, z.real.sign, precision, rounding_mode
        ),
        _signed[_ARCTANH_REAL](
            z.imag, z.real, z.imag.sign, precision, rounding_mode
        ),
    )


def arcsinh(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns the inverse hyperbolic sine, each part correctly rounded.

    This is `arcsin(iz) / i`. The branch cuts are on the imaginary axis
    outside `[-i, i]`. The sign of a zero real part picks the side, as in
    Python's `cmath.asinh()`.

    Args:
        z: The value.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The inverse hyperbolic sine.

    Raises:
        ValueError: If the precision is not positive.
        OverflowError: If a part is too small to hold.
        BaseError: Propagated from the `BigDecimal` functions.
    """
    _check_precision(precision, "BigComplex.arcsinh()")
    return BigComplex(
        _signed[_ARCSIN_IMAG](
            z.imag, z.real, z.real.sign, precision, rounding_mode
        ),
        _signed[_ARCSIN_REAL](
            z.imag, z.real, z.imag.sign, precision, rounding_mode
        ),
    )


def arccosh(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns the inverse hyperbolic cosine, each part correctly rounded.

    This is `arccos(z)` times `i` or `-i`, whichever makes the real part
    positive. The branch cut is on the real axis below `1`. The sign of a
    zero imaginary part picks the side, as in Python's `cmath.acosh()`.

    Args:
        z: The value.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The inverse hyperbolic cosine.

    Raises:
        ValueError: If the precision is not positive.
        OverflowError: If a part is too small to hold.
        BaseError: Propagated from the `BigDecimal` functions.
    """
    _check_precision(precision, "BigComplex.arccosh()")
    var mode = _mirrored(rounding_mode) if z.imag.sign else rounding_mode
    var imag = _arccos_real(z.real, z.imag, precision, mode)
    imag.sign = z.imag.sign
    return BigComplex(
        _signed[_ARCSIN_IMAG](z.real, z.imag, False, precision, rounding_mode),
        imag,
    )


def arctanh(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns the inverse hyperbolic tangent, each part correctly rounded.

    The branch cuts are on the real axis outside `[-1, 1]`. The sign of a
    zero imaginary part picks the side, as in Python's `cmath.atanh()`.

    Args:
        z: The value.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The inverse hyperbolic tangent.

    Raises:
        ValueError: If the precision is not positive, or `z` is `1` or `-1`.
        OverflowError: If a part is too small to hold.
        BaseError: Propagated from the `BigDecimal` functions.
    """
    _check_precision(precision, "BigComplex.arctanh()")
    if z.imag.is_zero() and abs(z.real) == BigDecimal.one():
        raise ValueError(
            message=(
                "The inverse hyperbolic tangent of 1 and -1 is not defined."
            ),
            function="BigComplex.arctanh()",
        )
    return BigComplex(
        _signed[_ARCTANH_REAL](
            z.real, z.imag, z.real.sign, precision, rounding_mode
        ),
        _signed[_ARCTANH_IMAG](
            z.real, z.imag, z.imag.sign, precision, rounding_mode
        ),
    )


# ===----------------------------------------------------------------------=== #
# One part
# ===----------------------------------------------------------------------=== #


def _signed[
    part: Int
](
    x: BigDecimal,
    y: BigDecimal,
    sign: Bool,
    precision: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> BigDecimal:
    """Returns a part for the sizes of `x` and `y`, with the sign given.

    Parameters:
        part: Which part.

    Args:
        x: The first argument. Its sign is ignored.
        y: The second argument. Its sign is ignored.
        sign: Whether the part is negative.
        precision: The significant digits.
        rounding_mode: How to round the signed part.

    Returns:
        The part.

    Raises:
        OverflowError: If the part is too small to hold.
        BaseError: If the rounding could not be decided.
    """
    var mode = _mirrored(rounding_mode) if sign else rounding_mode
    var answer = _part[part](abs(x), abs(y), precision, mode)
    answer.sign = sign
    return answer^


def _arccos_real(
    x: BigDecimal, y: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigDecimal:
    """Returns the real part of `arccos(x + yi)`, correctly rounded.

    Args:
        x: The real part of the argument, of either sign.
        y: The imaginary part. Its sign is ignored.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The part, between `0` and `pi`.

    Raises:
        OverflowError: If the part is too small to hold.
        BaseError: If the rounding could not be decided.
    """
    if x.is_zero() or not x.sign:
        return _part[_ARCCOS_REAL](abs(x), abs(y), precision, rounding_mode)
    if y.is_zero():
        # Below `-1` it stays at `pi`.
        var edge = -BigDecimal.one()
        return (x.copy() if x > edge else edge^).arccos(
            precision, rounding_mode
        )
    return _decided[_ARCCOS_REAL](x, abs(y), precision, rounding_mode)


def _part[
    part: Int
](
    x: BigDecimal, y: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigDecimal:
    """Returns a part, correctly rounded.

    Parameters:
        part: Which part.

    Args:
        x: The first argument, not negative.
        y: The second argument, not negative.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The part.

    Raises:
        OverflowError: If the part is too small to hold.
        BaseError: If the rounding could not be decided.
    """
    var one = BigDecimal.one()
    if y.is_zero():
        # The real axis, where one part is a function of a real number and
        # the other `0` or half of `pi`.
        var inside = x.compare_absolute(one) <= 0
        comptime if part == _ARCSIN_REAL:
            if x.is_zero():
                return BigDecimal()
            return (x.copy() if inside else one^).arcsin(
                precision, rounding_mode
            )
        elif part == _ARCSIN_IMAG:
            if inside:
                return BigDecimal()
            return x.arccosh(precision, rounding_mode)
        elif part == _ARCCOS_REAL:
            if inside:
                return x.arccos(precision, rounding_mode)
            return BigDecimal()
        elif part == _ARCTANH_REAL:
            if x.is_zero():
                return BigDecimal()
            if inside:
                return x.arctanh(precision, rounding_mode)
        else:
            if inside:
                return BigDecimal()
            return one.arcsin(precision, rounding_mode)
    if x.is_zero():
        comptime if part == _ARCSIN_IMAG:
            return y.arcsinh(precision, rounding_mode)
        elif part == _ARCCOS_REAL:
            return x.arccos(precision, rounding_mode)
        elif part == _ARCTANH_IMAG:
            return y.arctan(precision, rounding_mode)
        else:
            return BigDecimal()

    var direct = _beside_a_limit[part](x, y, precision, rounding_mode)
    if direct:
        return direct.take()
    return _decided[part](x, y, precision, rounding_mode)


def _decided[
    part: Int
](
    x: BigDecimal, y: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigDecimal:
    """Returns a part, worked out wider until its rounding is settled.

    Parameters:
        part: Which part.

    Args:
        x: The first argument, not zero. It is only negative for the real
            part of `arccos`.
        y: The second argument, not negative.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The part.

    Raises:
        OverflowError: If the part is too small to hold.
        BaseError: If the rounding could not be decided.
    """
    var width = precision + _START
    var widest = _widest(BigComplex(x, y), precision)
    while width <= widest:
        var settled = _settled_answer(
            _approximate[part](x, y, width + _EXTRA),
            width,
            _INVERSE_SLACK,
            precision,
            rounding_mode,
        )
        if settled:
            return settled.take()
        width += width - precision
    raise _undecided("BigComplex")


# ===----------------------------------------------------------------------=== #
# Working a part out
# ===----------------------------------------------------------------------=== #


def _approximate[
    part: Int
](x: BigDecimal, y: BigDecimal, width: Int) raises BaseError -> BigDecimal:
    """Returns a part to about `width` digits.

    Parameters:
        part: Which part.

    Args:
        x: The first argument, not zero. It is only negative for the real
            part of `arccos`.
        y: The second argument, not negative.
        width: The digits to work with.

    Returns:
        The part.

    Raises:
        BaseError: Propagated from the `BigDecimal` functions.
    """
    comptime if part == _ARCTANH_REAL:
        return _arctanh_real(x, y, width)
    elif part == _ARCTANH_IMAG:
        return _arctanh_imag(x, y, width)
    else:
        return _arcsin_part[part](x, y, width)


def _is_far(x: BigDecimal, y: BigDecimal, width: Int) -> Bool:
    """Returns whether `1` is nothing next to the square of `x + yi`.

    Args:
        x: One part, not zero.
        y: The other part.
        width: The digits that count.

    Returns:
        Whether the inverse square of the modulus is below them.
    """
    return x.adjusted() > width or (not y.is_zero() and y.adjusted() > width)


def _has_no_square(x: BigDecimal, width: Int) -> Bool:
    """Returns whether the square of `x` is nothing next to `1`.

    Args:
        x: The value, not zero.
        width: The digits that count.

    Returns:
        Whether the square is below them.
    """
    # Twice the exponent may not fit in an `Int`: the ratio of the largest
    # number to the smallest has twice the exponent of either.
    return x.adjusted() < -(width // 2) - 1


def _arcsin_part[
    part: Int
](x: BigDecimal, y: BigDecimal, width: Int) raises BaseError -> BigDecimal:
    """Returns a part of `arcsin(x + yi)`, or the real part of `arccos`.

    The angle comes from `tan(u)`, which is `x / (cos(u) cosh(v))`.

    Parameters:
        part: Which part.

    Args:
        x: The first argument, not zero. It is only negative for the real
            part of `arccos`.
        y: The second argument, positive.
        width: The digits to work with.

    Returns:
        The part.

    Raises:
        BaseError: Propagated from the `BigDecimal` functions.
    """
    var size = abs(x)
    var across: BigDecimal
    if _is_far(x, y, width):
        # `sinh(v)` and `cosh(v)` are both the modulus.
        comptime if part == _ARCSIN_IMAG:
            return _logarithm_in_binary(
                _times(_modulus(size, y, width), BigDecimal(2), width), width
            )
        across = y.copy()
    else:
        var one = BigDecimal.one()
        var m = _times(y, y, width)
        var below = size.subtract(one, width)
        if not below.is_zero():
            m = _times(below, size.add(one, width), width).add(m, width)
        var d = _modulus(abs(m), _times(y, BigDecimal(2), width), width)
        # The larger of `sinh(v)` and `cos(u)`, and the smaller from `y`.
        var larger = _times(
            d.add(abs(m), width), BigDecimal("0.5"), width
        ).sqrt(width)
        var smaller = _over(y, larger, width)
        var is_inside = m.sign or m.is_zero()
        var sine = smaller.copy() if is_inside else larger.copy()
        comptime if part == _ARCSIN_IMAG:
            # `arcsinh(s)` is `s` when `s^2` is below the last digit.
            if _has_no_square(sine, width):
                return sine^
            return _arcsinh(sine, width)
        across = _times(
            larger if is_inside else smaller, _modulus(one, sine, width), width
        )
    comptime if part == _ARCSIN_REAL:
        return _angle(size, across, width)
    else:
        var angle = _angle(across, size, width)
        if x.sign:
            return BigDecimal.pi(width).subtract(angle, width)
        return angle^


def _arctanh_real(
    x: BigDecimal, y: BigDecimal, width: Int
) raises BaseError -> BigDecimal:
    """Returns the real part of `arctanh(x + yi)`.

    Args:
        x: The first argument, positive.
        y: The second argument, not negative, and not zero if `x` is `1`.
        width: The digits to work with.

    Returns:
        The part.

    Raises:
        BaseError: Propagated from the `BigDecimal` functions.
    """
    if _is_far(x, y, width):
        # `x / |z|^2`
        var modulus = _modulus(x, y, width)
        return _over(_over(x, modulus, width), modulus, width)
    var gap = BigDecimal.one().subtract(x, width)
    if gap.is_zero() and y.adjusted() < -width:
        # `ln(2 / y) / 2`, since `4 / y^2` can be too large to hold.
        return _times(
            _logarithm_in_binary(_over(BigDecimal(2), y, width), width),
            BigDecimal("0.5"),
            width,
        )
    var distance = _modulus(abs(gap), y, width)
    var ratio = _over(
        _over(_times(x, BigDecimal(4)), distance, width), distance, width
    )
    if ratio.adjusted() >= -width - 1:
        ratio = _logarithm_of_one_plus_in_binary(ratio, width)
    return _times(ratio, BigDecimal("0.25"), width)


def _arctanh_imag(
    x: BigDecimal, y: BigDecimal, width: Int
) raises BaseError -> BigDecimal:
    """Returns the imaginary part of `arctanh(x + yi)`.

    Args:
        x: The first argument, positive.
        y: The second argument, positive.
        width: The digits to work with.

    Returns:
        The part.

    Raises:
        BaseError: Propagated from the `BigDecimal` functions.
    """
    var half = BigDecimal("0.5")
    if _is_far(x, y, width):
        return _times(BigDecimal.pi(width), half, width)
    var one = BigDecimal.one()
    var m = _times(y, y, width)
    var below = x.subtract(one, width)
    if not below.is_zero():
        m = _times(below, x.add(one, width), width).add(m, width)
    var angle = _angle(_times(y, BigDecimal(2), width), abs(m), width)
    if not m.sign:
        angle = BigDecimal.pi(width).subtract(angle, width)
    return _times(angle, half, width)


def _modulus(
    x: BigDecimal, y: BigDecimal, width: Int
) raises BaseError -> BigDecimal:
    """Returns `sqrt(x^2 + y^2)`, without squaring anything above `1`.

    Args:
        x: One side, not negative.
        y: The other side, not negative. They are not both zero.
        width: The digits to work with.

    Returns:
        The modulus.

    Raises:
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    var larger = x.copy()
    var smaller = y.copy()
    if larger.compare_absolute(smaller) < 0:
        swap(larger, smaller)
    if smaller.is_zero():
        return larger^
    var ratio = _over(smaller, larger, width)
    if _has_no_square(ratio, width):
        return larger^
    var root = (
        ratio.multiply(ratio, width).add(BigDecimal.one(), width).sqrt(width)
    )
    return _times(larger, root, width)


def _angle(
    y: BigDecimal, x: BigDecimal, width: Int
) raises BaseError -> BigDecimal:
    """Returns the angle of `x + yi`, between `0` and half of `pi`.

    Args:
        y: The height, not negative.
        x: The other coordinate, not negative. They are not both zero.
        width: The digits to work with.

    Returns:
        The angle.

    Raises:
        BaseError: Propagated from the `BigDecimal` functions.
    """
    if y.compare_absolute(x) > 0:
        var right = _times(BigDecimal.pi(width), BigDecimal("0.5"), width)
        if x.is_zero():
            return right^
        return right.subtract(_angle(x, y, width), width)
    var slope = _over(y, x, width)
    # `arctan(s)` is `s` when `s^2` is below the last digit.
    if _has_no_square(slope, width):
        return slope^
    return _arctangent_in_binary(slope, width)


# ===----------------------------------------------------------------------=== #
# A part next to a short number
# ===----------------------------------------------------------------------=== #


def _beside_a_limit[
    part: Int
](
    x: BigDecimal, y: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> Optional[BigDecimal]:
    """Returns a part that is too close to a short number for the loop.

    Each branch is one way for the part to approach an algebraic limit. It is
    taken when the terms that separate the two are below the last digit, and
    the sign of the first of them says on which side the part is.

    Parameters:
        part: Which part.

    Args:
        x: The first argument, positive.
        y: The second argument, not negative. It is only zero for the real
            part of `arctanh`, with an `x` above `1`.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The rounded part, or nothing if the loop can settle it.

    Raises:
        OverflowError: If the part is too small to hold.
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    var one = BigDecimal.one()
    # Exponents, held to a range in which a few of them can be added.
    var a = _held(x.adjusted())
    var b = -_FAR if y.is_zero() else _held(y.adjusted())
    var gap = _FAR if y.is_zero() else _held(x.adjusted() - y.adjusted())
    # A relative change below `10^last` does not reach the last digit of a
    # number of `precision + 2` digits.
    var last = -precision - 4
    var limit: Optional[BigDecimal]
    var side: Int

    if 2 * max(a, b) + 3 <= last:
        # Next to zero every part is `x` or `y`, but for `arccos`.
        comptime if part == _ARCSIN_REAL:
            # `x (1 + (x^2 - 3 y^2) / 6)`
            limit = _short_quotient(x, one, precision)
            side = _side_of_squares(x, 1, y, 3)
        elif part == _ARCSIN_IMAG:
            # `y (1 + (3 x^2 - y^2) / 6)`
            limit = _short_quotient(y, one, precision)
            side = _side_of_squares(x, 3, y, 1)
        elif part == _ARCTANH_REAL:
            # `x (1 + (x^2 - 3 y^2) / 3)`
            limit = _short_quotient(x, one, precision)
            side = _side_of_squares(x, 1, y, 3)
        elif part == _ARCTANH_IMAG:
            # `y (1 + (3 x^2 - y^2) / 3)`
            limit = _short_quotient(y, one, precision)
            side = _side_of_squares(x, 3, y, 1)
        else:
            return None
        return _on_side(limit, side, precision, rounding_mode)

    comptime if part == _ARCSIN_REAL:
        if max(-2 * b, 2 * gap + 2) + 1 <= last:
            # `(x / y) (1 - 1 / (2 y^2) - x^2 / (3 y^2))`
            return _on_side(
                _short_quotient(x, y, precision), -1, precision, rounding_mode
            )
        if 2 * a + 3 <= last:
            # `1 + x^2 (1 - 2 y^2) / (6 (1 + y^2)^2)`, times `x / sqrt(1 + y^2)`
            var root = _exact_root(y.multiply(y).add(one))
            if not root:
                return None
            return _on_side(
                _short_quotient(x, root.value(), precision),
                -_square_against(2, y, 1, a),
                precision,
                rounding_mode,
            )
        return None
    elif part == _ARCSIN_IMAG or part == _ARCCOS_REAL:
        comptime is_arcsin = part == _ARCSIN_IMAG
        if x == one:
            # `sqrt(y) (1 + y / 12)`, and `sqrt(y) (1 - y / 12)` for `arccos`
            if b + 1 > last:
                return None
            var root = _exact_root(y)
            if not root:
                return None
            return _on_side(
                _short_quotient(root.value(), one, precision),
                1 if is_arcsin else -1,
                precision,
                rounding_mode,
            )
        comptime if not is_arcsin:
            if max(-2 * a, -2 * gap + 2) + 1 <= last:
                # `(y / x) (1 + (3 - 2 y^2) / (6 x^2))`
                return _on_side(
                    _short_quotient(y, x, precision),
                    -_square_against(2, y, 3, -a),
                    precision,
                    rounding_mode,
                )
        # Else `x` has to be below `1` for `arcsin` and above it for
        # `arccos`, and neither tiny nor huge.
        if (x < one) != is_arcsin or 2 * abs(a) - 3 >= -last:
            return None
        # `1 - y^2 (1 + 2 x^2) / (6 g^2)`, times `y / sqrt(g)`, with `g` for
        # `|1 - x^2|`
        if 2 * b + 2 - 2 * _held(x.subtract(one).adjusted()) > last:
            return None
        var root = _exact_root(abs(one.subtract(x.multiply(x))))
        if not root:
            return None
        return _on_side(
            _short_quotient(y, root.value(), precision),
            -1,
            precision,
            rounding_mode,
        )
    elif part == _ARCTANH_REAL:
        if max(-2 * gap + 2, -2 * a) + 1 <= last:
            # `(1 / x) (1 + (1 - 3 y^2) / (3 x^2))`
            return _on_side(
                _short_quotient(one, x, precision),
                -_square_against(3, y, 1, -a),
                precision,
                rounding_mode,
            )
        if max(2 * gap + 2, -2 * b) + 1 <= last:
            # `(x / y^2) (1 - (x^2 + 1) / y^2)`
            return _on_side(
                _short_quotient(x, _times(y, y), precision),
                -1,
                precision,
                rounding_mode,
            )
        var top = max(a, b)
        if -2 * top + 1 <= last:
            # `1 + (x^2 - 3 y^2) / (3 |z|^4)`, times `x / |z|^2`. Shifted next
            # to one, since the squares may be too large to hold.
            var shift = max(x.adjusted(), y.adjusted())
            var p = BigDecimal(x.coefficient.copy(), x.scale + shift, False)
            var q = BigDecimal(y.coefficient.copy(), y.scale + shift, False)
            var p_square = p.multiply(p)
            var q_square = q.multiply(q)
            var difference = p_square.subtract(q_square.multiply(BigDecimal(3)))
            if difference.adjusted() < -2 * top + 7:
                return None
            limit = _short_quotient(p, p_square.add(q_square), precision)
            if limit:
                limit.value().scale += shift
            return _on_side(
                limit,
                -1 if difference.sign else 1,
                precision,
                rounding_mode,
            )
        if 2 * a + 3 <= last:
            # `1 + x^2 (1 - 3 y^2) / (3 (1 + y^2)^2)`, times `x / (1 + y^2)`
            return _on_side(
                _short_quotient(x, y.multiply(y).add(one), precision),
                -_square_against(3, y, 1, a),
                precision,
                rounding_mode,
            )
        return None
    else:
        # `1 - y^2 (1 + 3 x^2) / (3 g^2)`, times `y / g`, with `g` for
        # `1 - x^2`
        if x >= one or -2 * a - 3 >= -last:
            return None
        if 2 * b + 3 - 2 * _held(one.subtract(x).adjusted()) > last:
            return None
        return _on_side(
            _short_quotient(y, one.subtract(x.multiply(x)), precision),
            -1,
            precision,
            rounding_mode,
        )


def _held(exponent: Int) -> Int:
    """Returns the exponent, held between `-_FAR` and `_FAR`.

    Args:
        exponent: The exponent.

    Returns:
        The exponent, or the bound it is past.
    """
    return max(-_FAR, min(_FAR, exponent))


def _on_side(
    limit: Optional[BigDecimal],
    side: Int,
    precision: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> Optional[BigDecimal]:
    """Returns the rounding of a value a hair away from a limit.

    Args:
        limit: The limit, or nothing if it is not short.
        side: `1` if the value is above it, `-1` if below, `0` if not known.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The rounded value, or nothing without a limit or a side.

    Raises:
        OverflowError: If the value is too small to hold.
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    if not limit or side == 0:
        return None
    return _rounded_beside(limit.value(), precision, rounding_mode, side < 0)


def _short_quotient(
    x: BigDecimal, y: BigDecimal, precision: Int
) raises BaseError -> Optional[BigDecimal]:
    """Returns `x / y` if it has at most `precision + 2` digits.

    A longer one, or one that does not end, is not on a rounding boundary,
    and the loop settles a value next to it.

    Args:
        x: The numerator, positive.
        y: The denominator, positive.
        precision: The significant digits wanted.

    Returns:
        The exact quotient, or nothing.

    Raises:
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    var n = BigDecimal(x.coefficient.copy(), 0, False)
    var m = BigDecimal(y.coefficient.copy(), 0, False)
    var quotient = n.true_divide(m, precision + 2, RoundingMode.ROUND_DOWN)
    if quotient.multiply(m) != n:
        return None
    quotient.scale += x.scale - y.scale
    return quotient^


def _exact_root(x: BigDecimal) raises BaseError -> Optional[BigDecimal]:
    """Returns the square root if it is a decimal number.

    Args:
        x: The square, positive.

    Returns:
        The exact root, or nothing.

    Raises:
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    # An odd scale would make a ten part of the square.
    var odd = x.scale % 2 != 0
    var square = BigDecimal(
        x.coefficient.multiply_by_power_of_ten(1) if odd else (
            x.coefficient.copy()
        ),
        0,
        False,
    )
    var root = square.sqrt(
        square.number_of_digits() // 2 + 2, RoundingMode.ROUND_DOWN
    )
    if root.multiply(root) != square:
        return None
    root.scale += (x.scale + (1 if odd else 0)) // 2
    return root^


def _square_against(
    factor: Int, y: BigDecimal, bound: Int, exponent: Int
) raises BaseError -> Int:
    """Returns the sign of `factor * y^2 - bound`, if the next term of the
    series cannot change it.

    Args:
        factor: `2` or `3`.
        y: The value, not negative.
        bound: `1` or `3`.
        exponent: Below `0`. The next term is smaller by about twice as many
            places.

    Returns:
        `1` or `-1`, or `0` if the two are too close. They are never equal,
        since the root of `bound / factor` is irrational.

    Raises:
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    if y.is_zero() or y.adjusted() <= -2:
        return -1
    if y.adjusted() >= 2:
        return 1
    var difference = (
        y.multiply(y).multiply(BigDecimal(factor)).subtract(BigDecimal(bound))
    )
    if difference.adjusted() < 2 * exponent + 7:
        return 0
    return -1 if difference.sign else 1
