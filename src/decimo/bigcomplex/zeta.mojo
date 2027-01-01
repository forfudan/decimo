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

"""Implements the Riemann zeta function of a `BigComplex`.

With `z = a + bi`, everything here is for `b` above zero. The conjugate of `z`
gives the conjugate. Three formulas do the work:

- For a large `a` the first terms of `1 + 1/2^z + 1/3^z + ...`.
- For any other `a` from `-1/2` on, the Euler-Maclaurin formula, as in
  `bigfloat.zeta`. It needs more terms the larger `b` is.
- For an `a` below that, the reflection formula, with `q = e^(pi i z)`:

      ln zeta(z) = (z - 1) ln(2 pi) + pi i (1 - z) / 2 + ln(1 - q)
                   + ln gamma(1 - z) + ln zeta(1 - z)

Each part is correctly rounded on its own, by working it out wider until the
rounding is decided. No reasonable width does that next to the pole at one,
where the value is about `1/(z - 1)`, next to zero, where it is about `-1/2`,
and for a large `a`, where it is about one. Those are answered from the first
terms of a series. Next to the real axis the parts are `zeta(a)` and
`b zeta'(a)`.
"""

from std.bit import bit_width

from decimo.bigcomplex.bigcomplex import BigComplex, _power_of_ten
from decimo.bigcomplex.digamma import _Parts
from decimo.bigcomplex.erf import _product, _signed_fixed, _to_float
from decimo.bigcomplex.exponential import (
    _START,
    _check_precision,
    _mirrored,
    _signed_zero,
    _undecided,
    _widest,
)
from decimo.bigcomplex.gamma import (
    _CLOSE,
    _LARGEST_EXPONENT,
    _MOST_BITS,
    _ROOM,
    _decided_sum,
    _leading,
    _leading_sum,
    _likely_loss,
    _log_gamma_on_the_right,
    _log_of_one_less_q,
    _lost,
    _more_bits,
    _out_of_range,
    _Scaled,
    _shifted,
    _size,
    _times,
    _to_binary,
    _to_decimal,
)
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigdecimal.exponential import (
    _bits_for_digits,
    _rounded_beside,
    _settled_answer,
)
from decimo.bigdecimal.special import (
    _digamma_in_binary,
    _nearest_integer,
    _zeta_in_binary,
)
import decimo.bigfloat.arithmetics as bigfloat_arithmetics
from decimo.bigfloat.bernoulli import bernoulli_table
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.comparison import compare_absolute
from decimo.bigfloat.constants import ln2, ln_two_pi_at_width, pi
from decimo.bigfloat.exponential import exp_at_width, ln_at_width
from decimo.bigfloat.gamma import _cut_to
from decimo.bigfloat.trigonometric import _cos_kernel, _sin_kernel
from decimo.bigint.bigint import BigInt
from decimo.errors import BaseError, OverflowError, RuntimeError, ValueError
from decimo.rounding_mode import RoundingMode


comptime _SLACK = 4
"""Units in the last place a part may be off by at the width it is worked out
to."""

comptime _MOST_TERMS = 1 << 22
"""The most terms of the sum of `k^(-z)` to add up.

About half of the imaginary part is needed. At this limit the powers take a few
hundred megabytes for 28 digits, and more for a higher precision.
"""


comptime _MOST_PLACES = 10_000
"""Digits before the point the imaginary part may have when more than one term
has to be added up. Each prime takes a logarithm with as many digits."""


# ===----------------------------------------------------------------------=== #
# The function
# ===----------------------------------------------------------------------=== #


