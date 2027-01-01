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


"""The gamma function, the logarithm of its magnitude, and the derivative of
that logarithm, which is the digamma function `psi`.

All three come from Stirling's series, which is accurate for a large argument:

    ln gamma(z) = (z - 1/2) ln z - z + ln(2 pi)/2 + S(z)
    S(z) = sum of B(2k) / (2k (2k - 1) z^(2k - 1)), for k = 1, 2, ...
    psi(z) = ln z - 1/(2z) - sum of B(2k) / (2k z^(2k))

For a real `z > 0` the terms alternate, and what is left out after any of
them is smaller than the next one. That bound is what lets the result be
correctly rounded.

A small argument is first moved up by whole steps, `z = x + r`, and the steps
are divided out again: `gamma(x) = gamma(z) / (x (x + 1) ... (x + r - 1))`. A
negative one goes through the reflection formula,

    gamma(x) gamma(1 - x) = pi / sin(pi x)

For `psi` the steps are subtracted, `psi(x) = psi(z) - 1/x - 1/(x + 1) - ...`,
and the reflection is `psi(1 - x) - psi(x) = pi / tan(pi x)`.

Two things need care.

- `gamma` of a positive integer is an integer, and next to an integer or to
  a pole the result can be very close to a value the destination holds. The
  loop that decides a rounding cannot settle there, so those arguments are
  recognized first and answered directly.
- `lgamma` is zero at one and at two, and once between each two poles from
  -2 down. `digamma` is zero near 1.46 and once between each two poles. Next
  to a zero the parts it is made of cancel. The kernels measure how many bits
  that cost and work again with as many more.
"""

from std.bit import bit_width
from std.math import log2

import decimo.bigfloat.arithmetics as bigfloat_arithmetics
from decimo.bigfloat.bernoulli import bernoulli_table, terms_of_the_series
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.constants import (
    euler_gamma_at_width,
    ln_two_pi_at_width,
    pi,
)
from decimo.bigfloat.exponential import (
    exp_at_width,
    ln_at_width,
    round_by_deciding_at,
)
from decimo.bigfloat.ieee import is_integer
from decimo.bigfloat.rounding import (
    checked_precision,
    guard_bits,
    leading_bit_position,
    rounded_beside,
    tightened,
)
from decimo.bigfloat.trigonometric import _cot_kernel, _sin_kernel
from decimo.bigint.bigint import BigInt
from decimo.errors import BaseError, OverflowError, RuntimeError
from decimo.rounding_mode import RoundingMode


comptime GAMMA_SLACK = 4
"""Units in the last place the three kernels may be off by.

Each works with enough extra bits that its own steps cost less than one unit,
and rounds once at the end.
"""

comptime _LARGEST_LEADING_BIT = 60
"""The leading bit from which `gamma` is out of range for sure.

`gamma(2^60)` is about `2^(2^65)`, far past the largest exponent. The exact
limit is lower, near `1.7E+17`, and the exponential finds it.
"""


# ===----------------------------------------------------------------------=== #
# Stirling's series
# ===----------------------------------------------------------------------=== #


def _shift_target(working: Int) -> Int:
    """The argument from which Stirling's series is used.

    Args:
        working: The bits the sum is taken to.

    Returns:
        The smallest `z` the series is given.

    Notes:

    The smallest term of the series is about `e^(-2 pi z)`, so `z` has to be
    above `0.11 * working`. A larger one costs more steps in the product and
    needs fewer Bernoulli numbers. Anything from a fifth to a half takes
    about the same time once the numbers are there, and a third keeps the
    first call cheap too.
    """
    return working // 3 + 2


