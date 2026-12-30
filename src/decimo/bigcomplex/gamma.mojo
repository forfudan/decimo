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

"""Implements the gamma function of a `BigComplex` and its logarithm.

`ln gamma(z)` comes from Stirling's series, as in `bigfloat.gamma`, where the
formulas are. `z` is first moved to the right by whole steps, and a `z` with a
negative real part goes through the reflection formula. `gamma(z)` is the
exponential of that. All of it is worked out in binary, on pairs of
`BigFloat`s.

Each part of an answer is correctly rounded on its own, by working it out wider
until the rounding is decided. No reasonable width does that when `z` is
extremely close to the real axis or to an integer, because a part is then
extremely small or extremely close to a short number. Those are answered from
the first terms of the Taylor series there.

Everything here is for an imaginary part above zero. Below the axis the answer
is the conjugate.
"""

from std.bit import bit_width
from std.math import atan2, log2, pi as PI64, sqrt as sqrt64

from decimo.bigcomplex.bigcomplex import (
    BigComplex,
    _boundary_within,
    _power_of_ten,
    _rounded,
)
from decimo.bigcomplex.exponential import (
    _START,
    _check_precision,
    _mirrored,
    _signed_zero,
    _undecided,
    _widest,
)
from decimo.bigdecimal.arithmetics import checked_scale, true_divide_general
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigdecimal.constants import pi as decimal_pi
from decimo.bigdecimal.exponential import _bits_for_digits, _settled_answer
from decimo.bigdecimal.special import (
    _GAMMA_LARGEST_ARGUMENT,
    GAMMA_SLACK,
    _digamma_in_binary,
    _distance_to_a_pole,
    _gamma_in_binary,
    _lgamma_in_binary,
    product_range,
)
import decimo.bigfloat.arithmetics as bigfloat_arithmetics
from decimo.bigfloat.bernoulli import bernoulli_table, terms_of_the_series
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.constants import ln2, ln_two_pi_at_width, pi
from decimo.bigfloat.exponential import (
    exp_at_width,
    expm1_at_width,
    ln_at_width,
)
from decimo.bigfloat.gamma import _cut_to, _shift_target
from decimo.bigfloat.rounding import tightened
from decimo.bigfloat.trigonometric import (
    _arctan2_at_width,
    _cos_kernel,
    _sin_kernel,
)
from decimo.bigint.bigint import BigInt
from decimo.errors import OverflowError, ValueError
from decimo.rounding_mode import RoundingMode


comptime _ROOM = 40
"""Bits a cancellation may cost before a part is worked out again wider.

`_bits_for_digits()` carries ninety-six more bits than the digits need. The
steps of the kernels cost fewer than thirty of them.
"""

comptime _MOST_BITS = 100_000_000
"""Bits before the point `ln gamma(z)` may have when `gamma(z)` is wanted.

Its imaginary part is an angle, and reducing it to one turn takes that many
bits of `π`. The real part is far out of range for almost every such `z`.
"""

comptime _CLOSE = -3
"""The power of ten below which a distance is close enough for the Taylor
series."""


comptime _LEAST = -2_000_000_000_000_000_000
"""A power of ten that stands in for a smaller one in an error bound, so that
four times it fits in an `Int`."""

comptime _FLOOR = -2_200_000_000_000_000_000
"""The power of ten below which `_times()` returns a stand-in. The smallest one
a `BigDecimal` can hold is about `-2.3E+18`."""

comptime _LARGEST_INTEGER = 130_000_000_000_000_000
"""An integer whose factorial a `BigDecimal` can still hold."""


# ===----------------------------------------------------------------------=== #
# The functions
# ===----------------------------------------------------------------------=== #


