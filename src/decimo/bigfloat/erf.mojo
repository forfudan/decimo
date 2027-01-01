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


"""The error function and its complement.

    erf(x)  = 2/sqrt(pi) * integral of e^(-t^2) from 0 to x
    erfc(x) = 1 - erf(x)

Two series do all the work.

- Near zero, a series whose terms are all positive, so nothing cancels:

      erf(x) = 2/sqrt(pi) x e^(-x^2) (1 + t/3 + t^2/(3 5) + ...),  t = 2 x^2

- For a large `x`, an asymptotic series:

      erfc(x) = e^(-x^2) / (x sqrt(pi)) (1 - 1/t + (1 3)/t^2 - ...),  t = 2 x^2

  The terms alternate, and what is left out after any of them is smaller than
  the next one. The smallest is about `e^(-x^2)`, so the series reaches the
  last bit once `x^2` is above `ln 2` times the bits wanted.

In between, `erfc(x)` is `1 - erf(x)` with as many more bits as the
subtraction loses, which is known in advance: about `x^2 / ln 2`. The other way
round, `erf(x)` close to 1 is `1 - erfc(x)` with that many fewer bits.

Except at zero, `erf` comes close to 1 and -1, and `erfc` to 0, 1 and 2, without
reaching them. Where the difference is below a guard unit, only its side
matters, and the functions answer directly.
"""

from std.bit import bit_width

import decimo.bigfloat.arithmetics as bigfloat_arithmetics
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.constants import pi
from decimo.bigfloat.exponential import (
    exp_at_width,
    round_by_deciding_at,
    sqrt,
)
from decimo.bigfloat.rounding import (
    checked_precision,
    leading_bit_position,
    rounded_beside,
)
from decimo.bigint.bigint import BigInt
from decimo.errors import BaseError, OverflowError
from decimo.rounding_mode import RoundingMode


comptime ERF_SLACK = 4
"""Units in the last place the two kernels may be off by.

Each works with enough extra bits that its own steps cost less than one unit,
and rounds once at the end.
"""

comptime _LARGEST_LEADING_BIT = 32
"""The leading bit from which `erfc` is out of range for sure.

`erfc(2^32)` is about `2^(-2^64.5)`, below the smallest exponent. The exact
limit is lower, near `2.5E+9`, and the exponential finds it.
"""


# ===----------------------------------------------------------------------=== #
# The two series
# ===----------------------------------------------------------------------=== #


def _bits_of_decay(x: BigFloat) raises BaseError -> Int:
    """`x^2 / ln 2`, the bits by which `e^(-x^2)` is below one, rounded up.

    Args:
        x: The argument, finite, not zero and below `2^31` in magnitude.

    Returns:
        The count, or a few more.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if leading_bit_position(x) < BigInt(-1):
        return 1
    # `x` to 32 places, rounded up, and `1/ln 2` as `6196328019 / 2^32`.
    var places = x.exponent + 32
    var fixed: BigInt
    if places >= 0:
        fixed = x.significand << places
    else:
        fixed = (x.significand >> -places) + BigInt.one()
    return ((fixed * fixed * BigInt(6196328019)) >> 96).to_int() + 1


def _is_past(x: BigFloat, bits: Int) raises BaseError -> Bool:
    """Whether `e^(-x^2)` is below `2^-bits`.

    Args:
        x: The argument, finite and not zero.
        bits: The bits in question.

    Returns:
        True when it surely is. Close to the limit it may say no.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if leading_bit_position(x) >= BigInt(31):
        return True
    return _bits_of_decay(x) > bits + 5