def _stirling_sum[
    derivative: Bool = False
](z: BigFloat, scale: Int) raises BaseError -> BigInt:
    """`S(z)`, the part of Stirling's series that is a sum.

    Parameters:
        derivative: Whether to return `-S'(z)` instead, the sum of
            `B(2k) / (2k z^(2k))`.

    Args:
        z: The argument, positive and at least `_shift_target(scale)`.
        scale: The bits of the fixed point.

    Returns:
        The sum times `2^scale`, off by less than one unit for each term.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    The Bernoulli numbers grow as fast as the powers of `1/z` shrink, so a
    power kept to a fixed number of places would lose its bits long before
    the terms are small. It is kept as a significand and an exponent
    instead, and its significand is cut to the bits its term still needs.
    """
    if leading_bit_position(z) > BigInt(scale):
        # The first term is `1/(12 z)`, or less, and below one unit.
        return BigInt.zero()
    var leading = z.exponent + z.precision - 1

    # `1/z` and `1/z^2` as `value * 2^-places`.
    var bits = scale + Int(bit_width(UInt(scale))) + 8
    var top = z.precision + bits
    var reciprocal = (BigInt.one() << top).truncate_divide(z.significand)
    var reciprocal_places = top + z.exponent
    var square = reciprocal * reciprocal
    var square_places = 2 * reciprocal_places
    var power: BigInt
    var power_places: Int
    comptime if derivative:
        power = square.copy()
        power_places = square_places
    else:
        power = reciprocal^
        power_places = reciprocal_places
    _cut_to(power, power_places, bits)
    _cut_to(square, square_places, bits)

    var log2_z = Float64(leading)
    if leading < 60:
        log2_z = log2(Float64((z.significand >> -z.exponent).to_int()))
    var table = bernoulli_table(terms_of_the_series(log2_z, scale))

    var total = BigInt.zero()
    var k = 1
    while True:
        if k > table[].count():
            table = bernoulli_table(k + 8)
        var numerator = table[].numerator[k - 1].copy()
        var numerator_places = 0
        _cut_to(numerator, numerator_places, bits)
        var product = power * numerator
        var shift = power_places + numerator_places - scale
        var term: BigInt
        if shift >= 0:
            term = product >> shift
        else:
            term = product << -shift
        var divisor = 2 * k
        comptime if not derivative:
            divisor *= 2 * k - 1
        term = term.truncate_divide(
            table[].denominator[k - 1] * BigInt(divisor)
        )
        if term.is_zero():
            return total^
        if k % 2 == 1:
            total += term
        else:
            total -= term
        # A later term is smaller, so it needs fewer bits.
        bits = min(bits, term.bit_length() + Int(bit_width(UInt(scale))) + 8)
        _cut_to(square, square_places, bits)
        power = power * square
        power_places += square_places
        _cut_to(power, power_places, bits)
        k += 1


def _cut_to(mut value: BigInt, mut places: Int, bits: Int):
    """Drops the low bits of a scaled integer.

    Args:
        value: The integer, never negative. Cut to `bits` bits if longer.
        places: The power of two it is divided by, lowered to match.
        bits: How many bits to keep.
    """
    var extra = value.bit_length() - bits
    if extra > 0:
        value >>= extra
        places -= extra


def _log_gamma_of_large(z: BigFloat, working: Int) raises BaseError -> BigFloat:
    """`ln gamma(z)` by Stirling's series.

    Args:
        z: The argument, at least `_shift_target(working)`.
        working: The bits to work in.

    Returns:
        The logarithm, within a few units of `working` bits.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var half = BigFloat.power_of_two(-1)
    var total = bigfloat_arithmetics.multiply(
        bigfloat_arithmetics.subtract(z, half, working),
        ln_at_width(z, working),
        working,
    )
    total = bigfloat_arithmetics.subtract(total, z, working)
    total = bigfloat_arithmetics.add(
        total,
        bigfloat_arithmetics.multiply(
            ln_two_pi_at_width(working), half, working
        ),
        working,
    )
    var series = _stirling_sum(z, working)
    if series.is_zero():
        return total^
    return bigfloat_arithmetics.add(
        total,
        BigFloat.from_rounded_parts(series, -working, working, False),
        working,
    )


# ===----------------------------------------------------------------------=== #
# Moving the argument up
# ===----------------------------------------------------------------------=== #


def _steps_up(x: BigFloat, working: Int) raises BaseError -> Int:
    """How many whole steps bring `x` to where the series is used.

    Args:
        x: The argument, positive.
        working: The bits the series will work in.

    Returns:
        The steps, zero for an argument that is already large enough, and
        otherwise one more than a multiple of eight.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var target = _shift_target(working)
    var leading = leading_bit_position(x)
    if leading >= BigInt(62):
        return 0
    var whole = 0
    if leading >= BigInt.zero():
        if x.exponent >= 0:
            whole = (x.significand << x.exponent).to_int()
        else:
            whole = (x.significand >> -x.exponent).to_int()
    if whole >= target:
        return 0
    # One more than a multiple of eight, as `_rising_product()` takes them.
    return (target - whole + 6) // 8 * 8 + 1


def _rising_product(
    x: BigFloat, steps: Int, working: Int
) raises BaseError -> BigFloat:
    """`x (x + 1) ... (x + steps - 1)`.

    Args:
        x: The argument, positive.
        steps: The count of factors, one more than a multiple of eight.
        working: The bits to work in.

    Returns:
        The product, off by about one unit for each factor at most.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    The factors after the first are at least one, so they are kept in fixed
    point. Eight of them, from `X = x + k`, are multiplied together through
    `t = X (X + 7)`:

        X (X + 1) ... (X + 7) = t (t + 12) (t (t + 16) + 60)

    `t` is `x^2 + (2k + 7) x + k (k + 7)`, which needs no long product once
    `x^2` is known. So eight factors cost three long products, not eight.
    """
    if steps == 1:
        return x.copy()
    var fixed = _fixed_point_of(x, working)
    var product = _blocks_of_eight(
        fixed[0], fixed[1], fixed[2], 0, (steps - 1) // 8, working
    )
    return bigfloat_arithmetics.multiply(
        x,
        BigFloat.from_rounded_parts(product[0], -product[1], working, False),
        working,
    )