def gamma(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises -> BigComplex:
    """Returns the gamma function, each part correctly rounded.

    For a real `z` the imaginary part is a zero, with the sign that makes
    `gamma(z.conjugate())` the conjugate of `gamma(z)`.

    Args:
        z: The argument.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The value.

    Raises:
        ValueError: If `z` is zero or a negative integer, or the precision is
            not positive.
        OverflowError: If a part is too large or too small to hold.
        Error: If the rounding of a part could not be decided.
    """
    _check_precision(precision, "BigComplex.gamma()")
    _check_domain(z, "BigComplex.gamma()")
    if z.imag.is_zero():
        var value = z.real.gamma(precision, rounding_mode)
        var falling = value.sign != _digamma_is_negative(z.real)
        return BigComplex(value, _signed_zero(z.imag.sign != falling))

    var b = abs(z.imag)
    var mode = _mirrored(rounding_mode) if z.imag.sign else rounding_mode
    var real = _gamma_beside_an_integer[True](
        z.real, b, precision, rounding_mode
    )
    var imag = _gamma_beside_an_integer[False](z.real, b, precision, mode)
    var width = precision + _START
    var widest = _widest(z, precision)
    while not (Bool(real) and Bool(imag)):
        if width > widest:
            raise _undecided("BigComplex.gamma()")
        var wide = _wide_gamma(z.real, b, width, 4 * widest, not real, not imag)
        if not real:
            real = _settled_answer(
                wide.real, width, GAMMA_SLACK, precision, rounding_mode
            )
        if not imag:
            imag = _settled_answer(
                wide.imag, width, GAMMA_SLACK, precision, mode
            )
        width += width - precision
    var answer = BigComplex(real.take(), imag.take())
    return answer.conjugate() if z.imag.sign else answer^


def lgamma(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises -> BigComplex:
    """Returns the logarithm of the gamma function, each part correctly
    rounded.

    It is real for a positive `z` and continuous everywhere but on the negative
    real axis. There the sign of the zero imaginary part picks the side. The
    real part is `ln(|gamma(z)|)`. The imaginary part is an angle of
    `gamma(z)`, but not always the one from `-π` to `π`.

    Args:
        z: The argument.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The logarithm.

    Raises:
        ValueError: If `z` is zero or a negative integer, or the precision is
            not positive.
        OverflowError: If a part is too large or too small to hold.
        Error: If the rounding of a part could not be decided.
    """
    _check_precision(precision, "BigComplex.lgamma()")
    _check_domain(z, "BigComplex.lgamma()")
    var mode = _mirrored(rounding_mode) if z.imag.sign else rounding_mode
    if z.imag.is_zero():
        var real = z.real.lgamma(precision, rounding_mode)
        if not z.real.sign:
            return BigComplex(
                real,
                _signed_zero(z.imag.sign != _digamma_is_negative(z.real)),
            )
        var turns = BigComplex(real, _half_turns(z.real, precision, mode))
        return turns.conjugate() if z.imag.sign else turns^

    var b = abs(z.imag)
    var real = _lgamma_beside_a_zero(z.real, b, precision, rounding_mode)
    var imag = _lgamma_angle_beside_zero(z.real, b, precision, mode)
    var width = precision + _START
    var widest = _widest(z, precision)
    while not (Bool(real) and Bool(imag)):
        if width > widest:
            raise _undecided("BigComplex.lgamma()")
        var wide = _wide_lgamma(
            z.real, b, width, 4 * widest, not real, not imag
        )
        if not real:
            real = _settled_answer(
                wide.real, width, GAMMA_SLACK, precision, rounding_mode
            )
        if not imag:
            imag = _settled_answer(
                wide.imag, width, GAMMA_SLACK, precision, mode
            )
        width += width - precision
    var answer = BigComplex(real.take(), imag.take())
    return answer.conjugate() if z.imag.sign else answer^


def _check_domain(z: BigComplex, function: String) raises:
    """Raises at the poles of the gamma function.

    Args:
        z: The argument.
        function: The caller, for the message.

    Raises:
        ValueError: If `z` is zero or a negative integer.
    """
    if (
        z.imag.is_zero()
        and (z.real.is_zero() or z.real.sign)
        and z.real.is_integer()
    ):
        raise ValueError(
            message="Not defined for zero or for a negative integer.",
            function=function,
        )


def _digamma_is_negative(a: BigDecimal) raises -> Bool:
    """Returns whether `gamma(x)` falls in magnitude as `x` grows past `a`.

    Args:
        a: A real argument, not a pole.

    Returns:
        Whether `psi(a)` is negative.

    Raises:
        Error: Propagated from the digamma function.
    """
    if not a.sign and a >= BigDecimal(2):
        return False
    return a.digamma(1).sign


def _half_turns(
    a: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises -> BigDecimal:
    """Returns `floor(a) π`, correctly rounded.

    That is the imaginary part of `ln gamma` just above the negative real axis:
    it changes by `-π` at each pole.

    Args:
        a: A negative argument, not an integer.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The product.

    Raises:
        Error: If the rounding could not be decided.
    """
    var count = a.to_integral_value(RoundingMode.ROUND_FLOOR)
    var width = precision + _START
    var widest = 4 * (precision + a.number_of_digits()) + 4096
    while width <= widest:
        var settled = _settled_answer(
            count.multiply(decimal_pi(width + 1), width),
            width,
            GAMMA_SLACK,
            precision,
            rounding_mode,
        )
        if settled:
            return settled.take()
        width += width - precision
    raise _undecided("BigComplex.lgamma()")


# ===----------------------------------------------------------------------=== #
# Sizes
# ===----------------------------------------------------------------------=== #


def _size(x: BigDecimal) -> Int:
    """Returns the `n` with `10^(n - 1) <= |x| < 10^n`.

    Args:
        x: The value.

    Returns:
        The power of ten, or a very small number for zero.
    """
    if x.is_zero():
        return -(1 << 62)
    return x.adjusted() + 1


def _gap(x: BigDecimal, y: BigDecimal) -> Int:
    """Returns a power of ten that `|x / y|` is below.

    Args:
        x: One value.
        y: The other, not zero.

    Returns:
        The power, never below `_LEAST // 2`.
    """
    return max(_size(x) - y.adjusted(), _LEAST // 2)


def _room_around(a: BigDecimal) raises -> BigDecimal:
    """Returns how far from `a` the gamma function changes its behaviour.

    Args:
        a: A real part.

    Returns:
        The distance to the nearest pole, or one if that is less. Zero at a
        pole.

    Raises:
        Error: Propagated from the arithmetic.
    """
    if not a.is_zero() and not a.sign:
        return a.copy() if a.adjusted() < 0 else BigDecimal.one()
    return abs(_distance_to_a_pole(a)[1])


def _size_of_slope(a: BigDecimal, room: BigDecimal) -> Int:
    """Returns the `m` with `|psi(a)| + 2/room + 2` below `10^m`.

    Args:
        a: The real argument.
        room: The distance `_room_around()` gives, not zero.

    Returns:
        The power of ten.
    """
    # `ln |a|` is below `3 * size`, and three digits hold twice that.
    var digits = String(6 * max(_size(a), 1)).byte_length()
    return max(-room.adjusted(), digits) + 1


# ===----------------------------------------------------------------------=== #
# Each part, a few digits wider than asked
# ===----------------------------------------------------------------------=== #


def _wide_gamma(
    a: BigDecimal,
    b: BigDecimal,
    width: Int,
    most: Int,
    want_real: Bool,
    want_imag: Bool,
) raises -> BigComplex:
    """Returns `gamma(a + bi)` with each part within `GAMMA_SLACK` units.

    Close to the real axis the parts are `gamma(a)` and `b gamma'(a)`, and the
    next terms are `b^2` times as much. Elsewhere they are `e^x cos(y)` and
    `e^x sin(y)` for `x + yi = ln gamma(a + bi)`. An error in `y` counts for
    more when the sine or the cosine is small, which shows only afterwards. The
    logarithm is then taken again with as many more bits.

    Args:
        a: The real part of the argument.
        b: The imaginary part, positive.
        width: The significant digits of each part.
        most: The most digits to lose to a small sine or cosine.
        want_real: Whether the real part is needed.
        want_imag: Whether the imaginary part is needed.

    Returns:
        The value, with `0` for a part that is not needed.

    Raises:
        OverflowError: If a part is too large or too small to hold.
        Error: If a part is too close to zero for `most`.
    """
    var room = _room_around(a)
    if not room.is_zero():
        # `gamma''(a)` and `gamma'''(a)` are below `2 M^2` and `6 M^3` times
        # `gamma(a)`, for `M = |psi(a)| + 2/room + 2`.
        var steep = _size_of_slope(a, room)
        var tiny = 2 * (_gap(b, room) + room.adjusted() + 1 + steep)
        if tiny < -width - 2:
            if a.compare_absolute(BigDecimal(_GAMMA_LARGEST_ARGUMENT)) > 0:
                raise _out_of_range(a.sign)
            var slope = _digamma_in_binary(a, width + 3)
            # `gamma'(a)` has a zero between any two poles, and the next term
            # does not vanish there.
            if tiny + steep - slope.adjusted() < -width - 2:
                var value = _gamma_in_binary(a, width + 3)
                return BigComplex(
                    value,
                    value.multiply(slope, width + 3).multiply(b, width + 3),
                )

    var target = _bits_for_digits(width)
    var extra = 0
    while True:
        var log = _log_gamma(a, b, target + extra)
        # Past `2^64` the exponential is out of range for sure.
        if _leading(log.real) >= 64 and _leading(log.real) > log.top - target:
            raise _out_of_range(log.real.sign)
        if log.top > _MOST_BITS:
            raise OverflowError(
                message="The angle of the result is too large to reduce.",
                function="BigComplex.gamma()",
            )
        var needed = log.top
        var cosine = BigFloat.zero(1)
        var sine = BigFloat.zero(1)
        if log.top <= extra + _ROOM:
            if want_real:
                cosine = _cos_kernel(log.imag, target)
                needed = max(needed, _lost(log.top, cosine, target + extra))
            if want_imag:
                sine = _sin_kernel(log.imag, target)
                needed = max(needed, _lost(log.top, sine, target + extra))
        if needed > extra + _ROOM:
            extra = _more_bits(
                needed, extra, target, _bits_for_digits(most) + log.top
            )
            continue
        var size = exp_at_width(log.real, target)
        return BigComplex(
            _to_decimal(
                bigfloat_arithmetics.multiply(size, cosine, target), width
            ),
            _to_decimal(
                bigfloat_arithmetics.multiply(size, sine, target), width
            ),
        )


def _wide_lgamma(
    a: BigDecimal,
    b: BigDecimal,
    width: Int,
    most: Int,
    want_real: Bool,
    want_imag: Bool,
) raises -> BigComplex:
    """Returns `ln gamma(a + bi)` with each part within `GAMMA_SLACK` units.

    Close to the real axis the real part is `ln |gamma(a)|`. The imaginary
    part is `b psi(a)` for a positive `a`, and `floor(a) π` for a negative one.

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
        OverflowError: If a part is too large or too small to hold.
        Error: If a part is too close to zero for `most`.
    """
    var real = BigDecimal()
    var imag = BigDecimal()
    var left_real = want_real
    var left_imag = want_imag
    var room = _room_around(a)
    if not room.is_zero():
        # What is left out is below `b^2 psi'(a)`, and below `b^3 |psi''(a)|`.
        # `psi'(a)` and `psi''(a)` are below `4 / room^2` and `4 / room^3`.
        var tiny = 2 * _gap(b, room) + 1
        if want_real and tiny < -width and not _is_one_or_two(a):
            real = _lgamma_in_binary(a, width)
            left_real = tiny - real.adjusted() >= -width - 1
        if want_imag and a.sign:
            if _size(b) + _size_of_slope(a, room) < -width - 2:
                var count = a.to_integral_value(RoundingMode.ROUND_FLOOR)
                imag = count.multiply(decimal_pi(width + 1), width)
                left_imag = False
        elif want_imag:
            # For a large `a` both shrink with it.
            tiny = 2 * _gap(b, a) + 1
            var third = -a.adjusted() if a.adjusted() < 0 else 0
            if tiny < -width:
                var slope = _digamma_in_binary(a, width + 3)
                if tiny + third - slope.adjusted() < -width - 1:
                    imag = slope.multiply(b, width + 3)
                    left_imag = False
        if not left_real and not left_imag:
            return BigComplex(real, imag)

    var target = _bits_for_digits(width)
    var extra = 0
    while True:
        var log = _log_gamma(a, b, target + extra)
        var needed = Int.min
        if left_real:
            needed = max(needed, _lost(log.top, log.real, target + extra))
        if left_imag:
            needed = max(needed, _lost(log.top, log.imag, target + extra))
        if needed > extra + _ROOM:
            extra = _more_bits(needed, extra, target, _bits_for_digits(most))
            continue
        if left_real:
            real = _to_decimal(log.real, width)
        if left_imag:
            imag = _to_decimal(log.imag, width)
        return BigComplex(real, imag)


def _is_one_or_two(a: BigDecimal) raises -> Bool:
    """Returns whether `ln gamma(a)` is zero.

    Args:
        a: The argument.

    Returns:
        Whether it is one or two.

    Raises:
        Error: Propagated from the comparison.
    """
    return a == BigDecimal.one() or a == BigDecimal(2)


def _lost(top: Int, x: BigFloat, working: Int) -> Int:
    """Returns how many bits a sum lost to cancellation.

    Args:
        top: The leading bit of the largest number added up.
        x: The sum, or a sine or cosine of it.
        working: The bits it was worked out in, which is the answer for zero.

    Returns:
        The number of bits.
    """
    return working if x.is_zero() else top - _leading(x)


def _more_bits(needed: Int, extra: Int, target: Int, most: Int) raises -> Int:
    """Returns how many extra bits to try next.

    Args:
        needed: The bits the last attempt lost.
        extra: The extra bits it had.
        target: The bits the answer is wanted to.
        most: The most extra bits to use.

    Returns:
        The number of bits.

    Raises:
        Error: If more than `most` bits are lost.
    """
    if needed > most:
        raise Error(
            "BigComplex.gamma(): a part is too close to zero for its digits to"
            " be found"
        )
    # When everything was lost, the count is only a lower bound.
    return needed + target if needed + 64 >= extra + target else needed


def _out_of_range(is_small: Bool) -> Error:
    """Returns the error for a result out of range.

    Args:
        is_small: Whether it is too small rather than too large.

    Returns:
        The error.
    """
    return OverflowError(
        message=(
            "The result is too small to represent." if is_small else (
                "The result is too large to represent."
            )
        ),
        function="BigComplex.gamma()",
    )


def _to_decimal(x: BigFloat, digits: Int) raises -> BigDecimal:
    """Returns a binary value rounded to `digits` decimal digits.

    Args:
        x: The value.
        digits: The significant digits.

    Returns:
        The decimal value.

    Raises:
        Error: Propagated from the conversion.
    """
    if x.is_zero():
        return BigDecimal()
    return x.to_bigdecimal_rounded(digits, RoundingMode.ROUND_HALF_EVEN)


# ===----------------------------------------------------------------------=== #
# The logarithm in binary
# ===----------------------------------------------------------------------=== #


struct _Log(Movable):
    """A complex logarithm in binary, and how well it is known."""

    var real: BigFloat
    """The real part."""
    var imag: BigFloat
    """The imaginary part."""
    var top: Int
    """The leading bit of the largest number that was added up. Either part is
    off by a small multiple of `2^(top - working)`."""

    def __init__(out self, var real: BigFloat, var imag: BigFloat, top: Int):
        """Creates the value.

        Args:
            real: The real part.
            imag: The imaginary part.
            top: The leading bit of the largest number added up.
        """
        self.real = real^
        self.imag = imag^
        self.top = top


def _leading(x: BigFloat) -> Int:
    """Returns where the leading bit of `x` is.

    Args:
        x: A finite value.

    Returns:
        The position, or the smallest `Int` for zero.
    """
    if x.is_zero():
        return Int.min
    return x.exponent + x.precision - 1


def _log_gamma(a: BigDecimal, b: BigDecimal, working: Int) raises -> _Log:
    """Returns `ln gamma(a + bi)`, worked out in `working` bits.

    For a negative `a` it uses the reflection formula. With `b` positive and
    `q = e^(2 pi i z)`, which is then below one in size,

        ln gamma(z) = ln(2 pi) - pi i / 2 + pi i z - ln(1 - q) - ln gamma(1 - z)

    on the branch that is continuous above the real axis.

    Args:
        a: The real part of the argument.
        b: The imaginary part, positive.
        working: The bits to work in.

    Returns:
        The logarithm.

    Raises:
        Error: Propagated from the arithmetic.
    """
    var y = BigFloat.from_bigdecimal(b, working)
    if not a.sign or a.is_zero():
        return _log_gamma_on_the_right(
            BigFloat.from_bigdecimal(a, working), y, working
        )
    var x = BigFloat.from_bigdecimal(a, working)
    var right = _log_gamma_on_the_right(
        bigfloat_arithmetics.subtract(BigFloat.from_int(1, 1), x, working),
        y,
        working,
    )
    var rest = _log_of_one_less_q(
        BigFloat.from_bigdecimal(_distance_to_a_pole(a)[1], working), y, working
    )
    var turn = pi(working)
    var across = bigfloat_arithmetics.multiply(turn, x, working)
    var up = bigfloat_arithmetics.multiply(turn, y, working)

    var real = bigfloat_arithmetics.subtract(
        ln_two_pi_at_width(working), up, working
    )
    real = bigfloat_arithmetics.subtract(real, rest.real, working)
    real = bigfloat_arithmetics.subtract(real, right.real, working)
    # `ln gamma(1 - z)` is the conjugate of `ln gamma(1 - a + bi)`.
    var imag = bigfloat_arithmetics.subtract(
        across,
        bigfloat_arithmetics.multiply(turn, BigFloat.power_of_two(-1), working),
        working,
    )
    imag = bigfloat_arithmetics.subtract(imag, rest.imag, working)
    imag = bigfloat_arithmetics.add(imag, right.imag, working)
    var top = max(right.top, rest.top, _leading(across), _leading(up))
    return _Log(real^, imag^, top + 2)


def _log_of_one_less_q(f: BigFloat, b: BigFloat, working: Int) raises -> _Log:
    """Returns `ln(1 - e^(2 pi i (f + bi)))`.

    With `E = e^(-2 pi b)` and `s` and `c` the sine and the cosine of `pi f`,
    the argument is `(1 - E) + 2 E s^2 - 2 E s c i`. Nothing cancels in it.

    Args:
        f: The distance of the real part from the nearest integer.
        b: The imaginary part, positive.
        working: The bits to work in.

    Returns:
        The logarithm.

    Raises:
        Error: Propagated from the arithmetic.
    """
    if max(_leading(f), _leading(b)) < -working:
        # `1 - q` is `-2 pi i (f + bi)` there, or `2 pi (b - fi)`.
        var log = _log(b, -f, working)
        var real = bigfloat_arithmetics.add(
            log.real, ln_two_pi_at_width(working), working
        )
        return _Log(real^, log.imag.copy(), log.top + 2)
    if _leading(b) >= Int(bit_width(UInt(working))):
        # `q` is below the last place.
        return _Log(BigFloat.zero(working), BigFloat.zero(working), 0)
    var turn = pi(working)
    var exponent = -bigfloat_arithmetics.multiply(
        bigfloat_arithmetics.multiply(turn, _nudged(b, 0, working), working),
        BigFloat.from_int(2, 2),
        working,
    )
    var less = expm1_at_width(exponent, working)
    var twice = bigfloat_arithmetics.add(less, BigFloat.from_int(1, 1), working)
    twice = bigfloat_arithmetics.multiply(
        twice, BigFloat.from_int(2, 2), working
    )
    var angle = bigfloat_arithmetics.multiply(
        turn, _nudged(f, 0, working), working
    )
    var sine = _sin_kernel(angle, working)
    var cosine = _cos_kernel(angle, working)
    twice = bigfloat_arithmetics.multiply(twice, sine, working)
    var real = bigfloat_arithmetics.subtract(
        bigfloat_arithmetics.multiply(twice, sine, working), less, working
    )
    var imag = -bigfloat_arithmetics.multiply(twice, cosine, working)
    return _log(real, imag, working)


def _log(x: BigFloat, y: BigFloat, working: Int) raises -> _Log:
    """Returns the principal logarithm of `x + yi`.

    Args:
        x: The real part.
        y: The imaginary part. One of the two is not zero.
        working: The bits to work in.

    Returns:
        The logarithm.

    Raises:
        Error: Propagated from the arithmetic.
    """
    var place = max(_leading(x), _leading(y))
    var first = _nudged(x, place, working)
    var second = _nudged(y, place, working)
    var squares = bigfloat_arithmetics.add(
        bigfloat_arithmetics.multiply(first, first, working),
        bigfloat_arithmetics.multiply(second, second, working),
        working,
    )
    var real = ln_at_width(squares, working)
    if not real.is_zero():
        real = bigfloat_arithmetics.multiply(
            real, BigFloat.power_of_two(-1), working
        )
    if place != 0:
        real = bigfloat_arithmetics.add(
            real,
            bigfloat_arithmetics.multiply(
                ln2(working), BigFloat.from_int(place, 64), working
            ),
            working,
        )
    var imag: BigFloat
    if second.is_zero():
        imag = pi(working) if first.sign else BigFloat.zero(working)
    elif first.is_zero():
        imag = bigfloat_arithmetics.multiply(
            pi(working), BigFloat.power_of_two(-1), working
        )
        if second.sign:
            imag = -imag
    else:
        imag = _arctan2_at_width(second, first, working)
    var top = max(_leading(real), 2)
    return _Log(real^, imag^, top)


def _nudged(x: BigFloat, place: Int, working: Int) raises -> BigFloat:
    """Returns `x / 2^place`, or something as good that is not extremely small.

    Args:
        x: A part of a number.
        place: The leading bit of its larger part.
        working: The bits the number is wanted to.

    Returns:
        The quotient. One too small to change the logarithm of the number is
        made larger, so that its square and its reciprocal can be held.

    Raises:
        Error: Propagated from the construction.
    """
    if x.is_zero():
        return x.copy()
    # The difference of two leading bits always fits, unlike that of a leading
    # bit and an exponent.
    if _leading(x) < place - 4 * working:
        var least = BigFloat.power_of_two(-4 * working)
        return -least if x.sign else least^
    return BigFloat(
        significand=x.significand.copy(),
        exponent=x.exponent - place,
        precision=x.precision,
        sign=x.sign,
    )


def _log_gamma_on_the_right(
    a: BigFloat, b: BigFloat, working: Int
) raises -> _Log:
    """Returns `ln gamma(a + bi)` for an `a` that is not negative.

    `gamma(z)` is `gamma(z + r) / (z (z + 1) ... (z + r - 1))`. The angle of
    that product is known up to whole turns, and the angles of the factors add
    up to the one that is wanted. `Float64` is good enough to count the turns.

    Args:
        a: The real part of the argument.
        b: The imaginary part, positive.
        working: The bits to work in.

    Returns:
        The logarithm.

    Raises:
        Error: Propagated from the arithmetic.
    """
    var steps = _steps_to_the_right(a, b, working)
    if steps == 0:
        return _stirling(a, b, working)
    var moved = bigfloat_arithmetics.add(
        a, BigFloat.from_int(steps, 64), working
    )
    var far = _stirling(moved, b, working)

    var product = _rising_product(a, b, steps, working)
    var taken = _log(product[0], product[1], working)
    var x = _to_float64(a)
    var y = _to_float64(b)
    var angle: Float64 = PI64 / 2
    if not a.is_zero():
        # Two tiny parts may both be zero as a `Float64`.
        angle = _log(a, b, 64).imag.to_float64()
    for k in range(1, steps):
        angle += atan2(y, x + Float64(k))
    var turns = Int(round((angle - taken.imag.to_float64()) / (2 * PI64)))
    var imag = bigfloat_arithmetics.subtract(far.imag, taken.imag, working)
    if turns != 0:
        imag = bigfloat_arithmetics.subtract(
            imag,
            bigfloat_arithmetics.multiply(
                pi(working), BigFloat.from_int(2 * turns, 64), working
            ),
            working,
        )
    var real = bigfloat_arithmetics.subtract(far.real, taken.real, working)
    # The angle of the product is not above that of the far end.
    return _Log(real^, imag^, max(far.top, taken.top) + 1)


def _to_float64(x: BigFloat) raises -> Float64:
    """Returns a value below `2^62` as a `Float64`.

    Args:
        x: The value, not negative.

    Returns:
        The nearest `Float64`, or zero for a very small value.

    Raises:
        Error: Propagated from the conversion.
    """
    if _leading(x) < -200:
        return 0.0
    return x.to_float64()


# ===----------------------------------------------------------------------=== #
# Stirling's series
# ===----------------------------------------------------------------------=== #


def _steps_to_the_right(a: BigFloat, b: BigFloat, working: Int) raises -> Int:
    """Returns how many whole steps bring `a + bi` to where the series is used.

    What the series leaves out after `n - 1` terms is at most the size of the
    next term times `sec(t/2)^(2n)`, for `t` the angle of `z`. So it does as
    well as for a real argument of `|z| cos(t/2)`, the root of
    `|z| (|z| + a) / 2`.

    Args:
        a: The real part, not negative.
        b: The imaginary part, positive.
        working: The bits the series will work in.

    Returns:
        The steps: zero, or one more than a multiple of eight.

    Raises:
        Error: Propagated from the conversions.
    """
    if max(_leading(a), _leading(b)) >= 60:
        return 0
    var x = _to_float64(a)
    var y = _to_float64(b)
    var target = Float64(_shift_target(working))
    var low = 0
    var high = Int(target) + 1
    while low < high:
        var middle = (low + high) // 2
        var there = x + Float64(middle)
        var size = sqrt64(there * there + y * y)
        if size * (size + there) >= 2 * target * target:
            high = middle
        else:
            low = middle + 1
    if low == 0:
        return 0
    return (low + 6) // 8 * 8 + 1


def _stirling(a: BigFloat, b: BigFloat, working: Int) raises -> _Log:
    """Returns `ln gamma(a + bi)` by Stirling's series.

    Args:
        a: The real part, not negative.
        b: The imaginary part, positive, with `a + bi` far enough out for the
            series.
        working: The bits to work in.

    Returns:
        The logarithm.

    Raises:
        Error: Propagated from the arithmetic.
    """
    var half = BigFloat.power_of_two(-1)
    var log = _log(a, b, working)
    var less = bigfloat_arithmetics.subtract(a, half, working)
    var parts: List[BigFloat] = [
        bigfloat_arithmetics.multiply(less, log.real, working),
        -bigfloat_arithmetics.multiply(b, log.imag, working),
        -a,
        bigfloat_arithmetics.multiply(
            ln_two_pi_at_width(working), half, working
        ),
        bigfloat_arithmetics.multiply(less, log.imag, working),
        bigfloat_arithmetics.multiply(b, log.real, working),
        -b,
    ]
    var top = 1
    for part in parts:
        top = max(top, _leading(part))
    var real = parts[0].copy()
    for i in range(1, 4):
        real = bigfloat_arithmetics.add(real, parts[i], working)
    var imag = parts[4].copy()
    for i in range(5, 7):
        imag = bigfloat_arithmetics.add(imag, parts[i], working)
    var series = _stirling_sum(a, b, working)
    if not series.real.is_zero():
        real = bigfloat_arithmetics.add(
            real, series.to_float(series.real, working), working
        )
    if not series.imag.is_zero():
        imag = bigfloat_arithmetics.add(
            imag, series.to_float(series.imag, working), working
        )
    return _Log(real^, imag^, top + 2)


def _stirling_sum(a: BigFloat, b: BigFloat, scale: Int) raises -> _Scaled:
    """Returns the sum of `B(2k) / (2k (2k - 1) z^(2k - 1))` for `z = a + bi`.

    As in `_stirling_sum()` of `bigfloat.gamma`, the powers of `1/z` are kept
    as significands and an exponent, cut to the bits their term still needs.

    Args:
        a: The real part, not negative.
        b: The imaginary part, positive.
        scale: The bits of the fixed point.

    Returns:
        The sum, off by a few units of `2^-scale` for each term.

    Raises:
        Error: Propagated from the arithmetic.
    """
    var total = _Scaled(BigInt.zero(), BigInt.zero(), scale)
    var place = max(_leading(a), _leading(b))
    if place > scale:
        # The first term is `1/(12 z)`, below one unit.
        return total^
    var bits = scale + Int(bit_width(UInt(scale))) + 8

    # `1/z` is `(a - bi) / |z|^2`.
    var held = bits - place
    var point = _Scaled(_fixed(a, held), _fixed(b, held), held)
    var norm = point.real * point.real + point.imag * point.imag
    var power = _Scaled(
        (point.real << (2 * bits)).truncate_divide(norm),
        -((point.imag << (2 * bits)).truncate_divide(norm)),
        2 * bits - held,
    )
    power.cut_to(bits)
    var square = power.squared()
    square.cut_to(bits)

    var x = _to_float64(_scaled_down(a, place))
    var y = _to_float64(_scaled_down(b, place))
    var size = sqrt64(x * x + y * y)
    var log2_z = Float64(place) + 0.5 * log2(size * (size + x) / 2)
    var count = terms_of_the_series(log2_z, scale)
    var table = bernoulli_table(count)
    for k in range(1, count + 1):
        var numerator = table[].numerator[k - 1].copy()
        var numerator_places = 0
        _cut_to(numerator, numerator_places, bits)
        var shift = power.places + numerator_places - scale
        var divisor = table[].denominator[k - 1] * BigInt(2 * k * (2 * k - 1))
        var real = _shifted(power.real * numerator, shift).truncate_divide(
            divisor
        )
        var imag = _shifted(power.imag * numerator, shift).truncate_divide(
            divisor
        )
        # A later term is smaller, so it needs fewer bits.
        var length = max(real.bit_length(), imag.bit_length())
        bits = min(bits, length + Int(bit_width(UInt(scale))) + 8)
        if k % 2 == 1:
            total.real += real
            total.imag += imag
        else:
            total.real -= real
            total.imag -= imag
        square.cut_to(bits)
        power = power.times(square)
        power.cut_to(bits)
    return total^


def _scaled_down(x: BigFloat, place: Int) raises -> BigFloat:
    """Returns `x / 2^place`.

    Args:
        x: The value, with its leading bit not above `place`.
        place: The power of two.

    Returns:
        The quotient, or zero when it is very small.

    Raises:
        Error: Propagated from the construction.
    """
    if x.is_zero() or _leading(x) < place - 200:
        return BigFloat.zero(1)
    return BigFloat(
        significand=x.significand.copy(),
        exponent=x.exponent - place,
        precision=x.precision,
        sign=x.sign,
    )


# ===----------------------------------------------------------------------=== #
# Moving the argument to the right
# ===----------------------------------------------------------------------=== #


struct _Scaled(Movable):
    """A complex number held as two integers over one power of two."""

    var real: BigInt
    """The real part times `2^places`."""
    var imag: BigInt
    """The imaginary part times `2^places`."""
    var places: Int
    """The power of two both parts are divided by."""

    def __init__(out self, var real: BigInt, var imag: BigInt, places: Int):
        """Creates the number.

        Args:
            real: The real part times `2^places`.
            imag: The imaginary part times `2^places`.
            places: The power of two.
        """
        self.real = real^
        self.imag = imag^
        self.places = places

    def times(self, other: Self) -> Self:
        """Returns the exact product.

        Args:
            other: The other factor.

        Returns:
            The product.
        """
        var both = self.real * other.real
        var neither = self.imag * other.imag
        var cross = (self.real + self.imag) * (other.real + other.imag)
        cross -= both
        cross -= neither
        both -= neither
        return Self(both^, cross^, self.places + other.places)

    def squared(self) -> Self:
        """Returns the exact square.

        Returns:
            The square.
        """
        var cross = self.real * self.imag
        return Self(
            (self.real + self.imag) * (self.real - self.imag),
            cross << 1,
            2 * self.places,
        )

    def cut_to(mut self, bits: Int):
        """Drops the low bits both parts can do without.

        Args:
            bits: How many bits of the larger part to keep.
        """
        var extra = max(self.real.bit_length(), self.imag.bit_length()) - bits
        if extra > 0:
            self.real >>= extra
            self.imag >>= extra
            self.places -= extra

    def to_float(self, part: BigInt, working: Int) raises -> BigFloat:
        """Returns one of the parts as a `BigFloat`.

        Args:
            part: The part.
            working: The bits to keep.

        Returns:
            The value.

        Raises:
            Error: Propagated from the construction.
        """
        if part.is_zero():
            return BigFloat.zero(working)
        return BigFloat.from_rounded_parts(
            abs(part), -self.places, working, part.sign
        )


def _shifted(value: BigInt, places: Int) -> BigInt:
    """Returns `value / 2^places`, rounded.

    Args:
        value: The integer.
        places: The power of two, which may be negative.

    Returns:
        The integer.
    """
    if places >= 0:
        return value >> places
    return value << -places


def _fixed(x: BigFloat, places: Int) -> BigInt:
    """Returns the whole part of `x * 2^places`.

    Args:
        x: The value, not negative.
        places: The power of two.

    Returns:
        The integer.
    """
    if x.is_zero() or _leading(x) < -places:
        return BigInt.zero()
    return _shifted(x.significand, -(x.exponent + places))


def _rising_product(
    a: BigFloat, b: BigFloat, steps: Int, working: Int
) raises -> Tuple[BigFloat, BigFloat]:
    """Returns `z (z + 1) ... (z + steps - 1)` for `z = a + bi`.

    The factors after the first are taken eight at a time, as in
    `_rising_product()` of `bigfloat.gamma`.

    Args:
        a: The real part, not negative.
        b: The imaginary part, positive.
        steps: The count of factors, one more than a multiple of eight.
        working: The bits to work in.

    Returns:
        The real and the imaginary part. Each is off by about one unit for each
        factor at most, relative to the size of the product.

    Raises:
        Error: Propagated from the arithmetic.
    """
    if steps == 1:
        return (a.copy(), b.copy())
    # Fewer places that hold `z` exactly keep the blocks short.
    var x = tightened(a)
    var y = tightened(b)
    var places = 0
    if not x.is_zero():
        places = max(places, min(-x.exponent, working))
    if not y.is_zero():
        places = max(places, min(-y.exponent, working))
    var point = _Scaled(_fixed(x, places), _fixed(y, places), places)
    var square = point.squared()
    if places > working // 2:
        square = _Scaled(square.real >> places, square.imag >> places, places)
    else:
        point = _Scaled(point.real << places, point.imag << places, 2 * places)
    var rest = _blocks_of_eight(point, square, 0, (steps - 1) // 8, working)
    var real = rest.to_float(rest.real, working)
    var imag = rest.to_float(rest.imag, working)
    return (
        bigfloat_arithmetics.subtract(
            bigfloat_arithmetics.multiply(a, real, working),
            bigfloat_arithmetics.multiply(b, imag, working),
            working,
        ),
        bigfloat_arithmetics.add(
            bigfloat_arithmetics.multiply(a, imag, working),
            bigfloat_arithmetics.multiply(b, real, working),
            working,
        ),
    )


def _blocks_of_eight(
    z: _Scaled, square: _Scaled, start: Int, stop: Int, bits: Int
) raises -> _Scaled:
    """Returns the product of some blocks of eight factors.

    With `t = Z (Z + 7)` the block from `Z = z + k` is
    `t (t + 12) (t (t + 16) + 60)`.

    Args:
        z: The argument.
        square: Its square, over the same power of two.
        start: The first block. Block `n` starts at the factor `z + 8n + 1`.
        stop: One past the last block, above `start`.
        bits: How many bits of a product to keep.

    Returns:
        The product.

    Raises:
        Error: Propagated from the arithmetic.
    """
    if stop - start > 1:
        var middle = start + (stop - start) // 2
        var product = _blocks_of_eight(z, square, start, middle, bits).times(
            _blocks_of_eight(z, square, middle, stop, bits)
        )
        product.cut_to(bits)
        return product^

    var k = 8 * start + 1
    var places = z.places
    var slope = BigInt(2 * k + 7)
    var t = _Scaled(
        square.real + z.real * slope + (BigInt(k * (k + 7)) << places),
        square.imag + z.imag * slope,
        places,
    )
    var first = t.squared()
    var wide_real = t.real << (places + 2)
    var wide_imag = t.imag << (places + 2)
    var second = _Scaled(
        first.real + (wide_real << 2) + (BigInt(60) << (2 * places)),
        first.imag + (wide_imag << 2),
        2 * places,
    )
    first.real += wide_real * BigInt(3)
    first.imag += wide_imag * BigInt(3)
    first.cut_to(bits)
    second.cut_to(bits)
    var product = first.times(second)
    product.cut_to(bits)
    return product^


# ===----------------------------------------------------------------------=== #
# Next to an integer
# ===----------------------------------------------------------------------=== #


def _gamma_beside_an_integer[
    is_real: Bool
](
    a: BigDecimal, b: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises -> Optional[BigDecimal]:
    """Returns a part of `gamma(a + bi)` close to an integer.

    With `w = d + bi` the distance to the integer, `psi` and `psi'` at the
    positive integer in question:

        gamma(n + w)  = (n - 1)! (1 + psi w + (psi^2 + psi') w^2 / 2 + ...)
        gamma(-n + w) = (-1)^n / n! (1/w + psi + c w + ...)

    with `c = (psi^2 - psi' + pi^2 / 3) / 2`, and `psi` at `n + 1` in the
    second. The first term of a part can be on a rounding boundary, and `w` can
    be so small that no width shows the next. Here the terms are added up only
    as far as the answer needs.

    The imaginary part next to a positive integer is not on a boundary, since
    `psi` is not rational.

    Parameters:
        is_real: Whether to return the real part.

    Args:
        a: The real part of the argument.
        b: The imaginary part, positive.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The part, or `None` if `a + bi` is not close to an integer or the terms
        do not settle it.

    Raises:
        OverflowError: If the part is too large or too small to hold.
        Error: Propagated from the arithmetic.
    """
    if _size(b) > _CLOSE:
        return None
    if a.compare_absolute(BigDecimal(_LARGEST_INTEGER)) > 0:
        return None
    var parts = _distance_to_a_pole(a)
    ref d = parts[1]
    if _size(d) > _CLOSE:
        return None
    var n = Int(parts[0])
    if n > 0 and not is_real:
        return None

    var digits = a.number_of_digits() + b.number_of_digits()
    var width = 2 * precision + digits + 20
    var near = max(_size(d), _size(b), _LEAST)
    # Where `n!` is not worked out exactly, no part is on a boundary.
    var short = abs(n) <= 2 * precision + digits + 20

    var m = n if n > 0 else 1 - n
    var psi = _digamma_in_binary(BigDecimal(m), width)
    var steep = 5 + 4 * max(psi.adjusted(), 0)
    var factor: BigDecimal
    if short:
        factor = product_range(2, m - 1)
    else:
        factor = _gamma_in_binary(BigDecimal(m), width)

    var terms = List[BigDecimal]()
    var error: Int
    if n > 0:
        if not short:
            return None
        var second = (
            psi.multiply(psi)
            .add(_trigamma(m, width))
            .multiply(BigDecimal("0.5"), width)
            .multiply(factor)
        )
        terms.append(factor.copy())
        terms.append(_times(psi.multiply(factor), d))
        terms.append(_times(second, _times(d, d)))
        terms.append(_times(second, _times(b, b)).copy_negate())
        error = factor.adjusted() + steep + 2 * near + max(_size(d), 2 * near)
        error = max(
            error,
            factor.adjusted() + steep + max(_size(d), 2 * _size(b)) - width,
        )
        return _decided_sum(
            terms^,
            BigDecimal.one(),
            BigDecimal(),
            error,
            precision,
            rounding_mode,
        )

    # Next to a pole everything is worked out for `w / 10^near`, and the answer
    # is that of `w` times `10^near`.
    var x = _times(d, BigDecimal.one(), -near)
    var y = _times(b, BigDecimal.one(), -near)
    var x2 = _times(x, x)
    var y2 = _times(y, y)
    comptime if is_real:
        terms.append(x.copy())
        terms.append(_times(psi, x2, near))
        terms.append(_times(psi, y2, near))
        error = steep + 2 * near + max(_size(d), 2 * near)
        error = max(error, steep + 2 * near - width)
    else:
        terms.append(y.copy_negate())
        error = _size(b) + steep + 3 * near
        if short:
            var third = decimal_pi(width)
            third = third.multiply(third).multiply(BigDecimal(2), width)
            third = third.true_divide(BigDecimal(6), width)
            var c = (
                psi.multiply(psi)
                .add(third)
                .subtract(_trigamma(m, width))
                .multiply(BigDecimal("0.5"), width)
            )
            c = _times(c, y, 2 * near)
            terms.append(_times(c, x2))
            terms.append(_times(c, y2))
            error = max(error, _size(b) + steep + 2 * near - width)
        else:
            error = max(error, _size(b) + steep + 2 * near)
    if not short:
        var top = Int.min // 2
        for term in terms:
            top = max(top, _size(term))
        error = max(error, top + near + 2 - width)
    if n % 2 != 0:
        for i in range(len(terms)):
            terms[i] = terms[i].copy_negate()
    var answer = _decided_sum(
        terms^,
        _times(x2, factor),
        _times(y2, factor),
        error - near,
        precision,
        rounding_mode,
    )
    if not answer:
        return None
    return _moved(answer.take(), -near)


def _trigamma(m: Int, width: Int) raises -> BigDecimal:
    """Returns `psi'(m)`, which is `pi^2 / 6 - 1 - 1/4 - ... - 1/(m - 1)^2`.

    Args:
        m: A positive integer, not a large one.
        width: The significant digits.

    Returns:
        The value, good to about `width` places.

    Raises:
        Error: Propagated from the arithmetic.
    """
    var turn = decimal_pi(width + 6)
    var value = turn.multiply(turn).true_divide(BigDecimal(6), width + 6)
    for k in range(1, m):
        value = value.subtract(
            BigDecimal.one().true_divide(BigDecimal(k * k), width + 6)
        )
    return value^


def _lgamma_beside_a_zero(
    a: BigDecimal, b: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises -> Optional[BigDecimal]:
    """Returns the real part of `ln gamma(a + bi)` close to one or two.

    With `w = d + bi` the distance, the part is

        psi d + psi' (d^2 - b^2) / 2 + ...

    and either term can be the larger one.

    Args:
        a: The real part of the argument.
        b: The imaginary part, positive.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The part, or `None` if `a + bi` is not close to one or two, or the terms
        do not settle it.

    Raises:
        OverflowError: If the part is too small to hold.
        Error: Propagated from the arithmetic.
    """
    if a.sign or a.adjusted() < -1 or a.adjusted() > 0 or _size(b) > _CLOSE:
        return None
    var parts = _distance_to_a_pole(a)
    var n = Int(parts[0])
    ref d = parts[1]
    if (n != 1 and n != 2) or _size(d) > _CLOSE:
        return None
    var width = 2 * precision + a.number_of_digits() + b.number_of_digits() + 20
    var near = max(_size(d), _size(b), _LEAST)
    var psi = _digamma_in_binary(BigDecimal(n), width)
    var half = _trigamma(n, width).multiply(BigDecimal("0.5"))
    var square = _times(b, b)
    if d.is_zero() and square.adjusted() < _FLOOR:
        raise _out_of_range(True)
    var terms: List[BigDecimal] = [
        psi.multiply(d),
        _times(half, _times(d, d)),
        _times(half, square).copy_negate(),
    ]
    var error = 2 * near + max(_size(d), 2 * near) + 1
    error = max(error, max(_size(d), 2 * _size(b)) + 2 - width)
    return _decided_sum(
        terms^,
        BigDecimal.one(),
        BigDecimal(),
        error,
        precision,
        rounding_mode,
    )


def _lgamma_angle_beside_zero(
    a: BigDecimal, b: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises -> Optional[BigDecimal]:
    """Returns the imaginary part of `ln gamma(a + bi)` for a small `a` and a
    much smaller `b`.

    It is `-arctan(b / a) + psi(1) b + ...`, which is close to `-b / a`.

    Args:
        a: The real part of the argument.
        b: The imaginary part, positive.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The part, or `None` if `a + bi` is somewhere else or the terms do not
        settle it.

    Raises:
        OverflowError: If the part is too small to hold.
        Error: Propagated from the arithmetic.
    """
    if a.sign or a.is_zero() or _size(a) > _CLOSE:
        return None
    var ratio = _gap(b, a)
    if ratio > _CLOSE:
        return None
    var width = 2 * precision + a.number_of_digits() + b.number_of_digits() + 20
    # `x` and `y` are `a` and `b` without their powers of ten, and all of it is
    # worked out times `x`.
    var down = b.adjusted() - a.adjusted()
    var x = _times(a, BigDecimal.one(), -a.adjusted())
    var y = _times(b, BigDecimal.one(), -b.adjusted())
    var psi = _digamma_in_binary(BigDecimal.one(), width)
    var quotient = true_divide_general(y, x, width)
    var third = quotient.multiply(quotient).true_divide(BigDecimal(3), width)
    var terms: List[BigDecimal] = [
        y.copy_negate(),
        _times(psi.multiply(y), a),
        _times(_times(third, y), BigDecimal.one(), 2 * down),
    ]
    var error = 2 + max(2 * _size(a), 4 * ratio)
    error = max(error, max(_size(a), 2 * ratio) + 3 - width)
    var answer = _decided_sum(
        terms^, x, BigDecimal(), error, precision, rounding_mode
    )
    if not answer:
        return None
    return _moved(answer.take(), down)


def _decided_sum(
    var terms: List[BigDecimal],
    first: BigDecimal,
    second: BigDecimal,
    error: Int,
    precision: Int,
    rounding_mode: RoundingMode,
) raises -> Optional[BigDecimal]:
    """Returns `(t1 + t2 + ...) / (first + second)`, correctly rounded.

    The terms can be so far apart that their exact sum could not be held. If a
    rounding boundary `B` is too close to tell from a few digits, the side the
    quotient is on is the sign of `t1 + t2 + ... - B first - B second`, which
    needs only the terms that are large enough to matter.

    Args:
        terms: The terms of the numerator.
        first: The first term of the denominator, which is positive.
        second: The second term, not negative.
        error: The power of ten the error of the numerator is below.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The quotient, or `None` if the error is too large to tell.

    Raises:
        OverflowError: If the quotient is too large or too small to hold.
        Error: Propagated from the arithmetic.
    """
    var width = precision + _START
    var sum = _leading_sum(terms, width + 3)
    if sum.is_zero() or error > sum.adjusted() - width:
        return None
    var wide = true_divide_general(sum, first.add(second, width + 3), width + 3)
    var reach = _power_of_ten(wide.adjusted() - width + 2)
    var low = wide.subtract(reach)
    var high = wide.add(reach)
    var boundary = _boundary_within(low, high, precision, rounding_mode)
    if not boundary:
        return _rounded(low, precision, rounding_mode)
    var edge = boundary.take()
    terms.append(_times(edge, first).copy_negate())
    terms.append(_times(edge, second).copy_negate())
    var rest = _leading_sum(terms, 1)
    if rest.is_zero() or rest.adjusted() <= error + 1:
        return None
    var hair = _power_of_ten(edge.adjusted() - width - 5)
    if rest.sign:
        hair = hair.copy_negate()
    return _rounded(edge.add(hair), precision, rounding_mode)


def _times(x: BigDecimal, y: BigDecimal, places: Int = 0) raises -> BigDecimal:
    """Returns `x * y * 10^places`, or a stand-in when that is too small to
    hold.

    The stand-in has the right sign and is far below any product that is not
    replaced.

    Args:
        x: One factor.
        y: The other.
        places: A power of ten.

    Returns:
        The exact product, or the stand-in.

    Raises:
        OverflowError: If the product is too large to hold.
        Error: Propagated from the arithmetic.
    """
    if x.is_zero() or y.is_zero():
        return BigDecimal()
    var product = BigDecimal(
        x.coefficient * y.coefficient,
        x.scale + y.scale - places,
        x.sign != y.sign,
    )
    if product.adjusted() < _FLOOR:
        var stand_in = _power_of_ten(_FLOOR - 1_000_000_000)
        return stand_in.copy_negate() if product.sign else stand_in^
    _ = checked_scale(product.scale, "BigComplex.gamma()")
    return product^


def _moved(x: BigDecimal, places: Int) raises -> BigDecimal:
    """Returns `x * 10^places`.

    Args:
        x: The value.
        places: The power of ten.

    Returns:
        The product, exactly.

    Raises:
        OverflowError: If the product is too large or too small to hold.
    """
    return BigDecimal(
        x.coefficient.copy(),
        checked_scale(x.scale - places, "BigComplex.gamma()"),
        x.sign,
    )


def _leading_sum(terms: List[BigDecimal], digits: Int) raises -> BigDecimal:
    """Returns a sum without the terms too small to matter.

    Args:
        terms: A few terms, in any order.
        digits: The significant digits wanted.

    Returns:
        The sum, off by less than one unit of its digit `digits`. Zero only if
        the exact sum is.

    Raises:
        Error: Propagated from the arithmetic.
    """
    var left = List[BigDecimal]()
    for term in terms:
        if not term.is_zero():
            left.append(term.copy())
    var sum = BigDecimal()
    while len(left) > 0:
        var largest = 0
        for i in range(1, len(left)):
            if left[i].adjusted() > left[largest].adjusted():
                largest = i
        var term = left.pop(largest)
        if not sum.is_zero() and term.adjusted() < sum.adjusted() - digits - 2:
            break
        sum = sum.add(term)
    return sum^
