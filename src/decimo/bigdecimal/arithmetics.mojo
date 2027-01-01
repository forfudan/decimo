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
Implements functions for mathematical operations on BigDecimal objects.
"""

from std import math

from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigdecimal.rounding import round_to_precision_inplace
import decimo.biguint.arithmetics as biguint_arithmetics
from decimo.biguint.biguint import BigUInt
from decimo.errors import BaseError, OverflowError, ZeroDivisionError
from decimo.rounding_mode import RoundingMode
from decimo.str import MAX_SCALE


comptime MAX_ADDED_ZEROS = 100_000_000
"""The most zeros an operation writes after the digits of its operands.

`1E+1000000000000 // 1` has a trillion digits, which no memory holds. Without a
limit the process ends instead of raising."""


def check_added_zeros(
    count: Int, digits: Int, function: String
) raises BaseError:
    """Raises if a result needs far more zeros than its operands have digits.

    Args:
        count: The number of zeros to write.
        digits: The number of digits in the operands. Operands that are that
            long themselves are not refused.
        function: The name of the calling function, for the error message.

    Raises:
        OverflowError: If `count` is above both `MAX_ADDED_ZEROS` and `digits`.
    """
    if count > MAX_ADDED_ZEROS and count > digits:
        raise OverflowError(
            message="The result has too many digits.",
            function=function,
        )


def _check_exact_sum(
    x1: BigDecimal, x2: BigDecimal, function: String
) raises BaseError:
    """Raises if the exact sum of two numbers far apart is too long to write.

    The operand with the smaller scale is filled with zeros, unless it is zero
    itself.
    """
    var zeros = abs(x1.scale - x2.scale)
    ref filled = x1.coefficient if x1.scale < x2.scale else x2.coefficient
    if not filled.is_zero():
        check_added_zeros(
            zeros,
            x1.coefficient.number_of_digits()
            + x2.coefficient.number_of_digits(),
            function,
        )


def checked_scale(scale: Int, function: String) raises BaseError -> Int:
    """Returns a result's scale, or raises if it is out of range.

    Operands' scales are within `MAX_SCALE`, which is a quarter of `Int.MAX`,
    so the sum or difference of two of them cannot wrap before this check
    sees it. Without the check, a scale doubled by squaring wraps silently:
    `10 ** 1E+19` came out as `1E-8446744073709551616`.

    Args:
        scale: The scale the result would have.
        function: The name of the calling function, for the error message.

    Returns:
        The same scale.

    Raises:
        OverflowError: If the scale is beyond `MAX_SCALE` in either
            direction.
    """
    if scale < -MAX_SCALE:
        raise OverflowError(
            message="The result is too large to represent.",
            function=function,
        )
    if scale > MAX_SCALE:
        raise OverflowError(
            message="The result is too small to represent.",
            function=function,
        )
    return scale


@always_inline
def _sign_of_zero_sum(
    x1_sign: Bool, x2_sign: Bool, rounding_mode: RoundingMode
) -> Bool:
    """Returns the sign of a sum that is exactly zero.

    This is the IEEE 754 rule, which Python's `decimal` follows: two zeros of
    the same sign keep it, `-0 + -0 = -0`. Any other zero sum, such as
    `0 + -0` or `x - x`, is `+0`, or `-0` when rounding toward negative
    infinity.

    Args:
        x1_sign: The sign of the first operand.
        x2_sign: The sign of the second operand, as it is added.
        rounding_mode: The rounding mode of the operation.

    Returns:
        True for `-0`.
    """
    if x1_sign == x2_sign:
        return x1_sign
    return rounding_mode == RoundingMode.ROUND_FLOOR


def add(
    x1: BigDecimal,
    x2: BigDecimal,
    precision: Int = 0,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError -> BigDecimal:
    """Returns the sum of two numbers.

    Args:
        x1: The first operand.
        x2: The second operand.
        precision: Optional target significant-digit precision for the
            result. When `0` (default) the function returns the exact
            sum. When `>0` the exact sum is computed and then rounded
            to `precision` significant digits with `rounding_mode`.
        rounding_mode: How to round when `precision > 0`. HALF_EVEN by
            default. It also decides the sign of a zero result.

    Returns:
        The sum of x1 and x2 (exact when `precision == 0`, otherwise
        rounded to `precision` significant digits).

    Notes:

    Rules for addition:
    - When `precision == 0`, the result is exact and its scale is the
      maximum of the two operands' scales.
    - A zero sum keeps the sign of two zeros of the same sign. Any other
      zero sum is `+0`, or `-0` with `ROUND_FLOOR`, as in Python's
      `decimal`.

    Raises:
        OverflowError: If an exact result has far more digits than the
            operands.
        BaseError: If an arithmetic error occurs during computation.
    """
    if precision > 0:
        var shortcut = _rounded_sum_beside_a_far_operand(
            x1, x2, x2.sign, precision, rounding_mode
        )
        if shortcut:
            return shortcut.take()
        var result = add(x1, x2, 0, rounding_mode)
        round_to_precision_inplace(
            result,
            precision,
            rounding_mode,
            remove_extra_digit_due_to_rounding=True,
            fill_zeros_to_precision=False,
        )
        return result^

    # Hot path: same scale and same sign → straight coefficient add.
    # Skips scale alignment, zero-operand probes, and sign branch entirely.
    # A zero sum here is two zeros of the same sign, which keeps it.
    if x1.scale == x2.scale and x1.sign == x2.sign:
        var coef = x1.coefficient + x2.coefficient
        return BigDecimal(coefficient=coef^, scale=x1.scale, sign=x1.sign)

    # Cold tail: differing scale and/or differing sign.
    var max_scale = max(x1.scale, x2.scale)
    var scale_factor1 = (max_scale - x1.scale) if x1.scale < max_scale else 0
    var scale_factor2 = (max_scale - x2.scale) if x2.scale < max_scale else 0
    if scale_factor1 + scale_factor2 > MAX_ADDED_ZEROS:
        _check_exact_sum(x1, x2, "add()")

    # Handle zero operands as special cases for efficiency
    if x1.coefficient.is_zero():
        if x2.coefficient.is_zero():
            return BigDecimal(
                coefficient=BigUInt.zero(),
                scale=max_scale,
                sign=_sign_of_zero_sum(x1.sign, x2.sign, rounding_mode),
            )
        else:
            return x2.extend_precision(scale_factor2)
    if x2.coefficient.is_zero():
        return x1.extend_precision(scale_factor1)

    # `max_scale` is one of the two scales, so at least one of the two scale
    # factors is zero, and `multiply_by_power_of_ten(0)` is a plain copy: a
    # whole coefficient allocated and memcpy'd to produce the value we were
    # already holding. Scale only the operand that needs it and fold the other
    # one in by reference, which costs one allocation on this path instead of
    # two. At these sizes that is most of the operation -- a small `BigUInt`
    # allocation is ~32 ns against ~4 ns of actual arithmetic.
    if scale_factor2 == 0:
        return _combine_scaled_coefficients(
            x1.coefficient.multiply_by_power_of_ten(scale_factor1),
            x2.coefficient,
            x1.sign,
            x2.sign,
            max_scale,
            rounding_mode,
        )
    return _combine_scaled_coefficients(
        x2.coefficient.multiply_by_power_of_ten(scale_factor2),
        x1.coefficient,
        x2.sign,
        x1.sign,
        max_scale,
        rounding_mode,
    )


def _rounded_sum_beside_a_far_operand(
    x1: BigDecimal,
    x2: BigDecimal,
    x2_sign: Bool,
    precision: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> Optional[BigDecimal]:
    """Rounds `x1 + x2` without the digits that lie between the two.

    An exact sum holds every digit from the top of one operand to the bottom
    of the other, and a rounded sum used to be built from it. That is wasted
    work when the gap runs past the precision, and with a gap of `10^18`
    digits the allocation failed and took the process down with it:
    `1E+9223372036854775807 + 1` could not even be caught.

    Args:
        x1: The first operand.
        x2: The second operand. Its own `sign` field is ignored.
        x2_sign: The sign to treat `x2` as having.
        precision: The number of significant digits wanted. Positive.
        rounding_mode: How to round.

    Returns:
        The rounded sum when one operand is far below the other, or nothing
        when the exact sum is no wider than the operands and the precision
        together.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    A zero adds nothing but its scale, and an exact sum keeps the larger
    scale by filling the other operand with zeros. The rounding takes all
    but `precision` digits of them off again, so they are never written.

    For two non-zero operands, take `near` as the one with the larger
    adjusted exponent and `far` as the other. Let `position` be the lower
    of two places: two digits below where the rounding falls, and one digit
    below the last digit of `near`. If `far` sits wholly below `position`,
    any value with the same sign and the same bound gives the same rounding:
    `near` lies on the grid of `10^(position + 1)`, no rounding boundary
    falls strictly within one step of that grid on either side of it, and
    `near + far` lies within that step. So `far` is replaced by
    `10^position`, which keeps the sum `precision + 3` digits wide at most.
    The two-digit margin covers a sum that drops below a power of ten, such
    as `1000 - 10^-50`, where the rounding falls one place lower.
    """
    if x1.coefficient.is_zero() and x2.coefficient.is_zero():
        return None
    if x1.coefficient.is_zero():
        return _rounded_beside_a_far_zero(
            x2, x2_sign, x1.scale, precision, rounding_mode
        )
    if x2.coefficient.is_zero():
        return _rounded_beside_a_far_zero(
            x1, x1.sign, x2.scale, precision, rounding_mode
        )

    var x1_is_near = x1.adjusted() >= x2.adjusted()
    var near_adjusted = x1.adjusted() if x1_is_near else x2.adjusted()
    var near_scale = x1.scale if x1_is_near else x2.scale
    var far_adjusted = x2.adjusted() if x1_is_near else x1.adjusted()
    var position = min(near_adjusted - precision - 2, -near_scale - 1)
    if far_adjusted > position:
        return None

    var stand_in = BigDecimal(
        coefficient=BigUInt.one(),
        scale=-position,
        sign=x2_sign if x1_is_near else x1.sign,
    )
    var result: BigDecimal
    if x1_is_near:
        result = add(x1, stand_in, precision=0)
    else:
        var near = BigDecimal(
            coefficient=x2.coefficient.copy(), scale=x2.scale, sign=x2_sign
        )
        result = add(near, stand_in, precision=0)
    round_to_precision_inplace(
        result,
        precision,
        rounding_mode,
        remove_extra_digit_due_to_rounding=True,
        fill_zeros_to_precision=False,
    )
    return result^


def _rounded_beside_a_far_zero(
    value: BigDecimal,
    sign: Bool,
    zero_scale: Int,
    precision: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> Optional[BigDecimal]:
    """Rounds `value + 0` when the zero's scale is far below `value`'s.

    Args:
        value: The non-zero operand. Its own `sign` field is ignored.
        sign: The sign to treat `value` as having.
        zero_scale: The scale of the zero operand.
        precision: The number of significant digits wanted. Positive.
        rounding_mode: How to round.

    Returns:
        The rounded sum, or nothing when the exact sum is no wider than
        `value` and the precision together.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var room = max(precision - value.coefficient.number_of_digits(), 0)
    if zero_scale - value.scale <= room:
        return None
    var result = BigDecimal(
        coefficient=value.coefficient.multiply_by_power_of_ten(room),
        scale=value.scale + room,
        sign=sign,
    )
    round_to_precision_inplace(
        result,
        precision,
        rounding_mode,
        remove_extra_digit_due_to_rounding=True,
        fill_zeros_to_precision=False,
    )
    return result^