def _blocks_of_eight(
    x: BigInt, square: BigInt, places: Int, start: Int, stop: Int, bits: Int
) raises BaseError -> Tuple[BigInt, Int]:
    """The product of some blocks of eight factors; see `_rising_product()`.

    Args:
        x: The argument times `2^places`.
        square: Its square times `2^places`.
        places: The bits of the fixed point.
        start: The first block. Block `b` starts at the factor `x + 8b + 1`.
        stop: One past the last block, above `start`.
        bits: How many bits of a product to keep.

    Returns:
        An integer, and the power of two it is divided by.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    The halves are multiplied together, so an argument with few digits keeps
    its products short until near the end.
    """
    if stop - start > 1:
        var middle = start + (stop - start) // 2
        var left = _blocks_of_eight(x, square, places, start, middle, bits)
        var right = _blocks_of_eight(x, square, places, middle, stop, bits)
        var product = left[0] * right[0]
        var product_places = left[1] + right[1]
        _cut_to(product, product_places, bits)
        return (product^, product_places)

    var k = 8 * start + 1
    var t = square + x * BigInt(2 * k + 7) + (BigInt(k * (k + 7)) << places)
    var both = t * t
    var wide = t << places
    var first = both + wide * BigInt(12)
    var second = both + wide * BigInt(16) + (BigInt(60) << (2 * places))
    var first_places = 2 * places
    var second_places = 2 * places
    _cut_to(first, first_places, bits)
    _cut_to(second, second_places, bits)
    var product = first * second
    var product_places = first_places + second_places
    _cut_to(product, product_places, bits)
    return (product^, product_places)