def _erf_near_zero(x: BigFloat, working: Int) raises BaseError -> BigFloat:
    """`erf(x)` by the series that has no cancellation.

    Args:
        x: The argument, positive, with `x^2` below about `working`.
        working: The bits to work in.

    Returns:
        The value, within a few units of `working` bits for each doubling of
        `working`.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    # `2/sqrt(pi) = sqrt(4/pi)`.
    var result = bigfloat_arithmetics.multiply(
        x,
        sqrt(
            bigfloat_arithmetics.divide(
                BigFloat.from_int(4, 3), pi(working + 2), working + 2
            ),
            working,
        ),
        working,
    )
    var leading = leading_bit_position(x)
    if leading < BigInt(-(working // 2) - 2):
        # The next term is `x^2/3` as large.
        return result^
    # The exponent is needed to an absolute error of one unit.
    var whole = max(leading.to_int() * 2 + 2, 0)
    var square = bigfloat_arithmetics.multiply(x, x, working + whole)
    var decay = exp_at_width(-square, working)
    result = bigfloat_arithmetics.multiply(result, decay, working)
    return bigfloat_arithmetics.multiply(
        result, _sum_of_odd_factorials(square, working), working
    )


def _sum_of_odd_factorials(
    square: BigFloat, working: Int
) raises BaseError -> BigFloat:
    """`1 + t/3 + t^2/(3 5) + t^3/(3 5 7) + ...` for `t = 2 square`.

    Args:
        square: Half the argument of the series, positive.
        working: The bits the sum has to be good to.

    Returns:
        The sum.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    The terms are collected in `m` sums, one for each power of `t` below `m`,
    so that most steps only divide by a small integer:

        sum of t^i (c(i) + c(m + i) t^m + c(2m + i) t^2m + ...),  i < m

    This is Smith's method. A sum is multiplied by `t^i` at the end, and its
    error with it, so the scale carries the bits of `t^m`.
    """
    # A `t` above one makes the terms grow at first, and there can then be a
    # few of them for each bit. The count only decides the size of a block.
    var leading = (leading_bit_position(square) + BigInt(2)).to_int()
    var terms = working if leading >= 0 else working // -leading + 1
    var block = 1
    while block * block < terms and block < 64:
        block += 1
    var scale = (
        working + Int(bit_width(UInt(working))) + 8 + block * max(leading, 0)
    )
    var shift = scale + square.exponent + 1
    var t = square.significand << shift if shift >= 0 else (
        square.significand >> -shift
    )
    var powers = List[BigInt](capacity=block + 1)
    powers.append(BigInt.one() << scale)
    for i in range(1, block + 1):
        powers.append((powers[i - 1] * t) >> scale)

    var sums = List[BigInt](capacity=block)
    for _ in range(block):
        sums.append(BigInt.zero())
    var term = powers[0].copy()
    var odd = 1
    while not term.is_zero():
        for i in range(block):
            sums[i] += term
            odd += 2
            term = term.truncate_divide(BigInt(odd))
        term = (term * powers[block]) >> scale
    var total = sums[0].copy()
    for i in range(1, block):
        total += (sums[i] * powers[i]) >> scale
    return BigFloat.from_rounded_parts(total, -scale, working, False)


def _scale_far_out(working: Int) -> Int:
    """The bits of the fixed point `_erfc_far_out()` sums in.

    Args:
        working: The bits the result has to be good to.

    Returns:
        A few more, for the truncation of the terms.
    """
    return working + Int(bit_width(UInt(working))) + 8


def _erfc_far_out(x: BigFloat, working: Int) raises BaseError -> BigFloat:
    """`erfc(x)` by its asymptotic series.

    Args:
        x: The argument, positive, with `e^(-x^2)` below
            `2^-_scale_far_out(working)`, or the terms never reach zero.
        working: The bits to work in.

    Returns:
        The value, within a few units of `working` bits for each doubling of
        `working`.

    Raises:
        OverflowError: If the value is too small to represent.
        BaseError: Propagated from the arithmetic.
    """
    if leading_bit_position(x) >= BigInt(_LARGEST_LEADING_BIT):
        raise OverflowError(
            message="The result is too small to represent.",
            function="erfc()",
        )
    var whole = leading_bit_position(x).to_int() * 2 + 2
    var square = bigfloat_arithmetics.multiply(x, x, working + max(whole, 0))
    var decay = exp_at_width(-square, working)

    # `1 - 1/t + (1 3)/t^2 - (1 3 5)/t^3 + ...` in fixed point.
    var scale = _scale_far_out(working)
    var inverse = bigfloat_arithmetics.divide(
        BigFloat.power_of_two(-1), square, scale
    )
    var shift = scale + inverse.exponent
    var step = inverse.significand << shift if shift >= 0 else (
        inverse.significand >> -shift
    )
    var term = BigInt.one() << scale
    var total = BigInt.zero()
    var odd = 1
    while not term.is_zero():
        if odd % 4 == 1:
            total += term
        else:
            total -= term
        term = (term * step * BigInt(odd)) >> scale
        odd += 2

    var result = bigfloat_arithmetics.multiply(
        decay,
        BigFloat.from_rounded_parts(total, -scale, working, False),
        working,
    )
    return bigfloat_arithmetics.divide(
        result,
        bigfloat_arithmetics.multiply(
            x, sqrt(pi(working + 2), working), working
        ),
        working,
    )


# ===----------------------------------------------------------------------=== #
# The kernels
# ===----------------------------------------------------------------------=== #


def erf_at_width(x: BigFloat, width: Int) raises BaseError -> BigFloat:
    """`erf(x)` to `width` bits.

    Args:
        x: The argument, finite and not zero.
        width: The bits wanted.

    Returns:
        The value, within `ERF_SLACK` units of the last place.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var result: BigFloat
    if _is_past(x, width):
        result = BigFloat.from_int(1, width)
    else:
        var magnitude = abs(x)
        var working = width + Int(bit_width(UInt(width))) + 16
        # `erfc(x)` is below `e^(-x^2)`, so only this many of its bits reach
        # into the result. The count of decay may be five too large.
        var needed = working - _bits_of_decay(x) + 5
        if _is_past(x, _scale_far_out(needed)):
            result = bigfloat_arithmetics.subtract(
                BigFloat.from_int(1, 1),
                _erfc_far_out(magnitude, needed),
                working,
            )
        else:
            result = _erf_near_zero(magnitude, working)
    return BigFloat.from_rounded_parts(
        result.significand, result.exponent, width, x.sign
    )