@always_inline
def _combine_scaled_coefficients(
    var scaled: BigUInt,
    other: BigUInt,
    scaled_sign: Bool,
    other_sign: Bool,
    scale: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> BigDecimal:
    """Combines a coefficient we own with one we only borrow.

    Both coefficients are already at `scale`. `scaled` is owned, so the
    same-sign sum and the `scaled > other` difference both run in place and
    allocate nothing further. Only the `other > scaled` difference has to
    build a new magnitude, because the larger operand is the borrowed one.

    Args:
        scaled: The owned coefficient, consumed by this call.
        other: The borrowed coefficient, at the same scale as `scaled`.
        scaled_sign: Sign of the operand `scaled` came from.
        other_sign: Sign of the operand `other` came from.
        scale: Scale shared by both coefficients, and of the result.
        rounding_mode: Decides the sign of a zero result.

    Returns:
        The combined value.
    """
    if scaled_sign == other_sign:
        scaled += other
        return BigDecimal(coefficient=scaled^, scale=scale, sign=scaled_sign)

    if scaled > other:
        scaled -= other
        return BigDecimal(coefficient=scaled^, scale=scale, sign=scaled_sign)

    if other > scaled:
        return BigDecimal(
            coefficient=biguint_arithmetics.subtract(other, scaled),
            scale=scale,
            sign=other_sign,
        )

    # Equal magnitudes with opposite signs.
    return BigDecimal(
        coefficient=BigUInt.zero(),
        scale=scale,
        sign=_sign_of_zero_sum(scaled_sign, other_sign, rounding_mode),
    )


def subtract(
    x1: BigDecimal,
    x2: BigDecimal,
    precision: Int = 0,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError -> BigDecimal:
    """Returns the difference of two numbers.

    Args:
        x1: The first operand (minuend).
        x2: The second operand (subtrahend).
        precision: Optional target significant-digit precision for the
            result. When `0` (default) the function returns the exact
            difference. When `>0` the exact difference is computed
            and then rounded to `precision` significant digits with
            `rounding_mode`.
        rounding_mode: How to round when `precision > 0`. HALF_EVEN by
            default. It also decides the sign of a zero result.

    Returns:
        The difference of x1 and x2 (x1 - x2). Exact when
        `precision == 0`, otherwise rounded to `precision` digits.

    Notes:

    - When `precision == 0`, the result is exact and its scale is the
      maximum of the two operands' scales.
    - A zero difference is `-0` for `-0 - 0`. Any other zero difference,
      such as `x - x`, is `+0`, or `-0` with `ROUND_FLOOR`, as in Python's
      `decimal`.

    Raises:
        OverflowError: If an exact result has far more digits than the
            operands.
        BaseError: If an arithmetic error occurs during computation.
    """
    if precision > 0:
        var shortcut = _rounded_sum_beside_a_far_operand(
            x1, x2, not x2.sign, precision, rounding_mode
        )
        if shortcut:
            return shortcut.take()
        var result = subtract(x1, x2, 0, rounding_mode)
        round_to_precision_inplace(
            result,
            precision,
            rounding_mode,
            remove_extra_digit_due_to_rounding=True,
            fill_zeros_to_precision=False,
        )
        return result^

    # Hot path: same scale → handle without alignment.
    # - Different signs: x1 - (-x2) = x1 + x2 (with sign of x1).
    # - Same sign: subtract smaller magnitude from larger.
    if x1.scale == x2.scale:
        if x1.sign != x2.sign:
            # A zero result here is `-0 - 0` or `0 - -0`, which keeps the
            # sign of `x1`.
            var coef = x1.coefficient + x2.coefficient
            return BigDecimal(coefficient=coef^, scale=x1.scale, sign=x1.sign)
        # Same sign: actual subtraction. The comparison below settles which
        # way round it goes, so `subtract_greater()` is told rather than asked
        # -- `-` would compare the pair a second time to decide whether to
        # raise, for a case this branch has just ruled out.
        if x1.coefficient > x2.coefficient:
            var coef = biguint_arithmetics.subtract_greater(
                x1.coefficient, x2.coefficient
            )
            return BigDecimal(coefficient=coef^, scale=x1.scale, sign=x1.sign)
        elif x2.coefficient > x1.coefficient:
            var coef = biguint_arithmetics.subtract_greater(
                x2.coefficient, x1.coefficient
            )
            return BigDecimal(
                coefficient=coef^, scale=x1.scale, sign=not x1.sign
            )
        else:
            # |x1| == |x2| with the same sign: +0, or -0 with ROUND_FLOOR.
            return BigDecimal(
                coefficient=BigUInt.zero(),
                scale=x1.scale,
                sign=_sign_of_zero_sum(x1.sign, not x2.sign, rounding_mode),
            )

    # Cold tail: differing scale.
    var max_scale = max(x1.scale, x2.scale)
    var scale_factor1 = (max_scale - x1.scale) if x1.scale < max_scale else 0
    var scale_factor2 = (max_scale - x2.scale) if x2.scale < max_scale else 0
    if scale_factor1 + scale_factor2 > MAX_ADDED_ZEROS:
        _check_exact_sum(x1, x2, "subtract()")

    # Handle zero operands as special cases for efficiency
    if x2.coefficient.is_zero():
        if x1.coefficient.is_zero():
            return BigDecimal(
                coefficient=BigUInt.zero(),
                scale=max_scale,
                sign=_sign_of_zero_sum(x1.sign, not x2.sign, rounding_mode),
            )
        else:
            return x1.extend_precision(scale_factor1)
    if x1.coefficient.is_zero():
        var result = x2.extend_precision(scale_factor2)
        result.sign = not result.sign
        return result^

    # `x1 - x2` is `x1 + (-x2)`, so this is the same combination `add()` does
    # with `x2`'s sign flipped, and it avoids the same wasted allocation: only
    # one of the two scale factors can be non-zero, and scaling by zero is a
    # plain copy. See `_combine_scaled_coefficients()`.
    if scale_factor2 == 0:
        return _combine_scaled_coefficients(
            x1.coefficient.multiply_by_power_of_ten(scale_factor1),
            x2.coefficient,
            x1.sign,
            not x2.sign,
            max_scale,
            rounding_mode,
        )
    return _combine_scaled_coefficients(
        x2.coefficient.multiply_by_power_of_ten(scale_factor2),
        x1.coefficient,
        not x2.sign,
        x1.sign,
        max_scale,
        rounding_mode,
    )


def multiply(
    x1: BigDecimal,
    x2: BigDecimal,
    precision: Int = 0,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError -> BigDecimal:
    """Returns the product of two numbers.

    Args:
        x1: The first operand (multiplicand).
        x2: The second operand (multiplier).
        precision: Optional target significant-digit precision for the
            result. When `0` (default) the function returns the exact
            product. When `>0` the exact product is computed and then
            rounded to `precision` significant digits with `rounding_mode`.
        rounding_mode: How to round when `precision > 0`. HALF_EVEN by
            default.

    Returns:
        The product of x1 and x2. Exact when `precision == 0`,
        otherwise rounded to `precision` digits.

    Notes:

    - When `precision == 0`, the result is exact and its scale is the
      sum of the two operands' scales (except for zero).
    - The result's sign follows the standard sign rules for multiplication.

    Raises:
        OverflowError: If the scale of the product is out of range.
        BaseError: If an arithmetic error occurs during computation.
    """
    # Always compute the exact coefficient product first and then round.
    # If we first round the operands to the target precision and then multiply,
    # we may lose accuracy.
    var result = BigDecimal(
        coefficient=x1.coefficient * x2.coefficient,
        scale=x1.scale + x2.scale,
        sign=x1.sign != x2.sign,
    )

    if precision > 0:
        round_to_precision_inplace(
            result,
            precision,
            rounding_mode,
            remove_extra_digit_due_to_rounding=True,
            fill_zeros_to_precision=False,
        )

    # Checked last, since rounding brings a scale past `MAX_SCALE` back.
    _ = checked_scale(result.scale, "multiply()")
    return result^


def multiply_inplace(
    mut x1: BigDecimal,
    x2: BigDecimal,
    precision: Int = 0,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError:
    """Multiplies x1 by x2 in place, avoiding full BigDecimal construction.

    This computes the product and moves the result words into x1,
    avoiding the overhead of constructing a new BigDecimal object.

    Args:
        x1: The first operand (modified in place to hold the result).
        x2: The second operand (multiplier).
        precision: Optional target significant-digit precision for the
            result. When `0` (default) the in-place product is exact.
            When `>0` the exact product is computed and then rounded
            in place to `precision` significant digits with `rounding_mode`.
        rounding_mode: How to round when `precision > 0`. HALF_EVEN by
            default.

    Raises:
        OverflowError: If the scale of the product is out of range.
        BaseError: If an arithmetic error occurs during computation.
    """
    # `x1` is replaced only once the product is known to be in range.
    var result = BigDecimal(
        coefficient=x1.coefficient * x2.coefficient,
        scale=x1.scale + x2.scale,
        sign=x1.sign != x2.sign,
    )

    if precision > 0:
        round_to_precision_inplace(
            result,
            precision,
            rounding_mode,
            remove_extra_digit_due_to_rounding=True,
            fill_zeros_to_precision=False,
        )

    _ = checked_scale(result.scale, "multiply_inplace()")
    x1 = result^


def add_inplace(
    mut x1: BigDecimal,
    x2: BigDecimal,
    precision: Int = 0,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError:
    """Adds x2 to x1 in place.

    This avoids constructing a new BigDecimal for the result.
    Uses BigUInt inplace operations where possible.

    Args:
        x1: The accumulator (modified in place to hold x1 + x2).
        x2: The value to add.
        precision: Optional target significant-digit precision for the
            result. When `0` (default) the in-place sum is exact.
            When `>0` the exact sum is computed and then rounded in
            place to `precision` significant digits with `rounding_mode`.
        rounding_mode: How to round when `precision > 0`. HALF_EVEN by
            default. It also decides the sign of a zero result.

    Raises:
        BaseError: If an arithmetic error occurs during computation.
    """
    add_inplace_signed(x1, x2, x2.sign, precision, rounding_mode)


def add_inplace_signed(
    mut x1: BigDecimal,
    x2: BigDecimal,
    x2_sign: Bool,
    precision: Int = 0,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError:
    """Adds `x2` to `x1` in place, reading `x2`'s sign from `x2_sign`.

    The sign is an argument so that subtraction does not have to build a
    negated `x2` to get one. `subtract_inplace()` used to copy the whole
    coefficient for that, which costs an allocation as soon as it outgrows
    the inline words: `x -= y` was 3.5x `x += y` at a hundred digits, where
    the two do the same arithmetic.

    Args:
        x1: The accumulator, modified in place.
        x2: The value to add. Its own `sign` field is ignored.
        x2_sign: The sign to treat `x2` as having.
        precision: Optional target significant-digit precision. When `0`
            the in-place sum is exact; when `>0` it is rounded in place.
        rounding_mode: How to round when `precision > 0`. It also decides
            the sign of a zero result.

    Raises:
        OverflowError: If an exact result has far more digits than the
            operands.
        BaseError: If an arithmetic error occurs during computation.
    """
    if precision > 0:
        var shortcut = _rounded_sum_beside_a_far_operand(
            x1, x2, x2_sign, precision, rounding_mode
        )
        if shortcut:
            x1 = shortcut.take()
            return

    var max_scale = max(x1.scale, x2.scale)
    var scale_factor1 = (max_scale - x1.scale) if x1.scale < max_scale else 0
    var scale_factor2 = (max_scale - x2.scale) if x2.scale < max_scale else 0
    if scale_factor1 + scale_factor2 > MAX_ADDED_ZEROS:
        _check_exact_sum(x1, x2, "add_inplace_signed()")

    # Handle zero operands
    if x1.coefficient.is_zero():
        if x2.coefficient.is_zero():
            x1.scale = max_scale
            x1.sign = _sign_of_zero_sum(x1.sign, x2_sign, rounding_mode)
        else:
            x1.coefficient = x2.coefficient.multiply_by_power_of_ten(
                scale_factor2
            )
            x1.scale = max_scale
            x1.sign = x2_sign
    elif x2.coefficient.is_zero():
        if scale_factor1 > 0:
            x1.coefficient.multiply_by_power_of_ten_inplace(scale_factor1)
        x1.scale = max_scale
    else:
        # Scale x1 in place if needed
        if scale_factor1 > 0:
            x1.coefficient.multiply_by_power_of_ten_inplace(scale_factor1)

        if x1.sign == x2_sign:
            # Same sign: add magnitudes (use inplace add on x1's coefficient)
            if scale_factor2 == 0:
                biguint_arithmetics.add_inplace(x1.coefficient, x2.coefficient)
            else:
                var coef2 = x2.coefficient.multiply_by_power_of_ten(
                    scale_factor2
                )
                biguint_arithmetics.add_inplace(x1.coefficient, coef2)
            x1.scale = max_scale
        else:
            # Different signs: subtract magnitudes
            var coef2 = (
                x2.coefficient.multiply_by_power_of_ten(
                    scale_factor2
                ) if scale_factor2
                > 0 else x2.coefficient.copy()
            )

            if x1.coefficient > coef2:
                biguint_arithmetics.subtract_inplace(x1.coefficient, coef2)
                x1.scale = max_scale
            elif coef2 > x1.coefficient:
                biguint_arithmetics.subtract_inplace(coef2, x1.coefficient)
                x1.coefficient = coef2^
                x1.scale = max_scale
                x1.sign = x2_sign
            else:
                x1.coefficient = BigUInt.zero()
                x1.scale = max_scale
                x1.sign = _sign_of_zero_sum(x1.sign, x2_sign, rounding_mode)

    if precision > 0:
        round_to_precision_inplace(
            x1,
            precision,
            rounding_mode,
            remove_extra_digit_due_to_rounding=True,
            fill_zeros_to_precision=False,
        )


def subtract_inplace(
    mut x1: BigDecimal,
    x2: BigDecimal,
    precision: Int = 0,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError:
    """Subtracts x2 from x1 in place.

    This avoids constructing a new BigDecimal for the result.

    Args:
        x1: The accumulator (modified in place to hold x1 - x2).
        x2: The value to subtract.
        precision: Optional target significant-digit precision for the
            result. When `0` (default) the in-place difference is
            exact. When `>0` the exact difference is computed and
            then rounded in place to `precision` significant digits
            with `rounding_mode`.
        rounding_mode: How to round when `precision > 0`. HALF_EVEN by
            default. It also decides the sign of a zero result.

    Raises:
        BaseError: If an arithmetic error occurs during computation.
    """
    # Subtracting is adding with the other sign, and the sign travels as an
    # argument rather than as a negated copy of `x2`.
    add_inplace_signed(x1, x2, not x2.sign, precision, rounding_mode)


def true_divide(
    x: BigDecimal,
    y: BigDecimal,
    precision: Int,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError -> BigDecimal:
    """Returns the quotient of two numbers with specified precision.

    Args:
        x: The first operand (dividend).
        y: The second operand (divisor).
        precision: The number of significant digits in the result.
        rounding_mode: How to round the quotient to `precision` digits.
            HALF_EVEN by default. Every mode is decided exactly: the
            division keeps a sticky digit for the standard path and falls
            back to it from the truncated path near any rounding boundary.

    Returns:
        The quotient of x and y, with precision up to `precision`
        significant digits.

    Raises:
        ZeroDivisionError: If the divisor is zero.
        OverflowError: If the scale of the quotient is out of range.

    Notes:

    - If the coefficients can be divided exactly, the number of digits after
        the decimal point is the difference of the scales of the two operands.
    - If the coefficients cannot be divided exactly, the number of digits after
        the decimal point is precision.
    - If the division is not exact, the number of digits after the decimal
        point is calcuated to precision + BUFFER_DIGITS, and the result is
        rounded to precision according to the specified rules.
    """
    # Check for division by zero
    if y.coefficient.is_zero():
        raise ZeroDivisionError(
            message="Division by zero.",
            function="true_divide()",
        )

    # Handle dividend of zero
    if x.coefficient.is_zero():
        return BigDecimal(
            coefficient=BigUInt.zero(),
            scale=checked_scale(x.scale - y.scale, "true_divide()"),
            sign=x.sign != y.sign,
        )

    # For other cases, we use `true_divide_general()` to handle the division
    # This function already considers extra buffer digits.
    # Short divisors are already routed by `BigUInt.floor_divide` to
    # `floor_divide_by_word`, so the fast path is active end-to-end here
    # without a dedicated `BigDecimal` branch.
    #
    # The scale is checked here and not before the division, since the digits
    # of the quotient move it: `1E+M / 0.3` is in range for the largest
    # exponent `M`, and `1E-M / 3` is not.
    var result = true_divide_general(x, y, precision, rounding_mode)
    _ = checked_scale(result.scale, "true_divide()")
    return result^


def true_divide_general(
    x: BigDecimal,
    y: BigDecimal,
    precision: Int,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError -> BigDecimal:
    """Returns the quotient of two numbers with the specified precision.

    Args:
        x: The first operand (dividend).
        y: The second operand (divisor).
        precision: The minimum number of significant digits in the
            result. Should be greater than 0.
        rounding_mode: How to round the quotient to `precision` digits.

    Returns:
        The quotient of x and y with the specified precision.

    Notes:

    This function conduct a division that:
    (1) rounds the result to the specified precision,
    (2) checks the exact division and remove extra trailing zeros.

    The scale of the quotient is not checked, so a function that divides with
    a few digits to spare can use it near the smallest exponent. It has to
    check its own result. Everything else calls `true_divide()`.

    Raises:
        BaseError: If an arithmetic error occurs during computation.
    """

    # Yuhao Zhu:
    # x = a * 10^(-m)
    # y = b * 10^(-n)
    # Let s = extra digits to ensure precision
    # x / y = x * 10^s / y / 10^s = (a * 10^s // b) * 10*(-(m + s - n))
    # We need to ensure that a * 10^s // b has more significant digits than p.
    # A quicker way is to add whole empty words to the dividend.
    # Let n_diff = len(a.words) - len(b.words).
    # We compute extra_words = ceil(precision / DIGITS_PER_WORD) + 2 - n_diff.
    # When n_diff > 0 (dividend larger): fewer extra words needed (may be negative,
    #   meaning we truncate the dividend to avoid computing excess quotient digits).
    # When n_diff < 0 (dividend smaller): more extra words needed to pad up.

    debug_assert[assert_mode="none"](
        precision > 0,
        "Precision should be greater than 0",
    )

    # --- Truncation optimization for oversized operands ---
    # When the divisor is much larger than needed for the requested precision,
    # truncate both operands to avoid expensive division on huge numbers.
    # Example: 262144w / 262144w at precision=50 only needs ~14-word operands.
    #
    # The error bound, in words of `DIGITS_PER_WORD = 18` digits. With `G`
    # guard words the divisor keeps `ceildiv(p, 18) + 2 + G` words, and its
    # leading word can hold a single digit, so it keeps at least
    # `18 * (ceildiv(p, 18) + 1 + G) + 1 >= p + 19 + 18 G` significant digits.
    # Flooring it to those digits is a relative error below
    # `10^-(p + 18 + 18 G)`; the dividend keeps at least as many words, same
    # bound; the quotient of the truncated operands is therefore within a
    # relative `2 * 10^-(p + 18 + 18 G)` of the true one. With `G = 1` that is
    # `p + 36` correct digits for a `p`-digit answer.
    #
    # Which is plenty for rounding, except at a tie: the true quotient can be
    # as close to `...5000...` as it likes, so no guard size decides it. The
    # truncated path looks for that case and falls back to the standard path
    # (see `_true_divide_general_truncated()`). The guard used to be 4, which
    # only made the tie improbable.
    comptime TRUNCATION_GUARD = 1
    var needed_divisor_words = (
        math.ceildiv(precision, BigUInt.DIGITS_PER_WORD) + 2 + TRUNCATION_GUARD
    )

    if len(y.coefficient.words) > needed_divisor_words:
        return _true_divide_general_truncated(
            x, y, precision, needed_divisor_words, rounding_mode
        )

    return _true_divide_general_standard(x, y, precision, rounding_mode)


def _true_divide_general_standard(
    x: BigDecimal, y: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigDecimal:
    """Internal: division on the full operands, no truncation."""
    #
    # How far to pad the dividend. Dividing a `dx`-digit number by a
    # `dy`-digit one gives a quotient of `dx - dy` or `dx - dy + 1` digits, so
    # padding with `s` zeros guarantees at least `dx + s - dy`. We want
    # `precision` significant digits plus a couple to round on.
    #
    # This used to be counted in whole words -- `ceildiv(precision,
    # DIGITS_PER_WORD) + 2` words, ignoring how many digits the operands
    # actually had. At nine digits a word, where it was measured, the default
    # precision of 28 padded a four-word dividend out to ten words and produced
    # a 54-digit quotient to keep 28 of, roughly twice the necessary work, and
    # pushed every intermediate past the point where `BigUInt` keeps its words
    # inline. Counting in digits still wins at eighteen.
    comptime GUARD_DIGITS = 2
    var digits_x = x.coefficient.number_of_digits()
    var digits_y = y.coefficient.number_of_digits()
    var extra_words = math.ceildiv(
        precision + GUARD_DIGITS - digits_x + digits_y, BigUInt.DIGITS_PER_WORD
    )
    var extra_digits = extra_words * BigUInt.DIGITS_PER_WORD

    var coef_x: BigUInt
    # Whether anything was thrown away below the digits we kept. It is not the
    # same question as whether the division came out exact, and rounding needs
    # both -- see the sticky digit below.
    var dropped_something = False
    if extra_words > 0:
        coef_x = biguint_arithmetics.multiply_by_power_of_base(
            x.coefficient, extra_words
        )
    elif extra_words < 0:
        # Dividend already has more than enough words for the desired precision.
        # Truncate low-order words to avoid computing unnecessary quotient
        # digits -- but remember whether they were zero. A dividend that
        # divides exactly once truncated can have been inexact before it, and
        # then a tie in the kept digits has to round up rather than to even.
        for index in range(-extra_words):
            if x.coefficient.words[index] != 0:
                dropped_something = True
                break
        coef_x = biguint_arithmetics.floor_divide_by_power_of_base(
            x.coefficient, -extra_words
        )
    else:
        coef_x = x.coefficient.copy()

    # The division tells us whether it came out exact: the remainder is zero.
    # This used to be answered with `coef * y.coefficient == coef_x`, a whole
    # multiplication at quotient-by-divisor width plus a comparison, for
    # something the division had already worked out and discarded.
    #
    # When `extra_words < 0` we have thrown low-order digits away, so the
    # question is meaningless and the remainder is not worth keeping.
    var remainder = BigUInt.zero_with_capacity(4)
    var coef = biguint_arithmetics.floor_divide_modulo(
        coef_x, y.coefficient, remainder
    )

    # Two guard digits are only enough if the discarded tail can be told from
    # an exact tie. The true quotient is strictly greater than the one we
    # computed whenever anything was left below it -- either a non-zero
    # remainder, or dividend digits dropped before the division ran -- so a
    # tail that reads exactly 5000...0 should round up rather than to even.
    # Nudging the last computed digit off zero says so: it can only ever break
    # a tie, because half is the one tail ending in a zero that a rounding
    # decision balances on.
    #
    # Both halves are needed. A truncated dividend can divide exactly, leaving
    # a zero remainder for a division that was not exact at all:
    # `19058000000000000000000009 / 762320` at precision 1 is just above the
    # tie at 2.5E+19 and must give 3E+19, and reading only the remainder gave
    # 2E+19.
    #
    # Without this the wide padding above was doing the same job by accident,
    # making a false tie merely improbable rather than impossible.
    if dropped_something or not remainder.is_zero():
        var lowest = coef.words[0]
        if lowest % 10 == 0:
            coef.words[0] = lowest + 1

    if extra_words >= 0 and remainder.is_zero():
        # The division is exact, so we need to remove the extra trailing zeros
        # so that the final scale is at least (x.scale - y.scale).
        # If x.scale - y.scale < 0, we can safely remove all trailing zeros.
        # Otherwise, we can remove at most extra digits added.
        # Zeros that keep the scale in range stay: `1E+M / 0.1` is `10E+M`
        # for the largest exponent `M`.
        var num_digits_to_remove = max(
            min(
                extra_digits,
                coef.number_of_trailing_zeros(),
                x.scale + extra_digits - y.scale + MAX_SCALE,
            ),
            0,
        )
        biguint_arithmetics.floor_divide_by_power_of_ten_inplace(
            coef, num_digits_to_remove
        )
        extra_digits -= num_digits_to_remove

    var scale = x.scale + extra_digits - y.scale
    var result = BigDecimal(
        coefficient=coef^,
        scale=scale,
        sign=x.sign != y.sign,
    )
    result.round_to_precision_inplace(
        precision,
        rounding_mode,
        remove_extra_digit_due_to_rounding=True,
        fill_zeros_to_precision=False,
    )
    return result^


def _true_divide_general_truncated(
    x: BigDecimal,
    y: BigDecimal,
    precision: Int,
    needed_divisor_words: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> BigDecimal:
    """Internal: division with truncated oversized operands."""
    var total_y_remove = len(y.coefficient.words) - needed_divisor_words

    # The dividend has to keep as many words as the divisor does. What bounds
    # the error of the truncation is how many significant digits each operand
    # keeps, not how many words came off, and this used to cap the dividend at
    # `len(words) - 1` -- one word, whose leading word can hold as little as a
    # single digit. `368.3881690356602195` divided by a two-hundred-digit
    # number kept the `3` and nothing else, and the quotient was right to one
    # digit out of nineteen.
    #
    # Removing less from the dividend only moves the work to `y_only_remove`,
    # which the scale adjustment below already compensates for, so the bound
    # on the operand sizes is unchanged.
    var common_remove = min(
        total_y_remove,
        max(len(x.coefficient.words) - needed_divisor_words, 0),
    )
    var y_only_remove = total_y_remove - common_remove

    var y_coef_tr = biguint_arithmetics.floor_divide_by_power_of_base(
        y.coefficient, total_y_remove
    )
    var x_coef_tr: BigUInt
    if common_remove > 0:
        x_coef_tr = biguint_arithmetics.floor_divide_by_power_of_base(
            x.coefficient, common_remove
        )
    else:
        x_coef_tr = x.coefficient.copy()

    var scale_adjust_digits = y_only_remove * BigUInt.DIGITS_PER_WORD

    var diff_n_words = len(x_coef_tr.words) - len(y_coef_tr.words)
    var extra_words = (
        math.ceildiv(precision, BigUInt.DIGITS_PER_WORD) + 2 - diff_n_words
    )
    var extra_digits = (
        extra_words * BigUInt.DIGITS_PER_WORD + scale_adjust_digits
    )

    var coef_x: BigUInt
    if extra_words > 0:
        coef_x = biguint_arithmetics.multiply_by_power_of_base(
            x_coef_tr, extra_words
        )
    elif extra_words < 0:
        coef_x = biguint_arithmetics.floor_divide_by_power_of_base(
            x_coef_tr, -extra_words
        )
    else:
        coef_x = x_coef_tr^

    var coef = coef_x // y_coef_tr

    # The truncated quotient is not the true one. Its digits are right to
    # significant position `p + 36` (the bound in `true_divide_general()`),
    # plus one unit of flooring at its last digit, position `D`. So the digits
    # from `p + 1` up to `T = min(D, p + 36) - 1` are trusted to within a few
    # units in the last of them. Rounding half-even at `p` is decided by those
    # digits alone, unless they read `5000...0` or `4999...9`: then the true
    # quotient may be on either side of the tie, or on it, and only the full
    # operands can say. That case is rare (about `2 * 10^-(T - p)`), so we
    # simply redo it without truncation.
    #
    # A tail of `0000...` or `9999...` is not a problem for a half-way mode:
    # both round to the same `p` digits, and the exactness check below uses
    # the original operands. For the directional modes (DOWN, UP, CEILING,
    # FLOOR) that tail is the boundary itself -- whether anything at all lies
    # below digit `p` decides the answer -- so those modes fall back on it.
    #
    # Before this check the truncated path rounded as if the quotient were
    # exact. `(2.5 * y + 1e-100) / y` with a 200-digit `y` gave 2 at one digit,
    # and `(1.5 * y - 1e-100) / y` gave 2 as well; the answers are 3 and 1.
    var quotient_digits = coef.number_of_digits()
    var trusted = min(quotient_digits, precision + 36) - 1
    if trusted > precision:
        var tail_digits = trusted - precision
        var tail = biguint_arithmetics.floor_modulo_by_power_of_ten(
            biguint_arithmetics.floor_divide_by_power_of_ten(
                coef, quotient_digits - trusted
            ),
            tail_digits,
        )
        var is_half_mode = (
            rounding_mode == RoundingMode.ROUND_HALF_EVEN
            or rounding_mode == RoundingMode.ROUND_HALF_UP
            or rounding_mode == RoundingMode.ROUND_HALF_DOWN
        )
        var boundary: BigUInt
        if is_half_mode:
            # `5` followed by `tail_digits - 1` zeros, and one below it.
            boundary = biguint_arithmetics.multiply_by_power_of_ten(
                BigUInt.from_word_unsafe(5), tail_digits - 1
            )
        else:
            # `1` followed by `tail_digits` zeros: `tail` is all nines one
            # below it.
            boundary = biguint_arithmetics.multiply_by_power_of_ten(
                BigUInt.from_word_unsafe(1), tail_digits
            )
        if tail == boundary or tail == boundary - BigUInt.from_word_unsafe(1):
            return _true_divide_general_standard(x, y, precision, rounding_mode)
        # An all-zero tail is the other side of the same boundary, and only
        # for a directional mode: whether anything at all lies below digit
        # `p` decides the answer there, while a half mode rounds `X000...`
        # and `X` minus a hair to the same `p` digits. Keeping the half
        # modes out of this leaves the fast path in place for a quotient
        # that comes out exact, such as a large `x / x`.
        if not is_half_mode and tail.is_zero():
            return _true_divide_general_standard(x, y, precision, rounding_mode)

    # Truncation discards low-order digits, so we cannot detect exact division
    # by checking coef * y_coef_tr == coef_x (the truncated values).
    # Instead, after rounding, we verify exactness by multiplying the stripped
    # candidate back by the ORIGINAL y and comparing with the ORIGINAL x.
    # This is O(n) for small_quotient × large_y + O(n) comparison.

    var scale = x.scale + extra_digits - y.scale
    var result = BigDecimal(
        coefficient=coef^,
        scale=scale,
        sign=x.sign != y.sign,
    )
    result.round_to_precision_inplace(
        precision,
        rounding_mode,
        remove_extra_digit_due_to_rounding=True,
        fill_zeros_to_precision=False,
    )

    # Post-rounding exact division check: if the rounded result has trailing
    # zeros, strip them and verify by multiplying back against the original y.
    var tz = result.coefficient.number_of_trailing_zeros()
    if tz > 0:
        # Do not strip zeros that would reduce the scale below the natural
        # quotient scale (x.scale - y.scale) when that value is non-negative.
        # Stripping too far could produce e.g. "2E+1" instead of "20".
        var min_scale = x.scale - y.scale
        var allowed_tz = tz
        if min_scale >= 0:
            var max_strip = result.scale - min_scale
            if max_strip <= 0:
                allowed_tz = 0
            elif tz > max_strip:
                allowed_tz = max_strip
        allowed_tz = min(allowed_tz, result.scale + MAX_SCALE)

        if allowed_tz > 0:
            var stripped_coef = (
                biguint_arithmetics.floor_divide_by_power_of_ten(
                    result.coefficient, allowed_tz
                )
            )
            var stripped = BigDecimal(
                coefficient=stripped_coef^,
                scale=result.scale - allowed_tz,
                sign=result.sign,
            )
            # Verify: stripped * y == x (using original, untruncated operands).
            # Only the difference of the scales matters, and the product of
            # the values themselves could be out of range.
            var product = BigDecimal(
                coefficient=stripped.coefficient * y.coefficient,
                scale=stripped.scale - min_scale,
                sign=x.sign,
            )
            if product == BigDecimal(
                coefficient=x.coefficient.copy(), scale=0, sign=x.sign
            ):
                return stripped^

    return result^


def true_divide_inexact(
    x1: BigDecimal, x2: BigDecimal, number_of_significant_digits: Int
) raises BaseError -> BigDecimal:
    """Returns the quotient of two numbers with number of significant digits.
    This function is a faster version of true_divide, but it does not
    return the exact result of the division since no extra buffer digits are
    added to the dividend during calculation.
    It is recommended to use this function when you already know the dividend
    has enough digits to produce a result with the desired precision. Then
    use rounding to get the result with the desired precision.

    With oversized operands the division runs on truncated copies, and the
    last digit can then be one below the true truncated quotient when the
    true one is within `10^-(p + 36)` of a digit boundary. Use `true_divide()`
    when the last digit must be exact.

    Args:
        x1: The first operand (dividend).
        x2: The second operand (divisor).
        number_of_significant_digits: The number of significant digits in the
            result.

    Returns:
        The quotient of x1 and x2.

    Raises:
        ZeroDivisionError: If the divisor is zero.
        OverflowError: If the scale of the quotient is out of range.
    """

    # Check for division by zero
    if x2.coefficient.is_zero():
        raise ZeroDivisionError(
            message="Division by zero.",
            function="true_divide_inexact()",
        )

    # Handle dividend of zero
    if x1.coefficient.is_zero():
        return BigDecimal(
            coefficient=BigUInt.zero(),
            scale=number_of_significant_digits,
            sign=x1.sign != x2.sign,
        )

    # --- Truncation optimization for oversized operands ---
    # Same bound as in `true_divide_general()`: with `G = 1` the truncated
    # quotient is right to `p + 36` digits. This function truncates the result
    # (it does not round), and a truncated quotient just above an integer
    # number of units can floor to one below the true answer, so near such a
    # boundary the last digit can be off by one. That is within what this
    # function promises; callers that need the last digit use `true_divide()`.
    comptime TRUNCATION_GUARD = 1
    var needed_divisor_words = (
        math.ceildiv(number_of_significant_digits, BigUInt.DIGITS_PER_WORD)
        + 2
        + TRUNCATION_GUARD
    )

    if len(x2.coefficient.words) > needed_divisor_words:
        return _true_divide_inexact_truncated(
            x1, x2, number_of_significant_digits, needed_divisor_words
        )

    # --- Standard path (no truncation, no extra copies) ---
    # First estimate the number of significant digits needed in the dividend
    # to produce a result with precision significant digits
    var x1_digits = x1.coefficient.number_of_digits()
    var x2_digits = x2.coefficient.number_of_digits()

    # Calculate how many digits we need in the dividend
    # We want: x1_digits - x2_digits >= mininum_precision
    var buffer_digits = number_of_significant_digits - (x1_digits - x2_digits)
    buffer_digits = max(0, buffer_digits)

    # Scale up the dividend to ensure sufficient precision
    var scaled_x1 = x1.coefficient.copy()
    if buffer_digits > 0:
        scaled_x1.multiply_by_power_of_ten_inplace(buffer_digits)

    # Perform division
    var quotient: BigUInt = scaled_x1 // x2.coefficient
    var result_scale = buffer_digits + x1.scale - x2.scale

    var result_digits = quotient.number_of_digits()
    if result_digits > number_of_significant_digits:
        var digits_to_remove = result_digits - number_of_significant_digits
        quotient.remove_trailing_digits_with_rounding_inplace(
            digits_to_remove,
            RoundingMode.down,
            remove_extra_digit_due_to_rounding=False,
            ndigits_before_removal=result_digits,
        )
        # Adjust the scale accordingly
        result_scale -= digits_to_remove

    return BigDecimal(
        coefficient=quotient^,
        scale=checked_scale(result_scale, "true_divide_inexact()"),
        sign=x1.sign != x2.sign,
    )


def _true_divide_inexact_truncated(
    x1: BigDecimal,
    x2: BigDecimal,
    number_of_significant_digits: Int,
    needed_divisor_words: Int,
) raises BaseError -> BigDecimal:
    """Internal: inexact division with truncated oversized operands."""
    var total_y_remove = len(x2.coefficient.words) - needed_divisor_words

    # The dividend keeps as many words as the divisor, for the reason spelled
    # out in `_true_divide_general_truncated()`: a leading word can hold a
    # single digit, so capping at `len(words) - 1` left the division one
    # significant digit to work from. Same defect, same shape, sibling
    # function -- and this one feeds `root()`, where a short answer is silent.
    var common_remove = min(
        total_y_remove,
        max(len(x1.coefficient.words) - needed_divisor_words, 0),
    )
    var y_only_remove = total_y_remove - common_remove

    var x2_coef_tr = biguint_arithmetics.floor_divide_by_power_of_base(
        x2.coefficient, total_y_remove
    )
    var x1_coef_tr: BigUInt
    if common_remove > 0:
        x1_coef_tr = biguint_arithmetics.floor_divide_by_power_of_base(
            x1.coefficient, common_remove
        )
    else:
        x1_coef_tr = x1.coefficient.copy()

    var scale_adjust_digits = y_only_remove * BigUInt.DIGITS_PER_WORD

    var x1_digits = x1_coef_tr.number_of_digits()
    var x2_digits = x2_coef_tr.number_of_digits()

    var buffer_digits = number_of_significant_digits - (x1_digits - x2_digits)
    buffer_digits = max(0, buffer_digits)

    var scaled_x1 = x1_coef_tr^
    if buffer_digits > 0:
        scaled_x1.multiply_by_power_of_ten_inplace(buffer_digits)

    var quotient: BigUInt = scaled_x1 // x2_coef_tr
    var result_scale = buffer_digits + scale_adjust_digits + x1.scale - x2.scale

    var result_digits = quotient.number_of_digits()
    if result_digits > number_of_significant_digits:
        var digits_to_remove = result_digits - number_of_significant_digits
        quotient.remove_trailing_digits_with_rounding_inplace(
            digits_to_remove,
            RoundingMode.down,
            remove_extra_digit_due_to_rounding=False,
            ndigits_before_removal=result_digits,
        )
        result_scale -= digits_to_remove

    return BigDecimal(
        coefficient=quotient^,
        scale=checked_scale(result_scale, "true_divide_inexact()"),
        sign=x1.sign != x2.sign,
    )


def true_divide_inexact_by_word(
    x1: BigDecimal, y: BigUInt.Word, number_of_significant_digits: Int
) raises BaseError -> BigDecimal:
    """Returns the quotient of a BigDecimal divided by a small UInt32 integer.

    This is much faster than full BigDecimal division for small divisors,
    using O(n) single-word division instead of O(n²) schoolbook division.

    The divisor y is treated as a positive integer with scale=0. The result
    preserves the sign of x1.

    Args:
        x1: The dividend.
        y: The divisor (must be non-zero).
        number_of_significant_digits: The desired precision.

    Returns:
        The quotient x1 / y with the specified precision.

    Raises:
        BaseError: If an arithmetic error occurs during computation.
    """
    debug_assert[assert_mode="none"](
        y != 0,
        (
            "bigdecimal.arithmetics.true_divide_inexact_by_word(): Division"
            " by zero"
        ),
    )

    if x1.coefficient.is_zero():
        return BigDecimal(
            coefficient=BigUInt.zero(),
            scale=number_of_significant_digits,
            sign=x1.sign,
        )

    var x1_digits = x1.coefficient.number_of_digits()

    # Calculate number of digits in y
    var y_digits = 1
    var temp = y
    while temp >= 10:
        temp //= 10
        y_digits += 1

    # Calculate how many digits we need in the dividend
    var buffer_digits = number_of_significant_digits - (x1_digits - y_digits)
    buffer_digits = max(0, buffer_digits)

    # Scale up the dividend to ensure sufficient precision
    var scaled_x1 = x1.coefficient.copy()
    if buffer_digits > 0:
        scaled_x1.multiply_by_power_of_ten_inplace(buffer_digits)

    # O(n) division by single word — the key speedup
    var quotient = biguint_arithmetics.floor_divide_by_word(scaled_x1, y)
    var result_scale = buffer_digits + x1.scale

    var result_digits = quotient.number_of_digits()
    if result_digits > number_of_significant_digits:
        var digits_to_remove = result_digits - number_of_significant_digits
        quotient.remove_trailing_digits_with_rounding_inplace(
            digits_to_remove,
            RoundingMode.down,
            remove_extra_digit_due_to_rounding=False,
            ndigits_before_removal=result_digits,
        )
        result_scale -= digits_to_remove

    return BigDecimal(
        coefficient=quotient^,
        scale=checked_scale(result_scale, "true_divide_inexact_by_word()"),
        sign=x1.sign,
    )


def truncate_divide(
    x1: BigDecimal, x2: BigDecimal
) raises BaseError -> BigDecimal:
    """Returns the quotient of two numbers truncated to zeros.

    Args:
        x1: The first operand (dividend).
        x2: The second operand (divisor).

    Returns:
        The quotient of x1 and x2, truncated to zeros.

    Raises:
        ZeroDivisionError: If division by zero is attempted.
        OverflowError: If the quotient has far more digits than the operands.

    Notes:
        This function performs integer division that truncates toward zero.
        For example: 7//4 = 1, -7//4 = -1, 7//(-4) = -1, (-7)//(-4) = 1.
    """
    # Check for division by zero
    if x2.coefficient.is_zero():
        raise ZeroDivisionError(
            message="Division by zero.",
            function="truncate_divide()",
        )

    # Handle dividend of zero
    if x1.coefficient.is_zero():
        return BigDecimal(BigUInt.zero(), 0, False)

    # Calculate adjusted scales to align decimal points
    var scale_diff = x1.scale - x2.scale

    # Far apart, one operand would be filled with zeros. Look first whether the
    # quotient is zero, or too long to write.
    if abs(scale_diff) > 1000:
        if x1.adjusted() < x2.adjusted():
            return BigDecimal(BigUInt.zero(), 0, x1.sign != x2.sign)
        check_added_zeros(
            -scale_diff,
            x1.coefficient.number_of_digits()
            + x2.coefficient.number_of_digits(),
            "truncate_divide()",
        )

    # If scale_diff is positive, we need to scale up the dividend
    # If scale_diff is negative, we need to scale up the divisor
    if scale_diff > 0:
        var divisor = x2.coefficient.multiply_by_power_of_ten(scale_diff)
        var quotient = x1.coefficient.truncate_divide(divisor)
        return BigDecimal(quotient^, 0, x1.sign != x2.sign)

    else:  # scale_diff < 0
        var dividend = x1.coefficient.multiply_by_power_of_ten(-scale_diff)
        var quotient = dividend.truncate_divide(x2.coefficient)
        return BigDecimal(quotient^, 0, x1.sign != x2.sign)


def truncate_modulo(
    x1: BigDecimal, x2: BigDecimal, precision: Int
) raises BaseError -> BigDecimal:
    """Returns the trucated modulo of two numbers.

    Args:
        x1: The first operand (dividend).
        x2: The second operand (divisor).
        precision: The number of significant digits in the result.

    Returns:
        The truncated modulo of x1 and x2.

    Raises:
        ZeroDivisionError: If division by zero is attempted.
    """
    # Check for division by zero
    if x2.coefficient.is_zero():
        raise ZeroDivisionError(
            message="Division by zero.",
            function="truncate_modulo()",
        )

    # The quotient may have far too many digits to write, but the remainder has
    # no more than the divisor: `10 ** zeros` is only needed modulo the divisor.
    # For a divisor of about that length, one long division is faster.
    var zeros = x2.scale - x1.scale
    if (
        zeros > 1000
        and not x1.coefficient.is_zero()
        and x1.adjusted() >= x2.adjusted()
        and (
            zeros > MAX_ADDED_ZEROS
            or zeros // 4 > x2.coefficient.number_of_digits()
        )
    ):
        ref modulus = x2.coefficient
        var remainder = x1.coefficient % modulus
        var power = BigUInt(10) % modulus
        while zeros > 0:
            if zeros & 1:
                remainder = (remainder * power) % modulus
            zeros >>= 1
            if zeros > 0:
                power = (power * power) % modulus
        var sign = x1.sign and not remainder.is_zero()
        return BigDecimal(remainder^, x2.scale, sign)

    return subtract(
        x1,
        multiply(
            truncate_divide(x1, x2),
            x2,
        ),
    )