def _fixed_point_of(
    x: BigFloat, working: Int
) raises BaseError -> Tuple[BigInt, BigInt, Int]:
    """`x` and its square, as the blocks of eight take them.

    Args:
        x: The argument, positive.
        working: The bits of the fixed point, unless fewer hold the square
            exactly, which keeps the blocks short.

    Returns:
        The two integers, and the power of two both are divided by.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var short = tightened(x)
    if short.exponent > -(working // 2):
        var own = max(-short.exponent, 0)
        var value = short.significand << (short.exponent + own)
        var square = value * value
        return (value << own, square^, 2 * own)
    var shift = short.exponent + working
    var value: BigInt
    if shift >= 0:
        value = short.significand << shift
    else:
        value = short.significand >> -shift
    var square = (value * value) >> working
    return (value^, square^, working)


def _sum_of_reciprocals(
    x: BigFloat, steps: Int, working: Int
) raises BaseError -> BigFloat:
    """`1/x + 1/(x + 1) + ... + 1/(x + steps - 1)`.

    Args:
        x: The argument, positive.
        steps: The count of terms, one more than a multiple of eight.
        working: The bits to work in.

    Returns:
        The sum, off by about one unit for each term at most.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    This is the derivative of the logarithm of `_rising_product()`, so it is
    `P'/P` for the product `P` of the factors after the first. One division
    does for all of them.
    """
    var first = bigfloat_arithmetics.divide(BigFloat.from_int(1, 1), x, working)
    if steps == 1:
        return first^
    var fixed = _fixed_point_of(x, working)
    var parts = _blocks_and_derivative(
        fixed[0], fixed[1], fixed[2], 0, (steps - 1) // 8, working
    )
    var rest = bigfloat_arithmetics.divide(
        BigFloat.from_rounded_parts(parts[1], 0, working, False),
        BigFloat.from_rounded_parts(parts[0], 0, working, False),
        working,
    )
    return bigfloat_arithmetics.add(first, rest, working)


def _blocks_and_derivative(
    x: BigInt, square: BigInt, places: Int, start: Int, stop: Int, bits: Int
) raises BaseError -> Tuple[BigInt, BigInt, Int]:
    """What `_blocks_of_eight()` returns, and its derivative in `x`.

    Args:
        x: The argument times `2^places`.
        square: Its square times `2^places`.
        places: The bits of the fixed point.
        start: The first block. Block `b` starts at the factor `x + 8b + 1`.
        stop: One past the last block, above `start`.
        bits: How many bits of a product to keep.

    Returns:
        The product, its derivative, and the power of two both are divided
        by.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    With `t = X (X + 7)`, a block is `f g` for `f = t (t + 12)` and
    `g = t (t + 16) + 60`, and its derivative is

        (2X + 7) ((2t + 12) g + (2t + 16) f)
    """
    if stop - start > 1:
        var middle = start + (stop - start) // 2
        var left = _blocks_and_derivative(
            x, square, places, start, middle, bits
        )
        var right = _blocks_and_derivative(
            x, square, places, middle, stop, bits
        )
        var product = left[0] * right[0]
        var derivative = left[1] * right[0] + left[0] * right[1]
        var both_places = left[2] + right[2]
        _cut_both_to(product, derivative, both_places, bits)
        return (product^, derivative^, both_places)

    var k = 8 * start + 1
    var one = BigInt.one() << places
    var t = square + x * BigInt(2 * k + 7) + one * BigInt(k * (k + 7))
    var both = t * t
    var wide = t << places
    var f = both + wide * BigInt(12)
    var g = both + wide * BigInt(16) + (BigInt(60) << (2 * places))
    var half_places = 2 * places
    _cut_both_to(g, f, half_places, bits)
    var twice = t << 1
    var slope = (twice + one * BigInt(12)) * g + (twice + one * BigInt(16)) * f
    var slope_places = places + half_places
    _cut_to(slope, slope_places, bits)
    slope = slope * ((x << 1) + one * BigInt(2 * k + 7))
    slope_places += places

    var product = f * g
    var product_places = 2 * half_places
    var shift = slope_places - product_places
    if shift >= 0:
        slope >>= shift
    else:
        slope = slope << -shift
    _cut_both_to(product, slope, product_places, bits)
    return (product^, slope^, product_places)


def _cut_both_to(
    mut value: BigInt, mut other: BigInt, mut places: Int, bits: Int
):
    """Drops the same low bits of two scaled integers.

    Args:
        value: The integer whose length decides, never negative.
        other: The one that is cut along with it.
        places: The power of two both are divided by, lowered to match.
        bits: How many bits of `value` to keep.
    """
    var extra = value.bit_length() - bits
    if extra > 0:
        value >>= extra
        other >>= extra
        places -= extra


# ===----------------------------------------------------------------------=== #
# The nearest integer and the reflection
# ===----------------------------------------------------------------------=== #


def _nearest_integer(x: BigFloat) raises BaseError -> Tuple[BigInt, BigFloat]:
    """The integer nearest to `x`, and what is left over.

    Args:
        x: The argument, finite.

    Returns:
        The integer `n` and `x - n`, which is exact and at most a half in
        magnitude.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if x.is_zero() or leading_bit_position(x) < BigInt(-1):
        return (BigInt.zero(), x.copy())
    var magnitude: BigInt
    if x.exponent >= 0:
        magnitude = x.significand << x.exponent
        if x.sign:
            magnitude = -magnitude
        return (magnitude^, BigFloat.zero(1))
    var places = -x.exponent
    magnitude = (x.significand + (BigInt.one() << (places - 1))) >> places
    var rest = x.significand - (magnitude << places)
    if x.sign:
        magnitude = -magnitude
        rest = -rest
    if rest.is_zero():
        return (magnitude^, BigFloat.zero(1))
    return (
        magnitude^,
        BigFloat.from_rounded_parts(
            abs(rest), x.exponent, rest.bit_length(), rest.sign
        ),
    )


def _is_odd(value: BigInt) -> Bool:
    """Whether an integer is odd.

    Args:
        value: The integer.

    Returns:
        True when it is.
    """
    return not value.is_zero() and value.trailing_zeros() == 0


def _pi_over_sine(rest: BigFloat, working: Int) raises BaseError -> BigFloat:
    """`pi / sin(pi rest)`.

    Args:
        rest: The distance from the nearest integer, not zero.
        working: The bits to work in.

    Returns:
        The quotient, within a few units, with the sign of `rest`.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var turn = pi(working)
    return bigfloat_arithmetics.divide(
        turn,
        _sin_kernel(
            bigfloat_arithmetics.multiply(turn, rest, working), working
        ),
        working,
    )


def _bits_of_log_gamma(x: BigFloat, working: Int) raises BaseError -> Int:
    """How many bits the whole part of `ln gamma` takes near `x`.

    Args:
        x: The argument, below `2^60` in magnitude.
        working: The bits that will be worked in, about.

    Returns:
        A count that is at least the bits of `z ln z`, for the `z` the
        series is given.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var bits = Int(bit_width(UInt(_shift_target(working)))) + 1
    var leading = leading_bit_position(x)
    if leading > BigInt(bits):
        bits = leading.to_int() + 1
    return bits + Int(bit_width(UInt(bits)))


# ===----------------------------------------------------------------------=== #
# The kernels
# ===----------------------------------------------------------------------=== #


