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
"""Implements the circular and hyperbolic functions of `BigComplex`.

With `h` for the part a hyperbolic function takes and `t` for the part a
circular one takes, every part of a sine or cosine is one product, such as
`sinh(h) cos(t)`. Every part of a tangent is one of

    sin(t) cos(t) / (cos(t)^2 + sinh(h)^2)
    sinh(h) cosh(h) / (cos(t)^2 + sinh(h)^2)

Nothing cancels in these, so a part keeps its digits however small it is.

With neither `h` nor `t` zero, no such part is rational, so a deciding loop
always ends. But it can come closer to a rounding boundary than any
reasonable width shows: next to zero, and for a tangent far from the axis its
circular functions run along, where one part is close to `1`. Those parts are
answered from the side they are on.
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
from decimo.bigdecimal.arithmetics import checked_scale
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigdecimal.exponential import (
    _guard_digits,
    _rounded_beside,
    _settled_answer,
    _significant_digits,
)
from decimo.bigdecimal.hyperbolic import (
    HYPERBOLIC_SLACK,
    _saturation_magnitude,
    cosh as _cosh,
    sinh as _sinh,
)
from decimo.bigdecimal.trigonometric import (
    TRIG_SLACK,
    _cosine_in_binary,
    _sine_in_binary,
)
from decimo.errors import OverflowError
from decimo.rounding_mode import RoundingMode


comptime _PRODUCT_SLACK = 10 * (HYPERBOLIC_SLACK + TRIG_SLACK + 1)
"""Units in the last place a product of two factors may be off.

The bounds of the factors and the rounding of the product add up as relative
errors. A relative error is worth up to ten times as many units after the
leading digit changes.
"""

comptime _TANGENT_SLACK = 40 * (HYPERBOLIC_SLACK + TRIG_SLACK)
"""Units in the last place a part of a tangent may be off.

