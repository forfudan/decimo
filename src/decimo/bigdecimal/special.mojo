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
#
# Implements special functions for the BigDecimal type
#
# ===----------------------------------------------------------------------=== #

"""Implements functions for special operations on BigDecimal objects.

The factorial and the permutations are products of integers. The gamma
functions, the beta function, the error functions and the zeta function are
worked out in binary, in the modules of `bigfloat` with those names, and the last
digit is decided here.
"""

import decimo.bigdecimal.arithmetics as bigdecimal_arithmetics
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigdecimal.exponential import (
    _ZIV_START,
    _bits_for_digits,
    _deciding_limit,
    _exact_reciprocal,
    _round_by_deciding,
    _rounded_beside,
    _settled_answer,
    _significant_digits,
    _tightened,
)
import decimo.bigfloat.beta as bigfloat_beta
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.constants import euler_gamma_at_width
import decimo.bigfloat.erf as bigfloat_erf
import decimo.bigfloat.gamma as bigfloat_gamma
import decimo.bigfloat.zeta as bigfloat_zeta
from decimo.bigint.bigint import BigInt
from decimo.errors import BaseError, OverflowError, RuntimeError, ValueError
from decimo.rounding_mode import RoundingMode

# Extra significant digits carried during a rounded factorial, on top of the
# requested precision and the digit count of `n`. Covers the rounding error
# that accumulates over the `n` intermediate products.
comptime FACTORIAL_GUARD_DIGITS = 9  # guard digits, not a word width
"""Extra guard digits carried during a rounded `factorial`."""

# Largest argument accepted by `factorial`. Even 10^6 already needs ~10^6
# multiplications, so anything beyond it is impractical with the simple
# iterative product. The cap also keeps the value within Mojo's `Int` range,
# so an out-of-range argument raises a clear error instead of an `Int`
# overflow. (A faster algorithm, e.g. binary splitting, could lift this.)
comptime FACTORIAL_MAX_INPUT = 1_000_000
"""The largest argument accepted by `factorial` (10^6)."""


def factorial(x: BigDecimal, precision: Int = 0) raises BaseError -> BigDecimal:
    """Calculates the factorial of a non-negative integer value.

    Args:
        x: The non-negative integer value to take the factorial of.
        precision: Significant digits for the result. `0` (the default)
            computes the exact factorial with no rounding. A positive value
            rounds the intermediate products to a bounded working width,
            which lowers the cost for large `x`, and returns `precision`
            correct significant digits.

    Returns:
        `x!`, the product of all positive integers up to `x` (`0! == 1`).
        Exact when `precision == 0`.

    Raises:
        ValueError: If `x` is not an integer or is negative.
        OverflowError: If `x` is larger than `FACTORIAL_MAX_INPUT` (10^6).

    Notes:

    The value must currently fit in a Mojo `Int`. Arbitrarily large
    arguments will be supported later.
    """
    if not x.is_integer():
        raise ValueError(
            message="Factorial is only defined for integer values.",
            function="factorial()",
        )
    if x < BigDecimal(0):
        raise ValueError(
            message="Factorial is not defined for negative numbers.",
            function="factorial()",
        )
    if x > BigDecimal(FACTORIAL_MAX_INPUT):
        raise OverflowError(
            message=(
                "Factorial argument is too large to compute (must be <= 10^6)."
            ),
            function="factorial()",
        )

    # `truncate` gives a scale-0 BigDecimal, so integer values written with a
    # fractional part (e.g. "5.00") convert cleanly to `Int`.
    var n = Int(x.truncate())
    if precision <= 0:
        # Exact: balanced binary splitting (same idea as BigInt) is much
        # faster than a left-to-right running product for large `n`.
        if n < 2:
            return BigDecimal(1)
        return product_range(2, n)

    # Rounded: keep every product at `precision + guard` significant digits,
    # where the guard also grows with the number of digits in `n`. Round the
    # final result back to `precision` (HALF_EVEN, via multiply-by-one).
    var working_precision = (
        precision + String(n).byte_length() + FACTORIAL_GUARD_DIGITS
    )
    var result = BigDecimal(1)
    for i in range(2, n + 1):
        result = result.multiply(BigDecimal(i), working_precision)
    return result.multiply(BigDecimal(1), precision)