def gamma_at_width(x: BigFloat, width: Int) raises BaseError -> BigFloat:
    """`gamma(x)` to `width` bits.

    Args:
        x: The argument, finite, and not zero or a negative integer.
        width: The bits wanted.

    Returns:
        The value, within `GAMMA_SLACK` units of the last place.

    Raises:
        OverflowError: If the value is too large or too small to represent.
        BaseError: Propagated from the arithmetic.

    Notes:

    The exponential turns an absolute error of `ln gamma(z)` into a relative
    one, so the working width carries the bits of that logarithm's whole
    part as well.
    """
    var leading = leading_bit_position(x)
    if leading >= BigInt(_LARGEST_LEADING_BIT):
        raise OverflowError(
            message=(
                "The result is too small to represent." if x.sign else "The result is too large to represent."
            ),
            function="gamma()",
        )
    var working = width + Int(bit_width(UInt(width))) + 16
    working += _bits_of_log_gamma(x, working + 64)

    var result: BigFloat
    if leading < BigInt(-(width + 8)):
        # `gamma(x) = 1/x - 0.577...`, and the constant is out of reach.
        result = bigfloat_arithmetics.divide(
            BigFloat.from_int(1, 1), x, working
        )
    elif x.sign:
        var parts = _nearest_integer(x)
        var mirrored = _gamma_of_positive(
            bigfloat_arithmetics.subtract(BigFloat.from_int(1, 1), x, working),
            working,
        )
        result = bigfloat_arithmetics.divide(
            _pi_over_sine(parts[1], working), mirrored, working
        )
        if _is_odd(parts[0]):
            result = -result
    else:
        result = _gamma_of_positive(x, working)
    return BigFloat.from_rounded_parts(
        result.significand, result.exponent, width, result.sign
    )


def _gamma_of_positive(x: BigFloat, working: Int) raises BaseError -> BigFloat:
    """`gamma(x)` for a positive `x`.

    Args:
        x: The argument.
        working: The bits to work in.

    Returns:
        The value. Its error is about `ln gamma(z)` units of `working` bits.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var steps = _steps_up(x, working)
    if steps == 0:
        return exp_at_width(_log_gamma_of_large(x, working), working)
    var z = bigfloat_arithmetics.add(x, BigFloat.from_int(steps, 64), working)
    return bigfloat_arithmetics.divide(
        exp_at_width(_log_gamma_of_large(z, working), working),
        _rising_product(x, steps, working),
        working,
    )


def lgamma_at_width(x: BigFloat, width: Int) raises BaseError -> BigFloat:
    """`ln |gamma(x)|` to `width` bits.

    Args:
        x: The argument, finite, and not one, two, zero or a negative
            integer.
        width: The bits wanted.

    Returns:
        The value, within `GAMMA_SLACK` units of the last place.

    Raises:
        BaseError: Propagated from the arithmetic, or if the value is too close
            to zero to be found.

    Notes:

    Next to one and two the value is a multiple of the distance, `-0.577 d`
    and `0.423 d`, and once `d` is below the last place the multiple is all
    there is to compute. Everywhere else the parts are added up and their
    largest exponent is compared with the sum's. The difference is what the
    sum lost, and if the extra bits do not cover it, the kernel starts again
    with that many.
    """
    var margin = Int(bit_width(UInt(width))) + 16
    var leading = leading_bit_position(x)
    if leading < BigInt(-(width + 8)):
        # `gamma(x)` is `1/x` there.
        return -ln_at_width(abs(x), width)

    var extra = 0
    if not x.sign and leading >= BigInt(-1) and leading <= BigInt.one():
        # The nearest integer is one or two, or the argument is far from
        # both.
        var parts = _nearest_integer(x)
        var near_one = parts[0] == BigInt.one()
        if near_one or parts[0] == BigInt(2):
            var distance = leading_bit_position(parts[1])
            if distance < BigInt(-(width + 8)):
                var slope = euler_gamma_at_width(width + 8)
                if near_one:
                    slope = -slope
                else:
                    slope = bigfloat_arithmetics.subtract(
                        BigFloat.from_int(1, 1), slope, width + 8
                    )
                return bigfloat_arithmetics.multiply(slope, parts[1], width)
            extra = -distance.to_int()
    if leading < BigInt(bit_width(UInt(_shift_target(width)))):
        # The argument will be moved up, and `ln gamma(z)` is then much larger
        # than the result.
        extra += _bits_of_log_gamma(x, width + margin + extra)

    for _ in range(64):
        var working = width + margin + extra
        var parts = _parts_of_lgamma(x, working)
        var value = bigfloat_arithmetics.add(parts[0], parts[1], working)
        if value.is_zero():
            extra += working
            continue
        var largest = leading_bit_position(parts[2])
        var lost = (largest - leading_bit_position(value)).to_int()
        # The width of the count of steps is in the margin already.
        if lost <= extra + 8:
            return BigFloat.from_rounded_parts(
                value.significand, value.exponent, width, value.sign
            )
        if lost + margin >= working:
            # Only rounding errors are left, and they do not tell how much was
            # lost. Doubling gets there in a few passes.
            extra += working
        else:
            extra = lost
    raise RuntimeError(
        "lgamma() is too close to zero here for its digits to be found"
    )


def _parts_of_lgamma(
    x: BigFloat, working: Int
) raises BaseError -> Tuple[BigFloat, BigFloat, BigFloat]:
    """The two numbers whose sum is `ln |gamma(x)|`.

    Args:
        x: The argument, as `lgamma_at_width()` takes it.
        working: The bits to work in.

    Returns:
        The two numbers, and a third that is at least as large as anything
        added up to make them.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var argument = x.copy()
    if x.sign:
        argument = bigfloat_arithmetics.subtract(
            BigFloat.from_int(1, 1), x, working
        )
    var steps = _steps_up(argument, working)
    var z = argument.copy()
    var second = BigFloat.zero(working)
    if steps > 0:
        z = bigfloat_arithmetics.add(
            argument, BigFloat.from_int(steps, 64), working
        )
        second = -ln_at_width(
            _rising_product(argument, steps, working), working
        )
    var first = _log_gamma_of_large(z, working)
    # `z ln z` is the largest part of the first one, and of the second too.
    var largest = bigfloat_arithmetics.multiply(z, ln_at_width(z, 64), 64)
    if x.sign:
        # `ln |gamma(x)| = ln(pi / |sin(pi x)|) - ln gamma(1 - x)`.
        var sine = abs(_pi_over_sine(_nearest_integer(x)[1], working))
        var reflected = ln_at_width(sine, working)
        largest = bigfloat_arithmetics.add(largest, abs(reflected), 64)
        first = -first
        second = bigfloat_arithmetics.subtract(reflected, second, working)
    return (first^, second^, largest^)