The numerator is a product of two factors, off by eight units as a relative
error. The denominator is a sum of two squares, off by eight as well. The
roundings add less than four, which makes twenty, times ten for the leading
digit. This is above that.
"""

comptime _LARGEST_TANGENT = 3_000_000_000_000_000_000
"""The size of `h` past which `sin(t) cos(t) / (cos(t)^2 + sinh(h)^2)` is too
small to hold. It is below `4 e^(-2|h|)`, and the smallest value a
`BigDecimal` holds is about `e^(-5.31E+18)`.
"""


def sin(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises -> BigComplex:
    """Returns the sine, each part correctly rounded.

    `sin(a + bi)` is `sin(a) cosh(b) + i cos(a) sinh(b)`.

    Args:
        z: The value.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The sine.

    Raises:
        ValueError: If the precision is not positive.
        OverflowError: If a part is too large or too small to hold.
        Error: Propagated from the `BigDecimal` functions.
    """
    _check_precision(precision, "BigComplex.sin()")
    return BigComplex(
        _product[False, True](z.imag, z.real, precision, rounding_mode),
        _product[True, False](z.imag, z.real, precision, rounding_mode),
    )


def cos(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises -> BigComplex:
    """Returns the cosine, each part correctly rounded.

    `cos(a + bi)` is `cos(a) cosh(b) - i sin(a) sinh(b)`.

    Args:
        z: The value.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The cosine.

    Raises:
        ValueError: If the precision is not positive.
        OverflowError: If a part is too large or too small to hold.
        Error: Propagated from the `BigDecimal` functions.
    """
    _check_precision(precision, "BigComplex.cos()")
    var imag = _product[True, True](
        z.imag, z.real, precision, _mirrored(rounding_mode)
    )
    return BigComplex(
        _product[False, False](z.imag, z.real, precision, rounding_mode),
        imag.copy_negate(),
    )


def tan(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises -> BigComplex:
    """Returns the tangent, each part correctly rounded.

    Args:
        z: The value.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The tangent.

    Raises:
        ValueError: If the precision is not positive.
        OverflowError: If a part is too large or too small to hold.
        Error: Propagated from the `BigDecimal` functions.
    """
    _check_precision(precision, "BigComplex.tan()")
    return BigComplex(
        _tangent_part[False](z.imag, z.real, precision, rounding_mode),
        _tangent_part[True](z.imag, z.real, precision, rounding_mode),
    )


def sinh(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises -> BigComplex:
    """Returns the hyperbolic sine, each part correctly rounded.

    `sinh(a + bi)` is `sinh(a) cos(b) + i cosh(a) sin(b)`.

    Args:
        z: The value.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The hyperbolic sine.

    Raises:
        ValueError: If the precision is not positive.
        OverflowError: If a part is too large or too small to hold.
        Error: Propagated from the `BigDecimal` functions.
    """
    _check_precision(precision, "BigComplex.sinh()")
    return BigComplex(
        _product[True, False](z.real, z.imag, precision, rounding_mode),
        _product[False, True](z.real, z.imag, precision, rounding_mode),
    )


def cosh(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises -> BigComplex:
    """Returns the hyperbolic cosine, each part correctly rounded.

    `cosh(a + bi)` is `cosh(a) cos(b) + i sinh(a) sin(b)`.

    Args:
        z: The value.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The hyperbolic cosine.

    Raises:
        ValueError: If the precision is not positive.
        OverflowError: If a part is too large or too small to hold.
        Error: Propagated from the `BigDecimal` functions.
    """
    _check_precision(precision, "BigComplex.cosh()")
    return BigComplex(
        _product[False, False](z.real, z.imag, precision, rounding_mode),
        _product[True, True](z.real, z.imag, precision, rounding_mode),
    )


def tanh(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises -> BigComplex:
    """Returns the hyperbolic tangent, each part correctly rounded.

    Args:
        z: The value.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The hyperbolic tangent.

    Raises:
        ValueError: If the precision is not positive.
        OverflowError: If a part is too large or too small to hold.
        Error: Propagated from the `BigDecimal` functions.
    """
    _check_precision(precision, "BigComplex.tanh()")
    return BigComplex(
        _tangent_part[True](z.real, z.imag, precision, rounding_mode),
        _tangent_part[False](z.real, z.imag, precision, rounding_mode),
    )


# ===----------------------------------------------------------------------=== #
# The four factors
# ===----------------------------------------------------------------------=== #


def _hyperbolic[is_sine: Bool](h: BigDecimal, width: Int) raises -> BigDecimal:
    """Returns `sinh(h)` or `cosh(h)`, within `HYPERBOLIC_SLACK` units.

    Parameters:
        is_sine: Whether to return the hyperbolic sine.

    Args:
        h: The argument.
        width: The significant digits.

    Returns:
        The value.

    Raises:
        OverflowError: If the value is too large to hold.
        Error: Propagated from the `BigDecimal` functions.
    """
    # Next to zero the value is `h`, or `1`, to the last digit. The kernels
    # would add a tiny `h` to `1` exactly, digit by digit.
    if h.is_zero() or 2 * h.adjusted() < -width - 1:
        return h.copy() if is_sine else BigDecimal.one()
    comptime if is_sine:
        return _sinh(h, width)
    else:
        return _cosh(h, width)


def _circular[is_sine: Bool](t: BigDecimal, width: Int) raises -> BigDecimal:
    """Returns `sin(t)` or `cos(t)`, within `TRIG_SLACK` units.

    Parameters:
        is_sine: Whether to return the sine.

    Args:
        t: The angle.
        width: The significant digits.

    Returns:
        The value.

    Raises:
        Error: Propagated from the `BigDecimal` functions.
    """
    if t.is_zero() or 2 * t.adjusted() < -width - 1:
        return t.copy() if is_sine else BigDecimal.one()
    comptime if is_sine:
        return _sine_in_binary(t, width)
    else:
        return _cosine_in_binary(t, width)


def _times(x: BigDecimal, y: BigDecimal, width: Int = 0) raises -> BigDecimal:
    """Returns `x * y`, without a limit on its scale.

    `multiply()` checks the scale of the exact product, which can be out of
    range when that of the rounded answer is not. `_in_range()` checks the
    answer.

    Args:
        x: One factor.
        y: The other factor.
        width: The significant digits, or `0` for the exact product.

    Returns:
        The product.

    Raises:
        Error: Propagated from the `BigDecimal` arithmetic.
    """
    var product = BigDecimal(x.coefficient.copy(), 0, x.sign).multiply(
        BigDecimal(y.coefficient.copy(), 0, y.sign), width
    )
    product.scale += x.scale + y.scale
    return product^


def _over(x: BigDecimal, y: BigDecimal, width: Int) raises -> BigDecimal:
    """Returns `x / y`, without a limit on its scale.

    Args:
        x: The numerator.
        y: The denominator, not zero.
        width: The significant digits.

    Returns:
        The quotient.

    Raises:
        Error: Propagated from the `BigDecimal` arithmetic.
    """
    var quotient = BigDecimal(x.coefficient.copy(), 0, x.sign).true_divide(
        BigDecimal(y.coefficient.copy(), 0, y.sign), width
    )
    quotient.scale += x.scale - y.scale
    return quotient^


def _in_range(var answer: BigDecimal) raises -> BigDecimal:
    """Returns the answer, or raises if its scale is out of range.

    Args:
        answer: A part, rounded.

    Returns:
        The same part.

    Raises:
        OverflowError: If the part is too large or too small to hold.
    """
    _ = checked_scale(answer.scale, "BigComplex")
    return answer^


# ===----------------------------------------------------------------------=== #
# Sine and cosine
# ===----------------------------------------------------------------------=== #


def _product[
    h_is_sine: Bool, t_is_sine: Bool
](
    h: BigDecimal, t: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises -> BigDecimal:
    """Returns a hyperbolic function of `h` times a circular one of `t`,
    correctly rounded.

    Parameters:
        h_is_sine: Whether the first factor is `sinh(h)`, not `cosh(h)`.
        t_is_sine: Whether the second factor is `sin(t)`, not `cos(t)`.

    Args:
        h: The argument of the hyperbolic function.
        t: The angle.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The product. A zero has the sign of the factors.

    Raises:
        OverflowError: If the product is too large or too small to hold.
        Error: If the rounding could not be decided.
    """
    if (h_is_sine and h.is_zero()) or (t_is_sine and t.is_zero()):
        var h_sign = h_is_sine and h.sign
        var t_sign = _circular[t_is_sine](t, _START).sign
        return _signed_zero(h_sign != t_sign)
    if h.is_zero():
        comptime if t_is_sine:
            return t.sin(precision, rounding_mode)
        else:
            return t.cos(precision, rounding_mode)
    if t.is_zero():
        comptime if h_is_sine:
            return h.sinh(precision, rounding_mode)
        else:
            return h.cosh(precision, rounding_mode)

    if _is_small(h, t, precision):
        var limit = BigDecimal.one()
        comptime if h_is_sine:
            limit = h.copy()
        comptime if t_is_sine:
            limit = _times(limit, t)
        if _is_beside(limit, h, t, precision):
            # The logarithms of the four factors, each over its own limit,
            # start with `h^2 / 6` for `sinh(h)`, `h^2 / 2` for `cosh(h)`,
            # `-t^2 / 6` for `sin(t)` and `-t^2 / 2` for `cos(t)`. All four
            # terms of fourth order are negative.
            var side = _side_of_squares(
                h, 1 if h_is_sine else 3, t, 1 if t_is_sine else 3
            )
            if side != 0:
                return _in_range(
                    _rounded_beside(limit, precision, rounding_mode, side < 0)
                )

    var width = precision + _START
    var widest = _widest(BigComplex(h, t), precision)
    while width <= widest:
        var settled = _settled_answer(
            _times(
                _hyperbolic[h_is_sine](h, width),
                _circular[t_is_sine](t, width),
                width,
            ),
            width,
            _PRODUCT_SLACK,
            precision,
            rounding_mode,
        )
        if settled:
            return _in_range(settled.take())
        width += width - precision
    raise _undecided("BigComplex")


def _is_small(h: BigDecimal, t: BigDecimal, precision: Int) -> Bool:
    """Returns whether both parts are so small that a direct answer may do.

    Args:
        h: One part, not zero.
        t: The other part, not zero.
        precision: The significant digits wanted.

    Returns:
        Whether both squares are below the last of those digits.
    """
    return 2 * max(h.adjusted(), t.adjusted()) + 3 < -precision


def _is_beside(
    limit: BigDecimal, h: BigDecimal, t: BigDecimal, precision: Int
) -> Bool:
    """Returns whether a part is too close to its limit for the difference to
    reach the last digit.

    Args:
        limit: What the part is next to zero, to first order.
        h: One part, not zero.
        t: The other part, not zero.
        precision: The significant digits wanted.

    Returns:
        Whether only the side of the limit counts.
    """
    # The part is `limit * (1 + v)` with `|v|` below `10^size`: each square is
    # below `10^(2 * adjusted + 2)`, and they count at most four thirds.
    var size = 2 * max(h.adjusted(), t.adjusted()) + 3
    var room = _significant_digits(limit) + _guard_digits(limit, precision)
    return size <= -room


def _side_of_squares(
    h: BigDecimal, p: Int, t: BigDecimal, q: Int
) raises -> Int:
    """Returns the sign of `p h^2 - q t^2` when the fourth powers cannot
    change it.

    Args:
        h: One part, below `0.1` in size and not zero.
        p: Its weight, `1` or `3`.
        t: The other part, below `0.1` in size and not zero.
        q: Its weight, `1` or `3`.

    Returns:
        The sign. `-1` if the two terms are equal, since the fourth powers
        then decide and are negative. `0` if the difference is so small that
        the fourth powers could matter.

    Raises:
        Error: Propagated from the `BigDecimal` arithmetic.
    """
    # Far apart, the exponents settle it.
    var gap = h.adjusted() - t.adjusted()
    if gap >= 2:
        return 1
    if gap <= -2:
        return -1
    # Shifted next to one, since a square may be too small to hold.
    var shift = max(h.adjusted(), t.adjusted())
    var x = BigDecimal(h.coefficient.copy(), h.scale + shift, h.sign)
    var y = BigDecimal(t.coefficient.copy(), t.scale + shift, t.sign)
    var difference = (
        x.multiply(x)
        .multiply(BigDecimal(p))
        .subtract(y.multiply(y).multiply(BigDecimal(q)))
    )
    if difference.is_zero():
        return -1
    # The fourth powers add less than `10^5`, and later ones far less, times
    # the square of the shift.
    if difference.adjusted() <= 2 * shift + 6:
        return 0
    return -1 if difference.sign else 1


# ===----------------------------------------------------------------------=== #
# Tangent
# ===----------------------------------------------------------------------=== #


def _tangent_part[
    is_hyperbolic: Bool
](
    h: BigDecimal, t: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises -> BigDecimal:
    """Returns one part of a tangent, correctly rounded.

    With `D` for `cos(t)^2 + sinh(h)^2`, that is `sinh(h) cosh(h) / D` or
    `sin(t) cos(t) / D`. The first is the imaginary part of `tan(t + hi)` and
    the real part of `tanh(h + ti)`, the second the other part of each.

    Parameters:
        is_hyperbolic: Whether to return the first.

    Args:
        h: The argument of the hyperbolic functions.
        t: The angle.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The part.

    Raises:
        OverflowError: If the part is too large or too small to hold.
        Error: If the rounding could not be decided.
    """
    var limit = h.copy() if is_hyperbolic else t.copy()
    if limit.is_zero():
        return _signed_zero(limit.sign)
    comptime if is_hyperbolic:
        if t.is_zero():
            return h.tanh(precision, rounding_mode)
        var side = _side_of_one(h, t, precision)
        if side != 0:
            var one = BigDecimal.one()
            one.sign = h.sign
            return _rounded_beside(one, precision, rounding_mode, side < 0)
    else:
        if h.is_zero():
            return t.tan(precision, rounding_mode)
        if h.compare_absolute(BigDecimal(_LARGEST_TANGENT)) > 0:
            raise OverflowError(
                message="The result is too small to represent.",
                function="BigComplex",
            )

    if _is_small(h, t, precision) and _is_beside(limit, h, t, precision):
        # `tan(z)` is `z + z^3 / 3 + ...`, so the two parts are
        # `t (1 + t^2 / 3 - h^2)` and `h (1 + t^2 - h^2 / 3)`.
        var side = -_side_of_squares(
            h, 1 if is_hyperbolic else 3, t, 3 if is_hyperbolic else 1
        )
        if side != 0:
            return _in_range(
                _rounded_beside(limit, precision, rounding_mode, side < 0)
            )

    var width = precision + _START
    var widest = _widest(BigComplex(h, t), precision)
    while width <= widest:
        var cosine = _circular[False](t, width)
        var sine = _hyperbolic[True](h, width)
        # A square so much smaller than the other does not count, and
        # `add()` need not see it.
        var bottom: BigDecimal
        var gap = cosine.adjusted() - sine.adjusted()
        if 2 * gap > width + 4:
            bottom = _times(cosine, cosine, width)
        elif 2 * gap < -width - 4:
            bottom = _times(sine, sine, width)
        else:
            bottom = _times(cosine, cosine, width).add(
                _times(sine, sine, width), width
            )
        var top: BigDecimal
        comptime if is_hyperbolic:
            top = _times(sine, _hyperbolic[False](h, width), width)
        else:
            top = _times(_circular[True](t, width), cosine, width)
        var settled = _settled_answer(
            _over(top, bottom, width),
            width,
            _TANGENT_SLACK,
            precision,
            rounding_mode,
        )
        if settled:
            return _in_range(settled.take())
        width += width - precision
    raise _undecided("BigComplex")


def _side_of_one(h: BigDecimal, t: BigDecimal, precision: Int) raises -> Int:
    """Returns the side of `1` that `|sinh(h) cosh(h) / D|` is on, for an `h`
    so large that the difference does not reach the last digit.

    With `q = e^(-2|h|)` and `c = cos(2t)`, the value is
    `(1 - q^2) / (1 + 2cq + q^2)`, which is below one by
    `2q (c + q) / (1 + 2cq + q^2)`.

    Args:
        h: The argument of the hyperbolic functions, not zero.
        t: The angle, not zero.
        precision: The significant digits wanted.

    Returns:
        `-1` for below one, `1` for above, and `0` if `h` is not that large,
        or if `c` and `-q` are too close to tell. That takes an angle with
        about as many digits as `h` is large, and the loop reaches as far.

    Raises:
        Error: Propagated from the `BigDecimal` functions.
    """
    var one = BigDecimal.one()
    var room = 2 + _guard_digits(one, precision)
    if h.compare_absolute(_saturation_magnitude(room)) <= 0:
        return 0
    var c = _circular[False](t.add(t), _START)
    if not c.sign:
        return -1
    # `q` is below `10^(-0.868 |h|)`.
    var places = BigDecimal(1 - c.adjusted())
    if places < abs(h).multiply(BigDecimal("0.868")):
        return 1
    return 0