def product_range(low: Int, high: Int) raises BaseError -> BigDecimal:
    """Returns the exact product of the consecutive integers in `[low, high]`.

    The range is inclusive; an empty range (`low > high`) returns 1. Uses
    balanced binary splitting with exact multiplication (`precision=0`), so
    each multiplication stays between operands of similar size.

    Args:
        low: The first integer in the range.
        high: The last integer in the range.

    Returns:
        `low * (low + 1) * ... * high` (1 when the range is empty).

    Raises:
        BaseError: Propagated from an intermediate `BigDecimal` multiplication.
    """
    if low > high:
        return BigDecimal(1)
    if low == high:
        return BigDecimal(low)
    if high == low + 1:
        return BigDecimal(low).multiply(BigDecimal(high))
    var mid = low + (high - low) // 2
    return product_range(low, mid).multiply(product_range(mid + 1, high))


def permutation(
    x: BigDecimal, k: Int, precision: Int = 0
) raises BaseError -> BigDecimal:
    """Calculates the number of `k`-permutations of `n = x` items.

    `P(n, k) = n! / (n - k)!`. The result is exact when `precision == 0`; a
    positive `precision` rounds the intermediate products and returns
    `precision` significant digits.

    Args:
        x: The number of items `n` (a non-negative integer value).
        k: The number of ordered positions to fill (non-negative).
        precision: Significant digits for the result (`0` = exact).

    Returns:
        `P(n, k)`. Returns 0 when `k > n` (no such arrangement exists);
        `P(n, 0) == 1`.

    Raises:
        ValueError: If `x` is not an integer, or `x` or `k` is negative.
        OverflowError: If `k` is larger than `FACTORIAL_MAX_INPUT` (10^6).
    """
    if not x.is_integer():
        raise ValueError(
            message="Permutation is only defined for integer values of n.",
            function="permutation()",
        )
    if x < BigDecimal(0):
        raise ValueError(
            message="Permutation is not defined for a negative n.",
            function="permutation()",
        )
    if k < 0:
        raise ValueError(
            message="Permutation is not defined for a negative k.",
            function="permutation()",
        )
    if k > FACTORIAL_MAX_INPUT:
        raise OverflowError(
            message="Permutation k is too large to compute (must be <= 10^6).",
            function="permutation()",
        )
    if x > BigDecimal(Int.max):
        raise ValueError(
            message="Permutation n is too large to fit in an Int.",
            function="permutation()",
        )
    var n = Int(x.truncate())
    if k > n:
        return BigDecimal(0)
    if precision <= 0:
        return product_range(n - k + 1, n)

    var working_precision = (
        precision + String(n).byte_length() + FACTORIAL_GUARD_DIGITS
    )
    var result = BigDecimal(1)
    for i in range(n - k + 1, n + 1):
        result = result.multiply(BigDecimal(i), working_precision)
    return result.multiply(BigDecimal(1), precision)


# ===----------------------------------------------------------------------=== #
# The gamma function
# ===----------------------------------------------------------------------=== #


comptime GAMMA_SLACK = 4
"""Units in the last place `gamma`, `lgamma` and `digamma` may be off by at the
width they are asked for.
"""

comptime _GAMMA_LARGEST_ARGUMENT = 150_000_000_000_000_000
"""An argument whose `gamma` is out of range for sure.

`gamma(1.5E+17)` is about `10^(2.5E+18)`, and the largest exponent is about
`2.3E+18`. The exact limit is a little lower and is found from the result.
"""

comptime _GAMMA_ROOM = 64
"""Bits an argument's rounding may cost before more are asked for.

`_bits_for_digits()` carries ninety-six more bits than the digits need.
"""


def _nearest_integer(x: BigDecimal) raises BaseError -> Tuple[Int, BigDecimal]:
    """The integer nearest to `x`, and what is left over.

    Args:
        x: The argument, below `10^18` in magnitude.

    Returns:
        The integer `n`, and `x - n` exactly.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if x.adjusted() < -1:
        return (0, x.copy())
    var whole = x.to_integral_value(RoundingMode.ROUND_HALF_EVEN)
    var rest = x.subtract(whole)
    return (Int(whole), rest^)


def _check_gamma_domain(x: BigDecimal, function: String) raises BaseError:
    """Raises when `x` is zero or a negative integer.

    Args:
        x: The argument.
        function: The caller, for the message.

    Raises:
        ValueError: At those arguments, which are the poles of `gamma`.
    """
    if x.is_zero() or (x.sign and x.is_integer()):
        raise ValueError(
            message=function
            + " is not defined for zero or for a negative integer.",
            function=function,
        )


def _bits_of_distance(distance: BigDecimal) -> Int:
    """What a small distance is worth in bits.

    Args:
        distance: How far the argument is from a pole or a zero.

    Returns:
        The bits before its first digit, or zero when it is not small.
    """
    var places = -distance.adjusted()
    if distance.is_zero() or places <= 0:
        return 0
    return (places * 10 + 2) // 3


def _distance_to_a_pole(
    x: BigDecimal,
) raises BaseError -> Tuple[BigDecimal, BigDecimal]:
    """The integer nearest to a negative `x`, and what is left over.

    Args:
        x: The argument. Not a positive number above a half.

    Returns:
        The integer `n`, and `x - n` exactly.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if x.adjusted() < -1:
        return (BigDecimal.zero(), x.copy())
    var whole = x.to_integral_value(RoundingMode.ROUND_HALF_EVEN)
    var rest = x.subtract(whole)
    return (whole^, rest^)