def digamma_at_width(x: BigFloat, width: Int) raises BaseError -> BigFloat:
    """`psi(x)` to `width` bits.

    Args:
        x: The argument, finite, and not zero or a negative integer.
        width: The bits wanted.

    Returns:
        The value, within `GAMMA_SLACK` units of the last place.

    Raises:
        BaseError: Propagated from the arithmetic, or if the value is too close
            to zero to be found.

    Notes:

    The parts are added up and the largest of them is compared with the sum,
    as in `lgamma_at_width()`.
    """
    if leading_bit_position(x) < BigInt(-(width + 8)):
        # `psi(x) = -1/x - 0.577...`, and the constant is out of reach.
        return -bigfloat_arithmetics.divide(BigFloat.from_int(1, 1), x, width)
    var margin = Int(bit_width(UInt(width))) + 16
    var extra = 0
    for _ in range(64):
        var working = width + margin + extra
        var parts = _digamma_and_largest(x, working)
        if parts[0].is_zero():
            extra += working
            continue
        var lost = (parts[1] - leading_bit_position(parts[0])).to_int()
        # The width of the count of steps is in the margin already.
        if lost <= extra + 8:
            return BigFloat.from_rounded_parts(
                parts[0].significand, parts[0].exponent, width, parts[0].sign
            )
        if lost + margin >= working:
            # Only rounding errors are left, and they do not tell how much was
            # lost. Doubling gets there in a few passes.
            extra += working
        else:
            extra = lost
    raise RuntimeError(
        "digamma() is too close to zero here for its digits to be found"
    )


