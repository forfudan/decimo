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


"""The Riemann zeta function.

    zeta(s) = 1 + 1/2^s + 1/3^s + ...

For a positive `s` the kernel adds the first terms and takes the rest from the
Euler-Maclaurin formula:

    zeta(s) = sum of k^(-s) for k < N, + N^(1 - s) / (s - 1) + N^(-s) / 2
              + sum of B(2j) / (2j)! s (s + 1) ... (s + 2j - 2) N^(1 - s - 2j)

What is left out after any term of the last sum is smaller than the next one.
The formula holds below one as well, where the series itself does not converge.

A negative `s` is reflected, with `t = 1 - s`:

    zeta(1 - t) = 2 (2 pi)^(-t) cos(pi t / 2) gamma(t) zeta(t)

Three kinds of argument are answered directly, because the loop that decides a
rounding cannot settle there, or only at a great width: a large `s`, where the
value is next to one, an `s` next to zero, where it is next to `-1/2`, and an `s`
next to one, where it is next to `1/(s - 1)`, if that is a float.
"""

from std.bit import bit_width

import decimo.bigfloat.arithmetics as bigfloat_arithmetics
from decimo.bigfloat.bernoulli import bernoulli_table
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.constants import ln_two_pi_at_width, pi
from decimo.bigfloat.exponential import (
    exp_at_width,
    ln_at_width,
    round_by_deciding_at,
)
from decimo.bigfloat.gamma import (
    _cut_to,
    _is_odd,
    _nearest_integer,
    lgamma_at_width,
)
from decimo.bigfloat.rounding import (
    checked_precision,
    guard_bits,
    leading_bit_position,
    rounded_beside,
    tightened,
    to_fixed_point,
    working_width,
)
from decimo.bigfloat.trigonometric import _sin_kernel
from decimo.bigint.bigint import BigInt
from decimo.errors import BaseError, OverflowError, RuntimeError
from decimo.rounding_mode import RoundingMode


comptime ZETA_SLACK = 4
"""Units in the last place the kernel may be off by.

It works with enough extra bits that its own steps cost less than one unit,
and rounds once at the end.
"""


# ===----------------------------------------------------------------------=== #
# The Euler-Maclaurin formula
# ===----------------------------------------------------------------------=== #