def _bits_before_the_point(x: BigDecimal) -> Int:
    """Enough bits for the whole part of `x`.

    Args:
        x: The value.

    Returns:
        The bits, or zero when `x` is below one in magnitude.
    """
    if x.adjusted() < 0:
        return 0
    return ((x.adjusted() + 1) * 10 + 2) // 3


def _gamma_in_binary(
    x: BigDecimal, precision: Int
) raises BaseError -> BigDecimal:
    """`gamma(x)` to `precision` digits, worked out in the binary layer.

    Args:
        x: The argument, not a pole and within `_GAMMA_LARGEST_ARGUMENT`.
        precision: The significant digits wanted.

    Returns:
        The value, within `GAMMA_SLACK` units of the last place.

    Raises:
        OverflowError: If the value is too large or too small to represent.
        BaseError: Propagated from the conversions or the binary function.

    Notes:

    Rounding `x` to binary changes the result by `x psi(x)` times as much,
    relatively, with `psi` the digamma function. Away from the poles that is
    below 2^64, which the guard bits cover. At a distance `d` from a pole
    `psi` is about `1/d`, so the argument is given the bits of `d` as well.
    """
    var target = _bits_for_digits(precision)
    var extra = 0
    # Closer to zero the distance to the pole there is `x` itself, and rounding
    # `x` changes that by no more than a unit of its own.
    if x.sign and x.adjusted() >= -1:
        extra = _bits_of_distance(_nearest_integer(x)[1])
    return bigfloat_gamma.gamma_at_width(
        BigFloat.from_bigdecimal(x, target + extra), target
    ).to_bigdecimal_rounded(precision, RoundingMode.ROUND_HALF_EVEN)