def _digamma_and_largest(
    x: BigFloat, working: Int
) raises BaseError -> Tuple[BigFloat, BigInt]:
    """`psi(x)`, and the size of the largest part that was added up.

    Args:
        x: The argument, as `digamma_at_width()` takes it.
        working: The bits to work in.

    Returns:
        The value, and the leading bit of the largest part. The value is off
        by a few units of `working` bits of that part.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var argument = x.copy()
    if x.sign:
        argument = bigfloat_arithmetics.subtract(
            BigFloat.from_int(1, 1), x, working
        )
    var steps = _steps_up(argument, working)
    var z = argument.copy()
    if steps > 0:
        z = bigfloat_arithmetics.add(
            argument, BigFloat.from_int(steps, 64), working
        )

    # `ln z - 1/(2z) - sum of B(2k) / (2k z^(2k))`.
    var value = ln_at_width(z, working)
    var largest = leading_bit_position(value)
    if leading_bit_position(z) <= BigInt(working):
        # For a larger one `1/(2z)` is below the last place, and its exponent
        # could be out of range.
        value = bigfloat_arithmetics.subtract(
            value,
            bigfloat_arithmetics.divide(BigFloat.power_of_two(-1), z, working),
            working,
        )
    var series = _stirling_sum[derivative=True](z, working)
    if not series.is_zero():
        value = bigfloat_arithmetics.subtract(
            value,
            BigFloat.from_rounded_parts(series, -working, working, False),
            working,
        )
    if steps > 0:
        var taken = _sum_of_reciprocals(argument, steps, working)
        largest = max(largest, leading_bit_position(taken))
        value = bigfloat_arithmetics.subtract(value, taken, working)
    if x.sign:
        # `cot` has the period `pi`, so the whole part does not matter.
        var rest = _nearest_integer(x)[1].copy()
        var turn = pi(working)
        var reflected = bigfloat_arithmetics.multiply(
            turn,
            _cot_kernel(
                bigfloat_arithmetics.multiply(turn, rest, working), working
            ),
            working,
        )
        largest = max(largest, leading_bit_position(reflected))
        value = bigfloat_arithmetics.subtract(value, reflected, working)
    return (value^, largest^)


# ===----------------------------------------------------------------------=== #
# The arguments the loop cannot settle
# ===----------------------------------------------------------------------=== #


def _is_a_pole(x: BigFloat) raises BaseError -> Bool:
    """Whether `x` is zero or a negative integer.

    Args:
        x: The argument, finite.

    Returns:
        True at a pole of `gamma`.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    return x.is_zero() or (x.sign and is_integer(x))