def _powers_of_integers(
    s: BigFloat, count: Int, scale: Int
) raises BaseError -> List[BigInt]:
    """`k^(-s)` for `k` from one to `count`.

    Args:
        s: The exponent, positive.
        count: The largest `k`.
        scale: The bits of the fixed point.

    Returns:
        The powers times `2^scale`, at index `k - 1`, off by less than two
        units for each prime factor of `k`.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    An integer `s` needs only divisions. For any other one a prime takes a
    logarithm and an exponential, and a composite is the product of two powers
    that are there already.
    """
    var one = BigInt.one() << scale
    var result = List[BigInt](capacity=count)
    result.append(one.copy())
    var tight = tightened(s)
    if tight.exponent >= 0:
        var power = (tight.significand << tight.exponent).to_int()
        for k in range(2, count + 1):
            result.append(one // BigInt(k).power(power))
        return result^

    var smallest = List[Int](length=count + 1, fill=0)
    for k in range(2, count + 1):
        if smallest[k] == 0:
            for multiple in range(k, count + 1, k):
                if smallest[multiple] == 0:
                    smallest[multiple] = k
    var width = scale + 8
    for k in range(2, count + 1):
        var p = smallest[k]
        if p < k:
            result.append((result[p - 1] * result[k // p - 1]) >> scale)
            continue
        var power = exp_at_width(
            -bigfloat_arithmetics.multiply(
                s, ln_at_width(BigFloat.from_int(k, 64), width), width
            ),
            width,
        )
        result.append(to_fixed_point(power, scale))
    return result^


def _shifted(value: BigInt, shift: Int) -> BigInt:
    """`value * 2^shift`, truncated.

    Args:
        value: The integer, not negative.
        shift: The power of two, of either sign.

    Returns:
        The integer.
    """
    if shift >= 0:
        return value << shift
    return value >> -shift


def _zeta_of_positive(
    s: BigFloat, distance: BigFloat, width: Int
) raises BaseError -> BigFloat:
    """`zeta(s)` for a positive `s`.

    Args:
        s: The argument, at most about `width`.
        distance: `s - 1`, not zero.
        width: The bits wanted.

    Returns:
        The value, within a unit or two of `width` bits.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    With `N` a quarter of the bits, about an eighth of them is the count of
    Bernoulli numbers. The terms then fall until they are far below the last
    bit. A large `s` needs fewer: from some `N` on, the powers themselves are
    below it, even after they are multiplied by `s`, and no Bernoulli number is
    needed at all.
    """
    var bits = working_width(width)
    var count = bits // 4 + 4
    var terms = bits // 8 + 8
    var size = s.to_float64()
    if size > 2.0:
        # `N^(-s)` below `2^-scale / s`, for the scale below.
        var enough = Float64(bits + 3 * Int(bit_width(UInt(bits)))) / size
        if enough < 40 and Int(2.0**enough) + 2 < count:
            count = Int(2.0**enough) + 2
            terms = 1
    # The sum of the powers for a small `s` is as large as `count`.
    var scale = bits + 2 * Int(bit_width(UInt(count)))
    return _euler_maclaurin(s, distance, count, terms, scale)


def _euler_maclaurin(
    s: BigFloat, distance: BigFloat, count: Int, terms: Int, scale: Int
) raises BaseError -> BigFloat:
    """The formula, with `count` as its `N`.

    Args:
        s: The argument, positive.
        distance: `s - 1`, not zero.
        count: Where the sum of the powers stops.
        terms: How many Bernoulli numbers to ask for at first.
        scale: The bits after the point.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic, or if the terms start to grow
            before they are small enough, which means that `count` is too low.
    """
    var powers = _powers_of_integers(s, count, scale)
    var total = BigInt.zero()
    for k in range(count - 1):
        total += powers[k]
    total += powers[count - 1] >> 1

    # `s N^(-s - 1) / 2!`, which `B(2)` multiplies, and so on. The Bernoulli
    # numbers grow as fast as these shrink, so they are kept as a significand
    # and an exponent, with the bits that the next term still needs.
    var square = BigInt(count) * BigInt(count)
    var unit = BigInt.one() << scale
    var rising = to_fixed_point(s, scale)
    var step = powers[count - 1] * rising
    var places = 2 * scale
    var bits = scale + 32
    step = (step << 32).truncate_divide(BigInt(2 * count))
    places += 32
    _cut_to(step, places, bits)
    var table = bernoulli_table(terms)
    var previous = BigInt.zero()
    var j = 1
    while True:
        if j > table[].count():
            table = bernoulli_table(j + 8)
        var numerator = table[].numerator[j - 1].copy()
        var numerator_places = 0
        _cut_to(numerator, numerator_places, bits)
        var term = _shifted(
            step * numerator, scale - places - numerator_places
        ).truncate_divide(table[].denominator[j - 1])
        if term.is_zero():
            break
        if j > 1 and term > previous:
            raise RuntimeError("zeta() has too few terms for this precision")
        if j % 2 == 1:
            total += term
        else:
            total -= term
        bits = min(bits, term.bit_length() + 48)
        previous = term^
        # Two more factors of the rising product and of the factorial.
        var first = rising + unit * BigInt(2 * j - 1)
        step = step * first
        places += scale
        _cut_to(step, places, bits + 32)
        step = step * (first + unit)
        places += scale
        _cut_to(step, places, bits + 32)
        step = step.truncate_divide(square * BigInt((2 * j + 1) * (2 * j + 2)))
        j += 1

    # `N^(1 - s) / (s - 1)`, which is large next to the pole.
    var tail = bigfloat_arithmetics.divide(
        BigFloat.from_rounded_parts(
            powers[count - 1] * BigInt(count), -scale, scale, False
        ),
        distance,
        scale,
    )
    return bigfloat_arithmetics.add(
        BigFloat.from_rounded_parts(total, -scale, scale, False), tail, scale
    )


# ===----------------------------------------------------------------------=== #
# The kernel
# ===----------------------------------------------------------------------=== #


struct ZetaArgument(Copyable, Movable):
    """An argument of `zeta`, and its distances from the points that matter.

    Next to one, and next to a negative even integer, the value depends on the
    distance alone. The caller works it out exactly, before anything is rounded.
    """

    var s: BigFloat
    """The argument."""
    var distance: BigFloat
    """`s - 1`."""
    var rest: BigFloat
    """`s / 2` less the nearest integer. Only read for a negative `s`."""
    var is_odd: Bool
    """Whether that integer is odd."""

    def __init__(
        out self,
        var s: BigFloat,
        var distance: BigFloat,
        var rest: BigFloat,
        is_odd: Bool,
    ):
        """Keeps the parts.

        Args:
            s: The argument.
            distance: `s - 1`.
            rest: `s / 2` less the nearest integer.
            is_odd: Whether that integer is odd.
        """
        self.s = s^
        self.distance = distance^
        self.rest = rest^
        self.is_odd = is_odd


def bits_of_growth(s: BigFloat) raises BaseError -> Int:
    """The bits by which rounding a negative argument moves the value.

    Args:
        s: The argument.

    Returns:
        About `log2(|s| ln |s|)` for an argument below minus one, and a few
        bits for any other one.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var leading = leading_bit_position(s)
    if not s.sign or leading < BigInt.zero():
        return 4
    return min(leading, BigInt(64)).to_int() + 10


def zeta_at_width(
    argument: ZetaArgument, width: Int
) raises BaseError -> BigFloat:
    """`zeta(s)` to `width` bits.

    Args:
        argument: The argument, not zero, not one and not a negative even
            integer. At most about `width`, and not below `2^-width` in
            magnitude. Its parts are good to `width + bits_of_growth(s) + 16`
            bits.
        width: The bits wanted.

    Returns:
        The value, within `ZETA_SLACK` units of the last place.

    Raises:
        OverflowError: If the value is too large to represent.
        BaseError: Propagated from the arithmetic.
    """
    ref s = argument.s
    var working = width + 16
    var leading = leading_bit_position(s)
    var result: BigFloat
    if not s.sign:
        result = _zeta_of_positive(s, argument.distance, working)
    else:
        if leading >= BigInt(60):
            raise OverflowError(
                message="The result is too large to represent.",
                function="zeta()",
            )
        # The bits of the whole part of `ln gamma(t) - t ln(2 pi)`.
        var bits = working + bits_of_growth(s)
        var t = -argument.distance
        var power = -bigfloat_arithmetics.multiply(
            t, ln_two_pi_at_width(bits), bits
        )
        if t != BigFloat.from_int(2, 2):
            power = bigfloat_arithmetics.add(
                power, lgamma_at_width(t, bits), bits
            )
        # Next to a zero the exponential can be out of range although the
        # product is not, so it is taken in two halves.
        var half = exp_at_width(power.scaleb(-1), working)
        result = bigfloat_arithmetics.multiply(
            _sin_kernel(
                bigfloat_arithmetics.multiply(
                    pi(working), argument.rest, working
                ),
                working,
            ),
            half,
            working,
        )
        result = bigfloat_arithmetics.multiply(result, half, working)
        # `2 zeta(t)`, and `t - 1` is `-s`.
        if t.to_float64() <= Float64(working):
            result = bigfloat_arithmetics.multiply(
                result, _zeta_of_positive(t, -s, working), working
            )
        result = bigfloat_arithmetics.add(result, result, working)
        if argument.is_odd:
            result = -result
    return BigFloat.from_rounded_parts(
        result.significand, result.exponent, width, result.sign
    )


def _zeta_kernel(s: BigFloat, width: Int) raises BaseError -> BigFloat:
    """`zeta(s)` to `width` bits, as the deciding loop calls it.

    Args:
        s: The argument, as `zeta_at_width()` takes it.
        width: The bits wanted.

    Returns:
        The value, within `ZETA_SLACK` units of the last place.

    Raises:
        OverflowError: If the value is too large to represent.
        BaseError: Propagated from the arithmetic.
    """
    var bits = width + bits_of_growth(s) + 16
    var rest = BigFloat.zero(1)
    var is_odd = False
    if s.sign:
        var parts = _nearest_integer(s.scaleb(-1))
        rest = parts[1].copy()
        is_odd = _is_odd(parts[0])
    return zeta_at_width(
        ZetaArgument(
            s.copy(),
            bigfloat_arithmetics.subtract(s, BigFloat.from_int(1, 1), bits),
            rest^,
            is_odd,
        ),
        width,
    )


# ===----------------------------------------------------------------------=== #
# The function
# ===----------------------------------------------------------------------=== #


def zeta(
    s: BigFloat,
    precision: Int,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError -> BigFloat:
    """The Riemann zeta function of a value, correctly rounded.

    Args:
        s: The argument.
        precision: How many bits the result keeps. Must be positive.
        rounding_mode: Which way to round.

    Returns:
        The float of `precision` bits nearest `zeta(s)`.

    Raises:
        ValueError: If `precision` is not positive.
        OverflowError: If the result is too large to represent.
        BaseError: Propagated from the arithmetic.

    Notes:

    `zeta(0)` is `-1/2`, and at the negative even integers the value is a
    positive zero. One gives a positive infinity, a positive infinity gives one
    and a negative one a NaN.
    """
    _ = checked_precision(precision, "zeta()")
    if s.is_nan() or (s.is_infinite() and s.sign):
        return BigFloat.nan(precision)
    var one = BigFloat.from_int(1, 1)
    if s.is_infinite():
        return BigFloat.from_int(1, precision)
    if s.is_zero():
        return -BigFloat.from_rounded_parts(BigInt.one(), -1, precision, False)
    if s == one:
        return BigFloat.infinity(precision, False)
    if s.sign and tightened(s).exponent >= 1:
        return BigFloat.zero(precision)

    if leading_bit_position(s) < BigInt(-(precision + 4)):
        # `zeta(s) = -1/2 - 0.918... s`.
        return rounded_beside(
            -BigFloat.power_of_two(-1), precision, rounding_mode, s.sign
        )
    if not s.sign:
        if s > BigFloat.from_int(precision + 4, 64):
            # `zeta(s) = 1 + 2^(-s) + ...`.
            return rounded_beside(one, precision, rounding_mode, False)
        var distance = tightened(
            bigfloat_arithmetics.subtract(s, one, s.precision + 2)
        )
        if distance.precision == 1:
            # `zeta(s) = 1/(s - 1) + 0.577...`.
            var exact = BigFloat.power_of_two(-distance.exponent)
            if distance.sign:
                exact = -exact
            if leading_bit_position(distance) < BigInt(
                -(guard_bits(exact, precision) + 3)
            ):
                return rounded_beside(
                    exact, precision, rounding_mode, distance.sign
                )
    return round_by_deciding_at[_zeta_kernel, ZETA_SLACK](
        s, precision, rounding_mode
    )