def zeta(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns the Riemann zeta function, each part correctly rounded.

    For a real `z` the imaginary part is a zero, with the sign that makes
    `zeta(z.conjugate())` the conjugate of `zeta(z)`.

    Args:
        z: The argument.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The value.

    Raises:
        ValueError: If `z` is one, or the precision is not positive.
        OverflowError: If a part is too large or too small to hold, or the
            imaginary part of `z` is so large that the sum has too many terms.
        BaseError: If the rounding of a part could not be decided.
    """
    _check_precision(precision, "BigComplex.zeta()")
    ref a = z.real
    var widest = _widest(z, precision)
    if z.imag.is_zero():
        if a == BigDecimal(1):
            raise ValueError(
                message="BigComplex.zeta() is not defined for one.",
                function="BigComplex.zeta()",
            )
        var value = a.zeta(precision, rounding_mode)
        return BigComplex(
            value, _signed_zero(z.imag.sign != _is_falling(a, 4 * widest))
        )

    var b = abs(z.imag)
    var mode = _mirrored(rounding_mode) if z.imag.sign else rounding_mode
    if a.sign and _size(a) > 18:
        raise _out_of_range(False, "BigComplex.zeta()")
    if not a.sign and _size(a) > 19:
        raise _out_of_range(True, "BigComplex.zeta()")
    if _size(b) > _MOST_BITS // 8:
        raise _large_angle()

    var real = _beside_the_pole[True](a, b, precision, rounding_mode)
    var imag = _beside_the_pole[False](a, b, precision, mode)
    if not real:
        real = _beside_minus_a_half(a, b, precision, rounding_mode)
    if not real and a > BigDecimal((precision + 4) * 10 // 3 + 3):
        # The value is `1 + 1/2^z + ...`, above one for a small `b`.
        var is_below = False
        if _size(b) > -20:
            is_below = _from_binary(
                a, b, _START, 4 * widest, True, False, True
            ).real.sign
        real = _rounded_beside(
            BigDecimal(1), precision, rounding_mode, is_below
        )
    var width = precision + _START
    while not (Bool(real) and Bool(imag)):
        if width > widest:
            raise _undecided("BigComplex.zeta()")
        var wide = _wide_zeta(a, b, width, 4 * widest, not real, not imag)
        if not real:
            real = _settled_answer(
                wide.real, width, _SLACK, precision, rounding_mode
            )
        if not imag:
            imag = _settled_answer(wide.imag, width, _SLACK, precision, mode)
        width += width - precision
    var answer = BigComplex(real.take(), imag.take())
    return answer.conjugate() if z.imag.sign else answer^


def _is_falling(a: BigDecimal, most: Int) raises BaseError -> Bool:
    """Returns whether `zeta'(a)` is negative.

    Args:
        a: A real argument, not one.
        most: The most digits to lose to a cancellation.

    Returns:
        The answer. `zeta'` has no zero above `-2`, and one between any two
        neighbours of `-2`, `-4`, `-6` and so on.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if not a.sign or a >= BigDecimal(-2):
        return True
    var half = a.multiply(BigDecimal("0.5"))
    if half.is_integer():
        # The derivative at `-2n` has the sign of `(-1)^n`.
        return not half.multiply(BigDecimal("0.5")).is_integer()
    return _slope(a, 1, most).sign


def _large_angle() -> BaseError:
    """Returns the error for an imaginary part whose angle takes too long.

    Returns:
        The error.
    """
    return OverflowError(
        message="The angle of the result is too large to reduce.",
        function="BigComplex.zeta()",
    )


# ===----------------------------------------------------------------------=== #
# Next to the points where no width is enough
# ===----------------------------------------------------------------------=== #


def _beside_the_pole[
    is_real: Bool
](
    a: BigDecimal, b: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> Optional[BigDecimal]:
    """Returns a part of `zeta(a + bi)` close to the pole.

    With `w = d + bi` the distance to one, Euler's constant `g` and another
    constant `c`, which is `0.0728...`:

        zeta(1 + w) = 1/w + g + c w + ...

    `1/w` can be on a rounding boundary, and `w` so small that no width shows
    the next term. Here the terms are added up only as far as the answer needs.

    Parameters:
        is_real: Whether to return the real part.

    Args:
        a: The real part of the argument.
        b: The imaginary part, positive.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The part, or `None` if `a + bi` is not close to one or the terms do not
        settle it.

    Raises:
        OverflowError: If the part is too large or too small to hold.
        BaseError: Propagated from the arithmetic.
    """
    if _size(b) > _CLOSE or a.sign or _size(a) < 0 or _size(a) > 1:
        return None
    var d = a.subtract(BigDecimal(1))
    if _size(d) > _CLOSE:
        return None

    # All of it is multiplied by `d^2 + b^2`. `error` is the power of ten that
    # bounds what is left out, and `size` the one that bounds the sum.
    var near = max(_size(d), _size(b))
    var across = max(_size(d), 2 * near)
    var size = across if is_real else _size(b)
    var error = across + 2 * near if is_real else _size(b) + 3 * near
    if error > size - precision:
        return None

    # The constants need no more digits than the part that is left out allows.
    var digits = a.number_of_digits() + b.number_of_digits()
    var width = precision + 20 + min(precision + digits, -near)
    var d2 = _times(d, d)
    var b2 = _times(b, b)
    var terms: List[BigDecimal]
    comptime if is_real:
        var constant = -_digamma_in_binary(BigDecimal(1), width)
        terms = [d.copy(), _times(constant, d2), _times(constant, b2)]
        error = max(error, 2 * near + 1 - width)
    else:
        var c = _times(_slope_at_the_pole(width), b)
        terms = [-b, _times(c, d2), _times(c, b2)]
        error = max(error, _size(b) + 2 * near + 1 - width)
    return _decided_sum(
        terms^,
        d2,
        b2,
        error,
        precision,
        rounding_mode,
        "BigComplex.zeta()",
    )


def _slope_at_the_pole(width: Int) raises BaseError -> BigDecimal:
    """Returns the derivative of `zeta(z) - 1/(z - 1)` at one.

    Args:
        width: The significant digits.

    Returns:
        The value, `0.0728...`, off by about a unit.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    # At `1 + hi` the imaginary part is `-1/h` and `h` times the value.
    var place = -(width // 2) - 2
    var wide = _from_binary(
        BigDecimal(1),
        _power_of_ten(place),
        width - 2 * place + 4,
        8 * width + 100,
        False,
        True,
    )
    var rest = wide.imag.add(_power_of_ten(-place))
    return _times(rest, BigDecimal(1), -place)


def _beside_minus_a_half(
    a: BigDecimal, b: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> Optional[BigDecimal]:
    """Returns the real part of `zeta(a + bi)` close to zero.

    It is `-1/2 - 0.918... a + 1.003... (b^2 - a^2)` there, so only the side
    of `-1/2` it is on matters.

    Args:
        a: The real part of the argument.
        b: The imaginary part, positive.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The rounded part, or `None` if `a + bi` is not that close to zero or
        the side is not clear.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if _size(a) >= -(precision + 4) or _size(b) >= -(precision + 4) // 2:
        return None
    var above = a.is_zero() or a.sign
    # The size of `a` over that of `b^2`, halved so that it fits in an `Int`.
    var apart = max(_size(a), -(1 << 62)) // 2 - _size(b)
    if not above and apart < -2:
        above = True
    elif not above and apart <= 2:
        # What is left out is about `b^2` times as large as these two.
        var place = -2 * _size(b)
        var width = 10
        while True:
            if width >= -_size(b) - 2:
                return None
            var zero = BigDecimal()
            var most = 8 * width + 100
            var difference = _leading_sum(
                [
                    _times(_slope(zero, width, most), a, place),
                    _times(
                        -_curve(zero, width, most),
                        _times(b, b, place),
                    ),
                ],
                width,
            )
            if difference.adjusted() > 8 - width:
                above = not difference.sign
                break
            width *= 2
    return _rounded_beside(BigDecimal("-0.5"), precision, rounding_mode, above)


# ===----------------------------------------------------------------------=== #
# Next to the real axis
# ===----------------------------------------------------------------------=== #


def _steepness(a: BigDecimal) raises BaseError -> Int:
    """Returns the `m` with derivatives of `zeta` at `a` below `10^m` times the
    one before.

    That holds for the values next to `a` too, and for a negative `a` with
    `10^_envelope(a)` in place of `zeta(a)`.

    Args:
        a: The real argument, not one.

    Returns:
        The power of ten.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if a.sign:
        # `ln |a|` and a little.
        return 1 if _size(a) <= 2 else 2
    return max(-_from_one(a, 5).adjusted(), 0) + 1


def _from_one(a: BigDecimal, digits: Int) raises BaseError -> BigDecimal:
    """Returns `a - 1`.

    Args:
        a: The value.
        digits: The significant digits, if the difference is not small.

    Returns:
        The difference, exact if `a` is close to one.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if _size(a) == 0 or _size(a) == 1:
        return a.subtract(BigDecimal(1))
    return a.subtract(BigDecimal(1), digits)


def _uses_reflection(a: BigDecimal) raises BaseError -> Bool:
    """Returns whether `a` is below `-1/2`.

    Args:
        a: The real part of the argument.

    Returns:
        The answer.

    Raises:
        BaseError: Propagated from the comparison.
    """
    return a.sign and a < BigDecimal("-0.5")


def _envelope(a: BigDecimal) raises BaseError -> Int:
    """Returns the size of `2 (2 pi)^(a - 1) gamma(1 - a)`, by which `zeta`
    swings to the left of zero.

    Args:
        a: A real argument below `-1/2`.

    Returns:
        A power of ten above it, by not more than a few.

    Raises:
        OverflowError: If it is far too large to hold.
        BaseError: Propagated from the arithmetic.
    """
    var t = BigDecimal(1).subtract(a, 25)
    var log = t.lgamma(25).subtract(
        t.multiply(BigDecimal("1.837877066409345483560659"), 25), 25
    )
    if log > BigDecimal(_LARGEST_EXPONENT):
        raise _out_of_range(False, "BigComplex.zeta()")
    return Int(log.multiply(BigDecimal("0.4342944819032518277"), 25)) + 2


def _on_the_axis(a: BigDecimal, width: Int) raises BaseError -> BigDecimal:
    """Returns `zeta(a)` for a real `a`.

    Args:
        a: The argument, not one, and not extremely small or large.
        width: The significant digits.

    Returns:
        The value, within `_SLACK` units.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if a.is_zero():
        return BigDecimal("-0.5")
    if a.sign and a.multiply(BigDecimal("0.5")).is_integer():
        return BigDecimal()
    return _zeta_in_binary(a, width)


def _slope(a: BigDecimal, width: Int, most: Int) raises BaseError -> BigDecimal:
    """Returns `zeta'(a)`, within `_SLACK` units.

    It is the imaginary part of `zeta(a + hi) / h` for a small enough `h`.

    Args:
        a: A real argument, not one.
        width: The significant digits.
        most: The most digits to lose to a cancellation.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var steep = _steepness(a)
    var short = 0
    while True:
        # What the third derivative adds is below `10^-(width + 2) zeta'(a)`.
        var place = -steep - (width + short) // 2 - 2
        var value = _from_binary(
            a, _power_of_ten(place), width, most + width, False, True
        ).imag.copy()
        value = _times(value, BigDecimal(1), -place)
        if not _uses_reflection(a):
            return value^
        # Next to a zero of `zeta'` the third derivative is not small.
        var needed = _envelope(a) + steep - value.adjusted()
        if needed <= short:
            return value^
        short = 2 * needed


def _curve(a: BigDecimal, width: Int, most: Int) raises BaseError -> BigDecimal:
    """Returns `zeta''(a) / 2`, good to about `width` digits.

    The real part of `zeta(a + hi)` is `zeta(a)` less `h^2` times that.

    Args:
        a: Zero, or a real argument next to a negative even integer.
        width: The significant digits.
        most: The most digits to lose to a cancellation.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var steep = _steepness(a)
    var place = -steep - width // 2 - 4
    var wide = width - 2 * place + 8
    var there = _from_binary(
        a, _power_of_ten(place), wide, most + 2 * wide, True, False
    ).real.copy()
    var difference = _on_the_axis(a, wide).subtract(there, wide)
    return _times(difference, BigDecimal(1), -2 * place)


# ===----------------------------------------------------------------------=== #
# Each part, a few digits wider than asked
# ===----------------------------------------------------------------------=== #


def _wide_zeta(
    a: BigDecimal,
    b: BigDecimal,
    width: Int,
    most: Int,
    want_real: Bool,
    want_imag: Bool,
) raises BaseError -> BigComplex:
    """Returns `zeta(a + bi)` with each part within `_SLACK` units.

    Args:
        a: The real part of the argument.
        b: The imaginary part, positive.
        width: The significant digits of each part.
        most: The most digits to lose to a cancellation.
        want_real: Whether the real part is needed.
        want_imag: Whether the imaginary part is needed.

    Returns:
        The value, with `0` for a part that is not needed.

    Raises:
        OverflowError: If a part is too large or too small to hold, or the sum
            has too many terms.
        BaseError: If a part is too close to zero for `most`.
    """
    var real = BigDecimal()
    var imag = BigDecimal()
    var left_real = want_real
    var left_imag = want_imag
    if _size(b) < 0 and a != BigDecimal(1):
        var steep = _steepness(a)
        # The square of `b` times the steepness, which still fits in an `Int`.
        var tiny = 2 * (_size(b) + steep)
        if tiny < -width - 2:
            var is_left = _uses_reflection(a)
            var envelope = _envelope(a) if is_left else 0
            if want_real:
                real = _on_the_axis(a, width)
                left_real = is_left and (
                    real.is_zero()
                    or tiny + envelope - real.adjusted() >= -width - 2
                )
                if left_real:
                    # Next to a negative even integer the square of `b` counts.
                    var sum = _beside_an_even_integer(
                        a, b, width, most, tiny, envelope
                    )
                    if sum:
                        real = sum.take()
                        left_real = False
            if want_imag:
                # A product is off by up to ten times as many units as a factor.
                var slope = _slope(a, width + 2, most)
                left_imag = (
                    is_left
                    and tiny + envelope + steep - slope.adjusted() >= -width - 2
                )
                imag = _times(slope, b)
        if not left_real and not left_imag:
            return BigComplex(real, imag)
    var rest = _from_binary(a, b, width, most, left_real, left_imag)
    return BigComplex(
        rest.real if left_real else real, rest.imag if left_imag else imag
    )


def _beside_an_even_integer(
    a: BigDecimal,
    b: BigDecimal,
    width: Int,
    most: Int,
    tiny: Int,
    envelope: Int,
) raises BaseError -> Optional[BigDecimal]:
    """Returns `zeta(a) - b^2 zeta''(a) / 2`, the real part of `zeta(a + bi)`
    for a tiny `b` and an `a` next to a negative even integer.

    Args:
        a: The real part of the argument.
        b: The imaginary part, positive.
        width: The significant digits.
        most: The most digits to lose to a cancellation.
        tiny: The size of the square of `b` times the steepness.
        envelope: What `_envelope(a)` returns.

    Returns:
        The value, within `_SLACK` units, or `None` if the next terms matter.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var digits = width + 3
    while digits <= most:
        var first = _on_the_axis(a, digits)
        var second = _times(-_curve(a, digits, most), _times(b, b))
        var top = second.adjusted()
        if not first.is_zero():
            top = max(top, first.adjusted())
        var sum = _leading_sum([first^, second^], digits)
        if sum.is_zero():
            digits *= 2
            continue
        # Of the two, the first can be far below the range.
        var part = max(tiny - sum.adjusted(), -(1 << 61))
        if part + max(tiny, -(1 << 61)) + envelope >= -width - 2:
            return None
        var lost = top - sum.adjusted()
        if digits - lost >= width + 2:
            return sum^
        digits = width + 3 + lost
    return None


def _from_binary(
    a: BigDecimal,
    b: BigDecimal,
    width: Int,
    most: Int,
    want_real: Bool,
    want_imag: Bool,
    less_one: Bool = False,
) raises BaseError -> BigComplex:
    """Returns `zeta(a + bi)`, worked out in the binary layer.

    Args:
        a: The real part of the argument.
        b: The imaginary part, positive.
        width: The significant digits of each part.
        most: The most digits to lose to a cancellation.
        want_real: Whether the real part is needed.
        want_imag: Whether the imaginary part is needed.
        less_one: Whether to take one from the real part. Only for an `a` that
            is not below `-1/2`.

    Returns:
        The value, with `0` for a part that is not needed.

    Raises:
        OverflowError: If a part is too large or too small to hold, or the sum
            has too many terms.
        BaseError: If a part is too close to zero for `most`.
    """
    var target = _bits_for_digits(width)
    var is_left = _uses_reflection(a)
    # The imaginary part is about `b zeta'(a)` for a small `b`.
    var extra = 0
    if want_imag:
        extra = _likely_loss(min(-_size(b), most))
    while True:
        var working = target + extra
        var parts = _on_the_left(a, b, working) if is_left else (
            _less_one(a, b, working)
        )
        if want_real and not is_left and not less_one:
            parts.real = bigfloat_arithmetics.add(
                parts.real, BigFloat.from_int(1, 1), working
            )
            parts.real_top = max(parts.real_top, 0)
        var needed = Int.min
        if want_real:
            needed = max(needed, _lost(parts.real_top, parts.real, working))
        if want_imag:
            needed = max(needed, _lost(parts.imag_top, parts.imag, working))
        if needed <= extra + _ROOM:
            return BigComplex(
                _to_decimal(parts.real, width) if want_real else BigDecimal(),
                _to_decimal(parts.imag, width) if want_imag else BigDecimal(),
            )
        extra = _more_bits(
            needed,
            extra,
            target,
            _bits_for_digits(most),
            "BigComplex.zeta()",
        )


# ===----------------------------------------------------------------------=== #
# To the left of zero
# ===----------------------------------------------------------------------=== #


def _on_the_left(
    a: BigDecimal, b: BigDecimal, working: Int
) raises BaseError -> _Parts:
    """Returns `zeta(a + bi)` by the reflection formula.

    Args:
        a: The real part of the argument, below `-1/2`.
        b: The imaginary part, positive.
        working: The bits to work in.

    Returns:
        The parts.

    Raises:
        OverflowError: If the value is too large to hold, its angle is too
            large to reduce, or the sum has too many terms.
        BaseError: Propagated from the arithmetic.
    """
    if _size(b) > _MOST_PLACES and -a <= BigDecimal(2 * working + 3):
        # The sum for `zeta(1 - z)` would raise too, but later.
        raise _large_angle()
    # The whole part of the angle takes as many bits as `|z|` and a few more.
    # They are lost, so only the logarithm is worked out with them.
    var more = max(max(_size(a), _size(b)), 0) * 10 // 3 + 16
    var wider = working + more
    var x = _to_binary(a, wider)
    var y = _to_binary(b, wider)
    var one = BigFloat.from_int(1, 1)
    # `ln gamma(1 - z)` is the conjugate of this.
    var right = _log_gamma_on_the_right(
        bigfloat_arithmetics.subtract(one, x, wider), y, wider
    )
    var half = BigFloat.power_of_two(-1)
    var rest = _log_of_one_less_q(
        _to_bits(_nearest_integer(a.multiply(BigDecimal("0.5")))[1], wider),
        bigfloat_arithmetics.multiply(y, half, wider),
        wider,
    )
    var log_turn = ln_two_pi_at_width(wider)
    var quarter = bigfloat_arithmetics.multiply(pi(wider), half, wider)
    var less = bigfloat_arithmetics.subtract(x, one, wider)
    var reals: List[BigFloat] = [
        bigfloat_arithmetics.multiply(less, log_turn, wider),
        bigfloat_arithmetics.multiply(quarter, y, wider),
        rest.real.copy(),
        right.real.copy(),
    ]
    var imags: List[BigFloat] = [
        bigfloat_arithmetics.multiply(y, log_turn, wider),
        -bigfloat_arithmetics.multiply(quarter, less, wider),
        rest.imag.copy(),
        -right.imag,
    ]
    var top = max(right.top, rest.top)
    var size = BigFloat.zero(wider)
    var angle = BigFloat.zero(wider)
    for i in range(4):
        top = max(top, max(_leading(reals[i]), _leading(imags[i])))
        size = bigfloat_arithmetics.add(size, reals[i], wider)
        angle = bigfloat_arithmetics.add(angle, imags[i], wider)
    top += 2
    if (
        _leading(size) >= 62
        and compare_absolute(size, BigFloat.from_int(_LARGEST_EXPONENT, 64)) > 0
    ):
        raise _out_of_range(size.sign, "BigComplex.zeta()")
    if top > _MOST_BITS:
        raise _large_angle()
    top = max(top - more, 0)

    # `zeta(1 - z)` is the conjugate of `zeta(1 - a + bi)`.
    var other = _less_one(
        BigDecimal(1).subtract(a, working // 3 + 10), b, working
    )
    var turned = _product(
        _cos_kernel(angle, working),
        _sin_kernel(angle, working),
        bigfloat_arithmetics.add(other.real, one, working),
        -other.imag,
        working,
    )
    var factor = exp_at_width(size, working)
    top += _leading(factor) + 1
    return _Parts(
        bigfloat_arithmetics.multiply(turned[0], factor, working),
        bigfloat_arithmetics.multiply(turned[1], factor, working),
        top,
        top,
    )


def _to_bits(x: BigDecimal, working: Int) raises BaseError -> BigFloat:
    """Returns a value in binary, or zero if it is too small to matter.

    Args:
        x: The value.
        working: The bits to keep. Everything else is far above
            `10^-working`.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the conversion.
    """
    if _size(x) < -working:
        return BigFloat.zero(working)
    return _to_binary(x, working)


# ===----------------------------------------------------------------------=== #
# To the right of -1/2
# ===----------------------------------------------------------------------=== #


def _less_one(
    a: BigDecimal, b: BigDecimal, working: Int
) raises BaseError -> _Parts:
    """Returns `zeta(a + bi) - 1`.

    Args:
        a: The real part of the argument, not below `-1/2`.
        b: The imaginary part, positive.
        working: The bits to work in.

    Returns:
        The parts.

    Raises:
        OverflowError: If the value is too small to hold, its angle is too
            large to reduce, or the sum has too many terms.
        BaseError: Propagated from the arithmetic.
    """
    if a > BigDecimal(8_000_000_000_000_000_000):
        raise _out_of_range(True, "BigComplex.zeta()")
    var x = _to_float64(a)
    if x > Float64(2 * working + 4):
        # The next term is below `(2/3)^a` times `1/2^z`.
        var wider = working + 8 + max(_size(a), max(_size(b), 0)) * 10 // 3
        if wider > _MOST_BITS:
            raise _large_angle()
        var log = ln2(wider)
        var power = -bigfloat_arithmetics.multiply(
            _to_binary(a, wider), log, wider
        )
        if (
            compare_absolute(power, BigFloat.from_int(_LARGEST_EXPONENT, 64))
            > 0
        ):
            raise _out_of_range(True, "BigComplex.zeta()")
        var size = exp_at_width(power, working)
        var angle = bigfloat_arithmetics.multiply(
            _to_binary(b, wider), log, wider
        )
        var turn = _cosine_and_sine(angle, working)
        var top = _leading(size) + 1
        return _Parts(
            bigfloat_arithmetics.multiply(size, turn[0], working),
            -bigfloat_arithmetics.multiply(size, turn[1], working),
            top,
            top,
        )

    if _size(b) > _MOST_PLACES:
        raise _large_angle()

    # The formula needs `2 pi` times the count to be well above `|z|`, and more
    # terms spare it Bernoulli numbers.
    var count = Int.max
    if _size(b) <= 9:
        count = working // 4 + 4 + Int(_to_float64(b)) // 2
    var is_plain = False
    if x >= 2:
        # `sum of k^(-a)` past the count is below `2^-working` of `1/2^a`.
        var enough = Float64(working + 8) / (x - 1)
        if enough < 40 and 2 * Int(2.0**enough) + 4 < count:
            count = 2 * Int(2.0**enough) + 4
            is_plain = True
    if count > _MOST_TERMS:
        raise OverflowError(
            message=(
                "The imaginary part is too large: the sum would have too many"
                " terms."
            ),
            function="BigComplex.zeta()",
        )
    # `a` is not above `2 * working` here. The sum of the powers can be as large
    # as the count to the power of 3/2.
    var above = max(Int(x), 0)
    var scale = working + above + 3 * Int(bit_width(UInt(count))) + 8
    if not is_plain:
        scale += max(_size(b), 0) * 10 // 3
    var powers = _sum_of_powers(a, b, count, scale)
    ref total = powers[0]
    ref last = powers[1]
    if is_plain:
        return _Parts(
            _to_float(total.real, scale, working),
            _to_float(total.imag, scale, working),
            -above,
            -above,
        )
    _add_corrections(total, last, a, b, count, scale)

    # `N^(1 - z) / (z - 1)`, which is large next to the pole.
    var d = _to_binary(_from_one(a, scale // 3 + 10), scale)
    var y = _to_binary(b, scale)
    var norm = bigfloat_arithmetics.add(
        bigfloat_arithmetics.multiply(d, d, scale),
        bigfloat_arithmetics.multiply(y, y, scale),
        scale,
    )
    var tail = _product(
        _to_float(last.real * BigInt(count), scale, scale),
        _to_float(last.imag * BigInt(count), scale, scale),
        d,
        -y,
        scale,
    )
    var top = max(-above, -max(_leading(d), _leading(y)) + 1)
    return _Parts(
        bigfloat_arithmetics.add(
            _to_float(total.real, scale, scale),
            bigfloat_arithmetics.divide(tail[0], norm, scale),
            working,
        ),
        bigfloat_arithmetics.add(
            _to_float(total.imag, scale, scale),
            bigfloat_arithmetics.divide(tail[1], norm, scale),
            working,
        ),
        top,
        top,
    )


def _cosine_and_sine(
    angle: BigFloat, working: Int
) raises BaseError -> Tuple[BigFloat, BigFloat]:
    """Returns the cosine and the sine of an angle that can be extremely small.

    Args:
        angle: The angle, not negative.
        working: The bits to work in.

    Returns:
        The two values.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if _leading(angle) < -working:
        return (BigFloat.from_int(1, 1), angle.copy())
    return (_cos_kernel(angle, working), _sin_kernel(angle, working))


def _to_float64(x: BigDecimal) raises BaseError -> Float64:
    """Returns a value as a `Float64`.

    Args:
        x: The value, below `10^300`.

    Returns:
        The nearest `Float64`, or zero for a very small value.

    Raises:
        BaseError: Propagated from the conversion.
    """
    return 0.0 if _size(x) < -100 else Float64(x)


def _sum_of_powers(
    a: BigDecimal, b: BigDecimal, count: Int, scale: Int
) raises BaseError -> Tuple[_Scaled, _Scaled]:
    """Returns the sum of `k^(-z)` for `z = a + bi`, from two up to `count`,
    with half of the last term.

    Args:
        a: The real part of the exponent, not below `-1/2`.
        b: The imaginary part, positive.
        count: The largest `k`, at least four.
        scale: The bits of the fixed point.

    Returns:
        The sum and the last term. Each term is off by about a unit for each
        prime factor of its `k`, times its square root for a negative `a`.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    A prime takes a logarithm, an exponential, a sine and a cosine. A composite
    is the product of two powers that are there already, neither of which is
    past half of the count.
    """
    var smallest = List[Int32](length=count + 1, fill=0)
    for k in range(2, count + 1):
        if smallest[k] == 0:
            for multiple in range(k, count + 1, k):
                if smallest[multiple] == 0:
                    smallest[multiple] = Int32(k)

    # The angle is about `b ln k`, and the exponent about `a ln k`.
    var wider = scale + 16 + max(max(_size(a), _size(b)), 0) * 10 // 3
    var x = _to_bits(a, wider)
    var y = _to_binary(b, wider)
    var kept = count // 2
    var reals = List[BigInt](capacity=kept + 1)
    var imags = List[BigInt](capacity=kept + 1)
    reals.append(BigInt.zero())
    imags.append(BigInt.zero())
    reals.append(BigInt.one() << scale)
    imags.append(BigInt.zero())
    var real_total = BigInt.zero()
    var imag_total = BigInt.zero()
    var real = BigInt.zero()
    var imag = BigInt.zero()
    for k in range(2, count + 1):
        var p = Int(smallest[k])
        if p < k:
            ref c = reals[p]
            ref d = imags[p]
            ref e = reals[k // p]
            ref f = imags[k // p]
            real = (c * e - d * f) >> scale
            imag = (c * f + d * e) >> scale
        else:
            var log = ln_at_width(BigFloat.from_int(k, 64), wider)
            var size = BigFloat.from_int(1, 1)
            if not x.is_zero():
                size = exp_at_width(
                    -bigfloat_arithmetics.multiply(x, log, wider), wider
                )
            var turn = _cosine_and_sine(
                bigfloat_arithmetics.multiply(y, log, wider), wider
            )
            real = _signed_fixed(
                bigfloat_arithmetics.multiply(size, turn[0], wider),
                scale,
            )
            imag = -_signed_fixed(
                bigfloat_arithmetics.multiply(size, turn[1], wider),
                scale,
            )
        if k < count:
            real_total += real
            imag_total += imag
        if k <= kept:
            reals.append(real.copy())
            imags.append(imag.copy())
    real_total += real >> 1
    imag_total += imag >> 1
    return (
        _Scaled(real_total^, imag_total^, scale),
        _Scaled(real^, imag^, scale),
    )


def _add_corrections(
    mut total: _Scaled,
    last: _Scaled,
    a: BigDecimal,
    b: BigDecimal,
    count: Int,
    scale: Int,
) raises BaseError:
    """Adds the terms of the Euler-Maclaurin formula with Bernoulli numbers.

    With `N` for the count they are

        B(2j) / (2j)! z (z + 1) ... (z + 2j - 2) N^(1 - z - 2j)

    What is left out after one is below the next one times about `|z|`.

    Args:
        total: The sum to add to, with `scale` places.
        last: `N^(-z)`, with `scale` places.
        a: The real part of `z`.
        b: The imaginary part, positive.
        count: The `N`.
        scale: The bits of the fixed point.

    Raises:
        BaseError: Propagated from the arithmetic, or if the terms start to grow
            before they are small enough.
    """
    var wide = scale + max(max(_size(a), _size(b)), 0) * 10 // 3 + 4
    var x = _signed_fixed(_to_bits(a, wide), scale)
    var y = _signed_fixed(_to_bits(b, wide), scale)
    var unit = BigInt.one() << scale
    var square = BigInt(count) * BigInt(count)
    var bits = scale + 32

    # `z N^(-z - 1) / 2!`, which `B(2)` multiplies, and so on. The Bernoulli
    # numbers grow as fast as these shrink, so they are kept as significands
    # and an exponent, with the bits that the next term still needs.
    var step = last.times(_Scaled(x.copy(), y.copy(), scale))
    _divide(step, BigInt(2 * count), 32)
    step.cut_to(bits)
    var table = bernoulli_table(scale // 8 + 8)
    var previous = Int.max
    var j = 1
    while True:
        if j > table[].count():
            table = bernoulli_table(j + j // 2)
        var numerator = table[].numerator[j - 1].copy()
        var numerator_places = 0
        _cut_to(numerator, numerator_places, bits)
        var shift = step.places + numerator_places - scale
        ref denominator = table[].denominator[j - 1]
        var real = _shifted(step.real * numerator, shift).truncate_divide(
            denominator
        )
        var imag = _shifted(step.imag * numerator, shift).truncate_divide(
            denominator
        )
        # A shift rounds down, so a small negative term stops at -1.
        var length = max(real.bit_length(), imag.bit_length())
        if length <= 1:
            break
        if length - 2 > previous:
            raise RuntimeError(
                "BigComplex.zeta() has too few terms for this width"
            )
        previous = min(previous, length)
        if j % 2 == 1:
            total.real += real
            total.imag += imag
        else:
            total.real -= real
            total.imag -= imag
        bits = min(bits, length + 48)
        # Two more factors of the rising product and of the factorial.
        for more in range(2 * j - 1, 2 * j + 1):
            var factor = _Scaled(x + unit * BigInt(more), y.copy(), scale)
            factor.cut_to(bits + 32)
            step = step.times(factor)
            step.cut_to(bits + 32)
        _divide(step, square * BigInt((2 * j + 1) * (2 * j + 2)), 0)
        j += 1


def _divide(mut x: _Scaled, divisor: BigInt, places: Int) raises BaseError:
    """Divides a complex number by an integer.

    Args:
        x: The number.
        divisor: The integer, positive.
        places: How many more places to keep.

    Raises:
        BaseError: Propagated from the division.
    """
    x.real = (x.real << places).truncate_divide(divisor)
    x.imag = (x.imag << places).truncate_divide(divisor)
    x.places += places