def _beside_an_exact_value(
    x: BigFloat, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> Optional[BigFloat]:
    """`gamma(x)` when `x` is an integer or very close to one.

    Args:
        x: The argument, finite and not a pole.
        precision: The bits the result keeps.
        rounding_mode: How to round.

    Returns:
        The rounded value, or nothing when the loop can settle.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    With `d` the distance to the integer and `psi` the digamma function:

        gamma(n + d)  = (n - 1)! (1 + psi(n) d + ...)           for n >= 1
        gamma(-n + d) = (-1)^n / (n! d) (1 + psi(n + 1) d + ...)

    The first is next to an integer. The second is next to a binary fraction
    only if `n! d` is a power of two, so only for `n` of zero, one or two.
    Once the correction is below a guard unit only its side matters, and the
    side is known: `psi(1)` is negative, and `psi` of every larger integer is
    positive.

    `(n - 1)!` has more than `precision + 1` significant bits once `n` is
    above `precision + 18`, trailing zeros left out. It is then not on a
    rounding boundary, and the loop settles.
    """
    # This also keeps a huge argument from being written out as an integer.
    if leading_bit_position(x) > BigInt(bit_width(UInt(precision + 18))):
        return None
    var parts = _nearest_integer(x)
    if abs(parts[0]) > BigInt(precision + 18):
        return None
    var n = parts[0].to_int()
    var exact: BigFloat
    if n >= 1:
        if parts[1].is_zero():
            return BigFloat.from_bigint(
                BigInt(n - 1).factorial(), precision, rounding_mode
            )
        exact = BigFloat.from_bigint_exactly(BigInt(n - 1).factorial())
    else:
        if n < -2 or parts[1].is_zero():
            return None
        var distance = tightened(parts[1])
        if distance.precision != 1:
            return None
        # `0!`, `1!` and `2!` are one, one and two.
        if distance.exponent == Int.min:
            return None
        exact = BigFloat(
            significand=BigInt.one(),
            exponent=-distance.exponent - (1 if n == -2 else 0),
            precision=1,
            sign=distance.sign != (n == -1),
        )
        n = 1 - n

    # `|psi(n)|` is below the bit length of `n`, and the terms after the
    # first add less than as much again.
    var tight = tightened(exact)
    var correction = leading_bit_position(parts[1]) + BigInt(
        2 + Int(bit_width(UInt(bit_width(UInt(n)))))
    )
    if correction > BigInt(-(tight.precision + guard_bits(tight, precision))):
        return None
    # The correction is negative when just one of `psi(n)` and `d` is.
    return rounded_beside(
        tight, precision, rounding_mode, (n == 1) != parts[1].sign
    )


def _digamma_beside_a_pole(
    x: BigFloat, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> Optional[BigFloat]:
    """`psi(x)` when `x` is so close to a pole that `-1/d` is nearly exact.

    Args:
        x: The argument, finite and not a pole.
        precision: The bits the result keeps.
        rounding_mode: How to round.

    Returns:
        The rounded value, or nothing when the loop can settle.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    With `d` the distance to the pole at `-n`:

        psi(-n + d) = -1/d + psi(n + 1) + ...

    `-1/d` is a binary fraction only when `d` is a power of two. Only the
    side of the correction matters then: `psi(1)` is negative, and `psi` of
    every larger integer is positive.
    """
    if not x.sign and leading_bit_position(x) >= BigInt(-1):
        return None
    var parts = _nearest_integer(x)
    var distance = tightened(parts[1])
    if distance.precision != 1 or distance.exponent == Int.min:
        return None
    var exact = BigFloat.power_of_two(-distance.exponent)
    if not distance.sign:
        exact = -exact
    # `|psi(n + 1)|` is below the bit length of `n`, and one more.
    var correction = BigInt(distance.exponent) + BigInt(
        2 + Int(bit_width(UInt(parts[0].bit_length() + 1)))
    )
    var tight = tightened(exact)
    if correction > BigInt(-(tight.precision + guard_bits(tight, precision))):
        return None
    return rounded_beside(
        tight,
        precision,
        rounding_mode,
        parts[0].is_zero() == distance.sign,
    )


# ===----------------------------------------------------------------------=== #
# The functions
# ===----------------------------------------------------------------------=== #


def gamma(
    x: BigFloat,
    precision: Int,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError -> BigFloat:
    """The gamma function of a value, correctly rounded.

    Args:
        x: The argument.
        precision: How many bits the result keeps. Must be positive.
        rounding_mode: Which way to round.

    Returns:
        The float of `precision` bits nearest `gamma(x)`.

    Raises:
        ValueError: If `precision` is not positive.
        OverflowError: If the result is too large or too small to represent.
        BaseError: Propagated from the arithmetic.

    Notes:

    `gamma(n)` is `(n - 1)!` for a positive integer. A zero gives an infinity
    of the same sign, and a negative integer or a negative infinity a NaN, as
    in C.
    """
    _ = checked_precision(precision, "gamma()")
    if x.is_nan():
        return BigFloat.nan(precision)
    if x.is_infinite():
        if x.sign:
            return BigFloat.nan(precision)
        return BigFloat.infinity(precision, False)
    if x.is_zero():
        return BigFloat.infinity(precision, x.sign)
    if _is_a_pole(x):
        return BigFloat.nan(precision)
    var beside = _beside_an_exact_value(x, precision, rounding_mode)
    if beside:
        return beside.take()
    return round_by_deciding_at[gamma_at_width, GAMMA_SLACK](
        x, precision, rounding_mode
    )


def lgamma(
    x: BigFloat,
    precision: Int,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError -> BigFloat:
    """The natural logarithm of `|gamma(x)|`, correctly rounded.

    Args:
        x: The argument.
        precision: How many bits the result keeps. Must be positive.
        rounding_mode: Which way to round.

    Returns:
        The float of `precision` bits nearest the logarithm.

    Raises:
        ValueError: If `precision` is not positive.
        BaseError: Propagated from the arithmetic.

    Notes:

    This stays in range long after `gamma(x)` has left it. The sign of
    `gamma(x)` is not returned: it is negative when `floor(x)` is negative
    and odd.

    `lgamma(1)` and `lgamma(2)` are a positive zero. A zero, a negative
    integer and either infinity give a positive infinity, as in C.
    """
    _ = checked_precision(precision, "lgamma()")
    if x.is_nan():
        return BigFloat.nan(precision)
    if x.is_infinite() or _is_a_pole(x):
        return BigFloat.infinity(precision, False)
    if x == BigFloat.from_int(1, 1) or x == BigFloat.from_int(2, 2):
        return BigFloat.zero(precision)
    return round_by_deciding_at[lgamma_at_width, GAMMA_SLACK](
        x, precision, rounding_mode
    )


def digamma(
    x: BigFloat,
    precision: Int,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError -> BigFloat:
    """The digamma function of a value, correctly rounded.

    Args:
        x: The argument.
        precision: How many bits the result keeps. Must be positive.
        rounding_mode: Which way to round.

    Returns:
        The float of `precision` bits nearest `psi(x)`, the derivative of
        `ln |gamma(x)|`.

    Raises:
        ValueError: If `precision` is not positive.
        OverflowError: If the result is too large to represent.
        BaseError: Propagated from the arithmetic.

    Notes:

    A zero gives an infinity of the opposite sign, and a negative integer or a
    negative infinity a NaN.
    """
    _ = checked_precision(precision, "digamma()")
    if x.is_nan():
        return BigFloat.nan(precision)
    if x.is_infinite():
        if x.sign:
            return BigFloat.nan(precision)
        return BigFloat.infinity(precision, False)
    if x.is_zero():
        return BigFloat.infinity(precision, not x.sign)
    if _is_a_pole(x):
        return BigFloat.nan(precision)
    var beside = _digamma_beside_a_pole(x, precision, rounding_mode)
    if beside:
        return beside.take()
    return round_by_deciding_at[digamma_at_width, GAMMA_SLACK](
        x, precision, rounding_mode
    )