def erfc_at_width(x: BigFloat, width: Int) raises BaseError -> BigFloat:
    """`erfc(x)` to `width` bits.

    Args:
        x: The argument, finite and not zero.
        width: The bits wanted.

    Returns:
        The value, within `ERF_SLACK` units of the last place.

    Raises:
        OverflowError: If the value is too small to represent.
        BaseError: Propagated from the arithmetic.
    """
    var one = BigFloat.from_int(1, 1)
    var working = width + Int(bit_width(UInt(width))) + 16
    if x.sign:
        return bigfloat_arithmetics.add(
            one, erf_at_width(abs(x), working), width
        )
    if _is_past(x, _scale_far_out(working)):
        var far = _erfc_far_out(x, working)
        return BigFloat.from_rounded_parts(
            far.significand, far.exponent, width, False
        )
    # `erfc(x)` is above `e^(-x^2) / (2x + 1)`.
    working += _bits_of_decay(x)
    var leading = leading_bit_position(x)
    if leading > BigInt.zero():
        working += leading.to_int() + 1
    return bigfloat_arithmetics.subtract(
        one, _erf_near_zero(x, working + 1), width
    )


# ===----------------------------------------------------------------------=== #
# The functions
# ===----------------------------------------------------------------------=== #


def erf(
    x: BigFloat,
    precision: Int,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError -> BigFloat:
    """The error function of a value, correctly rounded.

    Args:
        x: The argument.
        precision: How many bits the result keeps. Must be positive.
        rounding_mode: Which way to round.

    Returns:
        The float of `precision` bits nearest `erf(x)`.

    Raises:
        ValueError: If `precision` is not positive.
        OverflowError: If `x` is too close to the smallest exponent to work
            with.
        BaseError: Propagated from the arithmetic.

    Notes:

    A zero gives a zero of the same sign, and an infinity gives one with its
    sign, as in C.
    """
    _ = checked_precision(precision, "erf()")
    if x.is_nan():
        return BigFloat.nan(precision)
    if x.is_zero():
        return BigFloat.zero(precision, x.sign)
    if x.is_infinite():
        return BigFloat.from_int(-1 if x.sign else 1, precision)
    if _is_past(x, precision + 2):
        return rounded_beside(
            BigFloat.from_int(-1 if x.sign else 1, 1),
            precision,
            rounding_mode,
            True,
        )
    return round_by_deciding_at[erf_at_width, ERF_SLACK](
        x, precision, rounding_mode
    )


def erfc(
    x: BigFloat,
    precision: Int,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError -> BigFloat:
    """The complementary error function `1 - erf(x)`, correctly rounded.

    Args:
        x: The argument.
        precision: How many bits the result keeps. Must be positive.
        rounding_mode: Which way to round.

    Returns:
        The float of `precision` bits nearest `erfc(x)`.

    Raises:
        ValueError: If `precision` is not positive.
        OverflowError: If the result is too small to represent.
        BaseError: Propagated from the arithmetic.

    Notes:

    Every bit is right for a large `x` too, where `1 - erf(x)` would keep
    none. A zero gives one, a positive infinity zero and a negative one two,
    as in C.
    """
    _ = checked_precision(precision, "erfc()")
    if x.is_nan():
        return BigFloat.nan(precision)
    if x.is_zero():
        return BigFloat.from_int(1, precision)
    if x.is_infinite():
        if x.sign:
            return BigFloat.from_int(2, precision)
        return BigFloat.zero(precision)
    if leading_bit_position(x) < BigInt(-(precision + 4)):
        # `erfc(x) = 1 - 1.128... x`.
        return rounded_beside(
            BigFloat.from_int(1, 1), precision, rounding_mode, not x.sign
        )
    if x.sign and _is_past(x, precision + 2):
        return rounded_beside(
            BigFloat.from_int(2, 1), precision, rounding_mode, True
        )
    return round_by_deciding_at[erfc_at_width, ERF_SLACK](
        x, precision, rounding_mode
    )