def _gamma_beside_an_exact_value(
    x: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> Optional[BigDecimal]:
    """`gamma(x)` when `x` is an integer or very close to one.

    Args:
        x: The argument, not a pole and within `_GAMMA_LARGEST_ARGUMENT`.
        precision: The digits the result keeps.
        rounding_mode: How to round.

    Returns:
        The rounded value, or nothing when the deciding loop can settle.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    `_beside_an_exact_value()` in `bigfloat.gamma` has the formulas. Next to
    a positive integer `n` the result is next to `(n - 1)!`, and next to 0, -1
    and -2 it is next to `1/d`, `-1/d` and `1/(2 d)`. Next to any other pole
    a factor of three is left in the denominator, so it does not terminate.

    `(n - 1)!` has more than `precision + 1` significant digits once `n` is
    above `2 precision + 17`, trailing zeros left out, and the loop settles.
    """
    var parts = _nearest_integer(x)
    var n = parts[0]
    if n < -2 or n > 2 * precision + 17:
        return None
    var exact: BigDecimal
    if parts[1].is_zero():
        exact = product_range(2, n - 1)
        exact.round_to_precision_inplace(
            precision,
            rounding_mode,
            remove_extra_digit_due_to_rounding=True,
            fill_zeros_to_precision=False,
        )
        return exact^

    # `|psi(n)|` is below a hundred and the terms after the first add less
    # than as much again, so the correction is below `10^(A + 4)`, relatively,
    # for `A` the adjusted exponent of the distance. A guard unit is above
    # `10^-(m + 2)`, for `m` the larger of the two counts of digits.
    var small = -(parts[1].adjusted() + 6)
    if small < precision:
        return None
    if n >= 1:
        exact = product_range(2, n - 1)
    else:
        # `2!` is two, and `0!` and `1!` are one.
        var reciprocal = _exact_reciprocal(
            parts[1].multiply(BigDecimal(2 if n == -2 else 1)), precision
        )
        if not reciprocal:
            return None
        exact = reciprocal.take()
        if n == -1:
            exact = -exact
        n = 1 - n
    if small < _significant_digits(exact):
        return None
    # `psi(1)` is negative, and `psi` of every larger integer is positive.
    return _rounded_beside(
        exact, precision, rounding_mode, (n == 1) != parts[1].sign
    )


def gamma_rounded(
    x: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigDecimal:
    """Returns `gamma(x)` rounded to `precision` digits, decided not assumed.

    Args:
        x: The argument.
        precision: The number of significant digits wanted.
        rounding_mode: How to round the result.

    Returns:
        The correctly rounded value.

    Raises:
        ValueError: If `x` is zero or a negative integer.
        OverflowError: If the result is too large or too small to represent.
        BaseError: Propagated from the arithmetic.
    """
    _check_gamma_domain(x, "gamma()")
    if x.compare_absolute(BigDecimal(_GAMMA_LARGEST_ARGUMENT)) > 0:
        raise OverflowError(
            message=(
                "The result is too small to represent." if x.sign else "The result is too large to represent."
            ),
            function="gamma()",
        )
    var beside = _gamma_beside_an_exact_value(x, precision, rounding_mode)
    if beside:
        return beside.take()
    return _round_by_deciding[_gamma_in_binary, GAMMA_SLACK](
        x, precision, rounding_mode
    )


def _lgamma_in_binary(
    x: BigDecimal, precision: Int
) raises BaseError -> BigDecimal:
    """`ln |gamma(x)|` to `precision` digits, worked out in the binary layer.

    Args:
        x: The argument, not a pole, and not one or two.
        precision: The significant digits wanted.

    Returns:
        The value, within `GAMMA_SLACK` units of the last place.

    Raises:
        BaseError: Propagated from the conversions or the binary function, or if
            the value is too close to zero to be found.

    Notes:

    Next to one and two the value is `-0.577 d` and `0.423 d`, and a distance
    `d` below the last digit asked for is answered that way. It would
    otherwise take as many bits as `d` has zeros.

    Rounding `x` to binary moves the value by `x psi(x)` times as much. How
    much that is next to the value itself is known once there is one, so
    each attempt says how many bits the argument needed.
    """
    var target = _bits_for_digits(precision)
    var extra = 0
    # The bits of `psi(x)`, which is below `ln |x| + 4/d` for the distance `d`
    # to a pole.
    var steep = 0
    if x.adjusted() <= 17:
        var parts = _nearest_integer(x)
        var n = parts[0]
        if n == 1 or n == 2:
            if -parts[1].adjusted() >= precision + 3:
                var slope = euler_gamma_at_width(target).to_bigdecimal_rounded(
                    precision + 9, RoundingMode.ROUND_HALF_EVEN
                )
                if n == 1:
                    slope = -slope
                else:
                    slope = BigDecimal(1).subtract(slope)
                return parts[1].multiply(slope, precision)
            extra = _bits_of_distance(parts[1])
        elif n < 0 or (n == 0 and x.adjusted() == -1):
            steep = _bits_of_distance(parts[1])
            extra = steep + _bits_before_the_point(x)
        # Closer to zero the distance to the pole there is `x` itself, and
        # rounding `x` changes that by no more than a unit of its own.
    elif x.sign:
        # Without the bits of the whole part, the rest would be lost and the
        # argument could become a pole.
        steep = _bits_of_distance(_distance_to_a_pole(x)[1])
        extra = steep + _bits_before_the_point(x)
    for _ in range(64):
        var argument = BigFloat.from_bigdecimal(x, target + extra)
        var answer = bigfloat_gamma.lgamma_at_width(argument, target)
        var needed = (argument.logb() - answer.logb()).to_int() + steep + 8
        if needed <= extra + _GAMMA_ROOM:
            return answer.to_bigdecimal_rounded(
                precision, RoundingMode.ROUND_HALF_EVEN
            )
        if needed >= extra + target:
            # The argument is still the zero itself, as far as its bits go, and
            # the answer does not tell how close it is.
            extra += needed
        else:
            extra = needed
    raise RuntimeError(
        "lgamma() is too close to zero here for its digits to be found"
    )


def lgamma_rounded(
    x: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigDecimal:
    """Returns `ln |gamma(x)|` rounded to `precision` digits, decided.

    Args:
        x: The argument.
        precision: The number of significant digits wanted.
        rounding_mode: How to round the result.

    Returns:
        The correctly rounded value.

    Raises:
        ValueError: If `x` is zero or a negative integer.
        OverflowError: If the result is too large to represent.
        BaseError: Propagated from the arithmetic.
    """
    _check_gamma_domain(x, "lgamma()")
    if x == BigDecimal(1) or x == BigDecimal(2):
        # The only two integers where it is rational.
        return BigDecimal.zero()
    return _round_by_deciding[_lgamma_in_binary, GAMMA_SLACK](
        x, precision, rounding_mode
    )


def _digamma_in_binary(
    x: BigDecimal, precision: Int
) raises BaseError -> BigDecimal:
    """`psi(x)` to `precision` digits, worked out in the binary layer.

    Args:
        x: The argument, not a pole.
        precision: The significant digits wanted.

    Returns:
        The value, within `GAMMA_SLACK` units of the last place.

    Raises:
        BaseError: Propagated from the conversions or the binary function, or if
            the value is too close to zero to be found.

    Notes:

    Rounding `x` to binary moves the value by `x psi'(x)` times as much. For a
    negative `x`, `psi'(x)` is below `3/d^2 + 10`, with `d` the distance to a
    pole. How much that is next to the value itself is known once there is
    one, as in `_lgamma_in_binary()`. A negative argument keeps its whole part
    and the rest, or it could become a pole.
    """
    var target = _bits_for_digits(precision)
    var extra = 0
    var steep = 0
    # Closer to zero the distance to the pole there is `x` itself, and rounding
    # `x` changes that by no more than a unit of its own.
    if x.sign and x.adjusted() >= -1:
        steep = 2 * _bits_of_distance(_distance_to_a_pole(x)[1])
        extra = steep + _bits_before_the_point(x)
    for _ in range(64):
        var argument = BigFloat.from_bigdecimal(x, target + extra)
        var answer = bigfloat_gamma.digamma_at_width(argument, target)
        # `x psi'(x)` is below `1/x + 2` for a positive `x`, however large.
        var size = argument.logb() if x.sign else BigInt.zero()
        var needed = size - answer.logb() + BigInt(steep + 8)
        if needed <= BigInt(extra + _GAMMA_ROOM):
            return answer.to_bigdecimal_rounded(
                precision, RoundingMode.ROUND_HALF_EVEN
            )
        if needed >= BigInt(extra + target):
            # As in `_lgamma_in_binary()`.
            extra += needed.to_int()
        else:
            extra = needed.to_int()
    raise RuntimeError(
        "digamma() is too close to zero here for its digits to be found"
    )


def _digamma_beside_a_pole(
    x: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> Optional[BigDecimal]:
    """`psi(x)` when `x` is so close to a pole that `-1/d` is nearly exact.

    Args:
        x: The argument, not a pole.
        precision: The digits the result keeps.
        rounding_mode: How to round.

    Returns:
        The rounded value, or nothing when the deciding loop can settle.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    `_digamma_beside_a_pole()` in `bigfloat.gamma` has the formula. Next to
    the pole at `-n` the value is `-1/d + psi(n + 1)`, and `psi(1)` is
    negative while `psi` of every larger integer is positive.
    """
    if not x.sign and x.adjusted() >= -1:
        return None
    var parts = _distance_to_a_pole(x)
    # `|psi(n + 1)|` is below `ln(n + 1) + 1`, so below ten to this power.
    var digits = 1
    if not parts[0].is_zero():
        digits = String(3 * parts[0].adjusted() + 4).byte_length()
    # As in `_gamma_beside_an_exact_value()`.
    var small = -(parts[1].adjusted() + 4 + digits)
    if small < precision:
        return None
    var reciprocal = _exact_reciprocal(parts[1], precision)
    if not reciprocal:
        return None
    var exact = -reciprocal.take()
    if small < _significant_digits(exact):
        return None
    return _rounded_beside(
        exact, precision, rounding_mode, parts[0].is_zero() == parts[1].sign
    )


def digamma_rounded(
    x: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigDecimal:
    """Returns `psi(x)` rounded to `precision` digits, decided not assumed.

    Args:
        x: The argument.
        precision: The number of significant digits wanted.
        rounding_mode: How to round the result.

    Returns:
        The correctly rounded value of the digamma function.

    Raises:
        ValueError: If `x` is zero or a negative integer.
        BaseError: Propagated from the arithmetic.
    """
    _check_gamma_domain(x, "digamma()")
    var beside = _digamma_beside_a_pole(x, precision, rounding_mode)
    if beside:
        return beside.take()
    return _round_by_deciding[_digamma_in_binary, GAMMA_SLACK](
        x, precision, rounding_mode
    )


# ===----------------------------------------------------------------------=== #
# The beta function
# ===----------------------------------------------------------------------=== #


def _as_scaled(x: BigDecimal) raises BaseError -> bigfloat_beta.Scaled[10]:
    """A decimal as an integer and a power of ten.

    Args:
        x: The value, not zero.

    Returns:
        The same value, without trailing zeros.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var tight = _tightened(x)
    return bigfloat_beta.Scaled[10](
        BigInt.from_biguint(tight.coefficient, tight.sign), -tight.scale
    )


def _scale_of(power: BigInt) raises BaseError -> Int:
    """The scale of an integer times a power of ten, before it is rounded.

    Args:
        power: The power of ten.

    Returns:
        The scale. One that is out of range stays so, and is for the caller to
        check when the digits it does not keep are gone.

    Raises:
        BaseError: Propagated from the conversion.
    """
    # Far outside the range of a scale, and still inside an `Int`.
    var limit = BigInt(Int.max // 2)
    return -max(min(power, limit), -limit).to_int()


def _rounded_fraction(
    fraction: bigfloat_beta.NearFraction,
    precision: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> BigDecimal:
    """An exact fraction, rounded once.

    Args:
        fraction: The fraction, not zero.
        precision: The digits the result keeps.
        rounding_mode: How to round.

    Returns:
        The value. One that is exact has no trailing zeros, like the result of
        a division.

    Raises:
        OverflowError: If the value is too large or too small to represent.
        BaseError: Propagated from the arithmetic.
    """
    var magnitude = abs(fraction.numerator)
    var places = max(
        fraction.denominator.number_of_digits()
        - magnitude.number_of_digits()
        + precision
        + 2,
        0,
    )
    var parts = (magnitude * BigInt(10).power(places)).__divmod__(
        fraction.denominator
    )
    var coefficient = parts[0].copy()
    var is_exact = parts[1].is_zero()
    if not is_exact:
        # A last digit that says there is more.
        coefficient = coefficient * BigInt(10) + BigInt.one()
        places += 1
    var result = BigDecimal(
        coefficient.to_biguint(),
        _scale_of(fraction.power - BigInt(places)),
        fraction.numerator.is_negative(),
    )
    if is_exact:
        result = _tightened(result)
    result.round_to_precision_inplace(
        precision,
        rounding_mode,
        remove_extra_digit_due_to_rounding=True,
        fill_zeros_to_precision=False,
    )
    _ = bigdecimal_arithmetics.checked_scale(result.scale, "beta()")
    return result^


def _rounded_beside_fraction(
    fraction: bigfloat_beta.NearFraction,
    precision: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> Optional[BigDecimal]:
    """The value next to a fraction, if the fraction is a decimal.

    Args:
        fraction: The fraction, with a side.
        precision: The digits the result keeps.
        rounding_mode: How to round.

    Returns:
        The rounded value. Nothing when the fraction does not end, and the
        deciding loop can settle, or when the value is not close enough.

    Raises:
        OverflowError: If the value is too large or too small to represent.
        BaseError: Propagated from the arithmetic.
    """
    # What is left of the denominator without its twos and fives has to divide
    # the numerator.
    var twos = fraction.denominator.trailing_zeros()
    var rest = fraction.denominator >> twos
    var fives = 0
    var five = BigInt(5)
    while True:
        var parts = rest.__divmod__(five)
        if not parts[1].is_zero():
            break
        rest = parts[0].copy()
        fives += 1
    var parts = abs(fraction.numerator).__divmod__(rest)
    if not parts[1].is_zero():
        return None
    var places = max(twos, fives)
    var coefficient = (parts[0] * five.power(places - fives)) << (places - twos)
    var exact = BigDecimal(
        coefficient.to_biguint(),
        _scale_of(fraction.power - BigInt(places)),
        fraction.numerator.is_negative(),
    )
    # A guard unit of `_rounded_beside()` is above ten to minus this.
    var digits = max(_significant_digits(exact), precision) + 3
    if fraction.room <= BigInt((digits * 10 + 2) // 3):
        return None
    return _rounded_beside(exact, precision, rounding_mode, fraction.side < 0)


def beta_rounded(
    a: BigDecimal,
    b: BigDecimal,
    precision: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> BigDecimal:
    """Returns `beta(a, b)` rounded to `precision` digits, decided.

    Args:
        a: The first argument.
        b: The second argument.
        precision: The number of significant digits wanted.
        rounding_mode: How to round the result.

    Returns:
        The correctly rounded value.

    Raises:
        ValueError: If an argument is zero or a negative integer, unless the
            other one is a positive integer `n` and this one is `-n` or
            below.
        OverflowError: If the result is too large or too small to represent.
        BaseError: Propagated from the arithmetic.
    """
    if a.is_zero() or b.is_zero():
        raise ValueError(
            message="beta() is not defined for zero.", function="beta()"
        )
    var arguments = bigfloat_beta.BetaArguments[10](
        _as_scaled(a), _as_scaled(b)
    )
    if arguments.is_at_a_pole():
        raise ValueError(
            message=(
                "beta() is not defined for a negative integer, unless the"
                " other argument is a positive integer and the sum is not"
                " positive."
            ),
            function="beta()",
        )
    if arguments.is_a_zero():
        return BigDecimal.zero()

    var bits = (precision * 10 + 2) // 3
    var exact = bigfloat_beta.rational_beta(arguments, bits)
    if exact:
        return _rounded_fraction(exact.value(), precision, rounding_mode)
    var beside = bigfloat_beta.fraction_beside_beta(arguments, bits)
    if beside:
        var rounded = _rounded_beside_fraction(
            beside.value(), precision, rounding_mode
        )
        if rounded:
            return rounded.take()

    var limit = _deciding_limit(
        precision, a.number_of_digits() + b.number_of_digits()
    )
    var width = precision + _ZIV_START
    while width - precision <= limit:
        var settled = _settled_answer(
            bigfloat_beta.beta_at_width(
                arguments, _bits_for_digits(width)
            ).to_bigdecimal_rounded(width, RoundingMode.ROUND_HALF_EVEN),
            width,
            bigfloat_beta.BETA_SLACK,
            precision,
            rounding_mode,
        )
        if settled:
            return settled.take()
        width += width - precision
    raise RuntimeError(
        "the rounding of this value could not be decided; the kernel is"
        " further from the true value than its stated bound allows"
    )


# ===----------------------------------------------------------------------=== #
# The error function
# ===----------------------------------------------------------------------=== #


comptime ERF_SLACK = 4
"""Units in the last place `erf` and `erfc` may be off by at the width they
are asked for.
"""

comptime _ERFC_LARGEST_ARGUMENT = 2_500_000_000
"""An argument whose `erfc` is out of range for sure.

`erfc(2.5E+9)` is about `10^(-2.7E+18)`, and the smallest exponent is about
`-2.3E+18`. The exact limit is a little lower and is found from the result.
"""


def _erf_is_saturated(x: BigDecimal, precision: Int) raises BaseError -> Bool:
    """Whether `erfc(|x|)` is below `10^-(precision + 3)`.

    Args:
        x: The argument.
        precision: The digits the result keeps.

    Returns:
        True when it surely is. Close to the limit it may say no.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    `erfc(|x|)` is below `e^(-x^2)`, and `ln 10` is below 2.303.
    """
    if x.adjusted() > 9:
        return True
    if x.adjusted() < 0:
        return False
    var bound = BigDecimal(precision + 3).multiply(BigDecimal("2.303"))
    return x.multiply(x, 18, RoundingMode.ROUND_DOWN) > bound


def _erf_in_binary(
    x: BigDecimal, precision: Int
) raises BaseError -> BigDecimal:
    """`erf(x)` to `precision` digits, worked out in the binary layer.

    Args:
        x: The argument, not zero.
        precision: The significant digits wanted.

    Returns:
        The value, within `ERF_SLACK` units of the last place.

    Raises:
        BaseError: Propagated from the conversions or the binary function.

    Notes:

    Rounding `x` to binary never changes the result by more than as much,
    relatively.
    """
    var target = _bits_for_digits(precision)
    return bigfloat_erf.erf_at_width(
        BigFloat.from_bigdecimal(x, target), target
    ).to_bigdecimal_rounded(precision, RoundingMode.ROUND_HALF_EVEN)


def _erfc_in_binary(
    x: BigDecimal, precision: Int
) raises BaseError -> BigDecimal:
    """`erfc(x)` to `precision` digits, worked out in the binary layer.

    Args:
        x: The argument, not zero and at most `_ERFC_LARGEST_ARGUMENT`.
        precision: The significant digits wanted.

    Returns:
        The value, within `ERF_SLACK` units of the last place.

    Raises:
        OverflowError: If the value is too small to represent.
        BaseError: Propagated from the conversions or the binary function.

    Notes:

    Rounding `x` to binary changes the result by about `2 x^2` times as much,
    relatively. That is below `2^64`, which the guard bits cover.
    """
    var target = _bits_for_digits(precision)
    return bigfloat_erf.erfc_at_width(
        BigFloat.from_bigdecimal(x, target), target
    ).to_bigdecimal_rounded(precision, RoundingMode.ROUND_HALF_EVEN)


def erf_rounded(
    x: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigDecimal:
    """Returns `erf(x)` rounded to `precision` digits, decided not assumed.

    Args:
        x: The argument.
        precision: The number of significant digits wanted.
        rounding_mode: How to round the result.

    Returns:
        The correctly rounded value.

    Raises:
        OverflowError: If `x` is too close to the smallest exponent to work
            with.
        BaseError: Propagated from the arithmetic.
    """
    if x.is_zero():
        return BigDecimal.zero()
    if _erf_is_saturated(x, precision):
        return _rounded_beside(
            BigDecimal(-1 if x.sign else 1), precision, rounding_mode, True
        )
    return _round_by_deciding[_erf_in_binary, ERF_SLACK](
        x, precision, rounding_mode
    )


def erfc_rounded(
    x: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigDecimal:
    """Returns `1 - erf(x)` rounded to `precision` digits, decided.

    Args:
        x: The argument.
        precision: The number of significant digits wanted.
        rounding_mode: How to round the result.

    Returns:
        The correctly rounded value.

    Raises:
        OverflowError: If the result is too small to represent.
        BaseError: Propagated from the arithmetic.
    """
    if x.is_zero():
        return BigDecimal(1)
    if x.adjusted() < -(precision + 3):
        # `erfc(x) = 1 - 1.128... x`.
        return _rounded_beside(
            BigDecimal(1), precision, rounding_mode, not x.sign
        )
    if x.sign and _erf_is_saturated(x, precision):
        return _rounded_beside(BigDecimal(2), precision, rounding_mode, True)
    if x > BigDecimal(_ERFC_LARGEST_ARGUMENT):
        raise OverflowError(
            message="The result is too small to represent.",
            function="erfc()",
        )
    return _round_by_deciding[_erfc_in_binary, ERF_SLACK](
        x, precision, rounding_mode
    )


# ===----------------------------------------------------------------------=== #
# The zeta function
# ===----------------------------------------------------------------------=== #


def _zeta_in_binary(
    x: BigDecimal, precision: Int
) raises BaseError -> BigDecimal:
    """`zeta(x)` to `precision` digits, worked out in the binary layer.

    Args:
        x: The argument, not zero, not one, not a negative even integer, and
            not extremely small or large.
        precision: The significant digits wanted.

    Returns:
        The value, within `ZETA_SLACK` units of the last place.

    Raises:
        OverflowError: If the value is too large to represent.
        BaseError: Propagated from the conversions or the binary function.

    Notes:

    The distances to one and to the nearest even integer are taken in decimal,
    where they are exact.
    """
    var target = _bits_for_digits(precision)
    var bits = (
        target
        + bigfloat_zeta.bits_of_growth(BigFloat.from_bigdecimal(x, 64))
        + 16
    )
    var half = _nearest_integer(x.multiply(BigDecimal("0.5")))
    return bigfloat_zeta.zeta_at_width(
        bigfloat_zeta.ZetaArgument(
            BigFloat.from_bigdecimal(x, bits),
            BigFloat.from_bigdecimal(x.subtract(BigDecimal(1)), bits),
            BigFloat.from_bigdecimal(half[1], bits),
            half[0] % 2 != 0,
        ),
        target,
    ).to_bigdecimal_rounded(precision, RoundingMode.ROUND_HALF_EVEN)


def zeta_rounded(
    x: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigDecimal:
    """Returns `zeta(x)` rounded to `precision` digits, decided not assumed.

    Args:
        x: The argument.
        precision: The number of significant digits wanted.
        rounding_mode: How to round the result.

    Returns:
        The correctly rounded value of the Riemann zeta function.

    Raises:
        ValueError: If `x` is one.
        OverflowError: If the result is too large to represent.
        BaseError: Propagated from the arithmetic.

    Notes:

    `zeta()` in `bigfloat.zeta` has the same cases.
    """
    var one = BigDecimal(1)
    if x == one:
        raise ValueError(
            message="zeta() is not defined for one.", function="zeta()"
        )
    if x.is_zero():
        return BigDecimal("-0.5").round_to_precision(precision)
    if x.adjusted() < -(precision + 2):
        # `zeta(x) = -1/2 - 0.918... x`.
        return _rounded_beside(
            BigDecimal("-0.5"), precision, rounding_mode, x.sign
        )
    if x.sign:
        if x.multiply(BigDecimal("0.5")).is_integer():
            return BigDecimal.zero()
        if x.adjusted() > 17:
            raise OverflowError(
                message="The result is too large to represent.",
                function="zeta()",
            )
    elif x > BigDecimal((precision + 3) * 10 // 3 + 3):
        # `zeta(x) = 1 + 2^(-x) + ...`.
        return _rounded_beside(one, precision, rounding_mode, False)
    else:
        # `zeta(x) = 1/d + 0.577...`, as in `_digamma_beside_a_pole()`.
        var distance = x.subtract(one)
        var small = -(distance.adjusted() + 4)
        if small >= precision:
            var exact = _exact_reciprocal(distance, precision)
            if exact and small >= _significant_digits(exact.value()):
                return _rounded_beside(
                    exact.value(), precision, rounding_mode, distance.sign
                )
    return _round_by_deciding[_zeta_in_binary, bigfloat_zeta.ZETA_SLACK](
        x, precision, rounding_mode
    )
