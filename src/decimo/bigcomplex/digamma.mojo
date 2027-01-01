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

"""Implements the digamma function of a `BigComplex`.

`psi(z)`, the derivative of `ln gamma(z)`, comes from the derivative of
Stirling's series, as in `bigfloat.gamma`:

    psi(z) = ln z - 1/(2z) - sum of B(2k) / (2k z^(2k))

`z` is first moved to the right by whole steps, with
`psi(z) = psi(z + r) - 1/z - 1/(z + 1) - ... - 1/(z + r - 1)`, and a `z` with a
negative real part goes through `psi(z) = psi(1 - z) - pi cot(pi z)`.

Each part is correctly rounded on its own, by working it out wider until the
rounding is decided. Two kinds of arguments give a part that is extremely close
to a short number, where no reasonable width does that: those next to a pole,
and those with a large real part and a much smaller imaginary part. They are
answered from the first terms of a series there.

Everything here is for an imaginary part above zero, where that of `psi` is
above zero too. Below the axis the answer is the conjugate.
"""

from std.bit import bit_width

from decimo.bigcomplex.bigcomplex import BigComplex, _power_of_ten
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
    _ROOM,
    _decided_sum,
    _fixed,
    _gap,
    _leading,
    _likely_loss,
    _log,
    _lost,
    _more_bits,
    _nudged,
    _room_around,
    _Scaled,
    _size,
    _steps_to_the_right,
    _stirling_sum,
    _times,
    _to_binary,
    _to_decimal,
    _trigamma,
    _without_exponent,
)
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigdecimal.constants import pi as decimal_pi
from decimo.bigdecimal.exponential import _bits_for_digits, _settled_answer
from decimo.bigdecimal.special import (
    GAMMA_SLACK,
    _check_gamma_domain,
    _digamma_in_binary,
    _distance_to_a_pole,
)
import decimo.bigfloat.arithmetics as bigfloat_arithmetics
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.constants import pi
from decimo.bigfloat.exponential import expm1_at_width
from decimo.bigfloat.rounding import tightened
from decimo.bigfloat.trigonometric import _cos_kernel, _sin_kernel
from decimo.bigint.bigint import BigInt
from decimo.errors import BaseError
from decimo.rounding_mode import RoundingMode


comptime _LEAST_RATIO = -1_200_000_000_000_000_000
"""The power of ten below which the ratio of two parts does not matter.

Its square is then below the reciprocal of any real part, and its fourth power
still above `_FLOOR` of `gamma`.
"""


# ===----------------------------------------------------------------------=== #
# The function
# ===----------------------------------------------------------------------=== #


def digamma(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns the digamma function, each part correctly rounded.

    For a real `z` the imaginary part is a zero with the sign of that of `z`,
    since `psi` rises everywhere on the real axis.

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
        BaseError: If the rounding of a part could not be decided.
    """
    _check_precision(precision, "BigComplex.digamma()")
    if z.imag.is_zero():
        _check_gamma_domain(z.real, "BigComplex.digamma()")
        return BigComplex(
            z.real.digamma(precision, rounding_mode), _signed_zero(z.imag.sign)
        )

    var b = abs(z.imag)
    var mode = _mirrored(rounding_mode) if z.imag.sign else rounding_mode
    var real = _beside_a_pole[True](z.real, b, precision, rounding_mode)
    var imag = _beside_a_pole[False](z.real, b, precision, mode)
    if not imag:
        imag = _angle_far_to_the_right(z.real, b, precision, mode)
    var width = precision + _START
    var widest = _widest(z, precision)
    while not (Bool(real) and Bool(imag)):
        if width > widest:
            raise _undecided("BigComplex.digamma()")
        var wide = _wide_digamma(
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


# ===----------------------------------------------------------------------=== #
# Each part, a few digits wider than asked
# ===----------------------------------------------------------------------=== #


def _wide_digamma(
    a: BigDecimal,
    b: BigDecimal,
    width: Int,
    most: Int,
    want_real: Bool,
    want_imag: Bool,
) raises BaseError -> BigComplex:
    """Returns `psi(a + bi)` with each part within `GAMMA_SLACK` units.

    Close to the real axis the parts are `psi(a)` and `b psi'(a)`.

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
        BaseError: If a part is too close to zero for `most`.
    """
    var real = BigDecimal()
    var imag = BigDecimal()
    var left_real = want_real
    var left_imag = want_imag
    var room = _room_around(a)
    if not room.is_zero():
        # `psi(a + bi)` is a constant less the sum of `1 / (a + k + bi)`. So
        # what is left out of the imaginary part is below `(b / room)^2` times
        # as much, and what is left out of the real part below
        # `(b / room)^2 (1 / room + 3)`.
        var tiny = max(2 * _gap(b, room), -(1 << 62))
        if tiny < -width - 2:
            if want_real:
                real = _digamma_in_binary(a, width)
                var off = tiny + max(-room.adjusted(), 0) + 1
                left_real = off - real.adjusted() >= -width - 1
            if want_imag:
                # A product is off by up to ten times as many units as a factor.
                imag = _times(_slope(a, room, width + 2, most), b)
                left_imag = False
        if not left_real and not left_imag:
            return BigComplex(real, imag)
    var rest = _from_binary(a, b, room, width, most, left_real, left_imag)
    return BigComplex(
        rest.real if left_real else real, rest.imag if left_imag else imag
    )


def _slope(
    a: BigDecimal, room: BigDecimal, width: Int, most: Int
) raises BaseError -> BigDecimal:
    """Returns `psi'(a)`, within `GAMMA_SLACK` units.

    It is the imaginary part of `psi(a + hi) / h` for a small enough `h`.

    Args:
        a: A real argument, not a pole.
        room: The distance `_room_around()` gives, or a smaller one.
        width: The significant digits.
        most: The most digits to lose to a cancellation.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    # `(h / room)^2` is below `10^-(width + 3)`.
    var place = room.adjusted() - width // 2 - 2
    var value = _from_binary(
        a, _power_of_ten(place), room, width, most, False, True
    )
    return _times(value.imag, BigDecimal.one(), -place)


def _from_binary(
    a: BigDecimal,
    b: BigDecimal,
    room: BigDecimal,
    width: Int,
    most: Int,
    want_real: Bool,
    want_imag: Bool,
) raises BaseError -> BigComplex:
    """Returns `psi(a + bi)`, worked out in the binary layer.

    Args:
        a: The real part of the argument.
        b: The imaginary part, positive.
        room: The distance `_room_around()` gives.
        width: The significant digits of each part.
        most: The most digits to lose to a cancellation.
        want_real: Whether the real part is needed.
        want_imag: Whether the imaginary part is needed. If so, `b` is not
            extremely small next to `room`.

    Returns:
        The value, with `0` for a part that is not needed.

    Raises:
        OverflowError: If a part is too large or too small to hold.
        BaseError: If a part is too close to zero for `most`.
    """
    var target = _bits_for_digits(width)
    # The imaginary part is about `b psi'(a)`, with `psi'(a)` at least about
    # `1 / room^2` next to a pole and `1 / a` for a large `a`.
    var extra = 0
    if want_imag and not room.is_zero() and _size(a) <= width:
        var place = max(a.adjusted(), 0)
        if room.adjusted() < 0:
            place = 2 * room.adjusted()
        extra = _likely_loss(min(place - _size(b), 4 * width))
    while True:
        var psi = _digamma_in_bits(a, b, target + extra)
        var needed = Int.min
        if want_real:
            needed = max(needed, _lost(psi.real_top, psi.real, target + extra))
        if want_imag:
            needed = max(needed, _lost(psi.imag_top, psi.imag, target + extra))
        if needed <= extra + _ROOM:
            return BigComplex(
                _to_decimal(psi.real, width) if want_real else BigDecimal(),
                _to_decimal(psi.imag, width) if want_imag else BigDecimal(),
            )
        extra = _more_bits(
            needed,
            extra,
            target,
            _bits_for_digits(most),
            "BigComplex.digamma()",
        )


# ===----------------------------------------------------------------------=== #
# The function in binary
# ===----------------------------------------------------------------------=== #


struct _Parts(Movable):
    """A complex sum in binary, and how well each part is known."""

    var real: BigFloat
    """The real part."""
    var imag: BigFloat
    """The imaginary part."""
    var real_top: Int
    """The leading bit of the largest number added up for the real part. The
    part is off by a small multiple of `2^(real_top - working)`."""
    var imag_top: Int
    """The same for the imaginary part."""

    def __init__(
        out self,
        var real: BigFloat,
        var imag: BigFloat,
        real_top: Int,
        imag_top: Int,
    ):
        """Creates the sum.

        Args:
            real: The real part.
            imag: The imaginary part.
            real_top: The leading bit of the largest number in the real part.
            imag_top: The leading bit of the largest in the imaginary part.
        """
        self.real = real^
        self.imag = imag^
        self.real_top = real_top
        self.imag_top = imag_top

    def add(
        mut self, real: BigFloat, imag: BigFloat, top: Int, working: Int
    ) raises BaseError:
        """Adds a number to the sum.

        Args:
            real: The real part of the number.
            imag: The imaginary part.
            top: The leading bit that the error of either part goes by, or the
                smallest `Int` if each part is good to its own last place.
            working: The bits to work in.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        self.real_top = max(self.real_top, top, _leading(real))
        self.imag_top = max(self.imag_top, top, _leading(imag))
        self.real = bigfloat_arithmetics.add(self.real, real, working)
        self.imag = bigfloat_arithmetics.add(self.imag, imag, working)


def _digamma_in_bits(
    a: BigDecimal, b: BigDecimal, working: Int
) raises BaseError -> _Parts:
    """Returns `psi(a + bi)`, worked out in `working` bits.

    Args:
        a: The real part of the argument.
        b: The imaginary part, positive.
        working: The bits to work in.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var x = _to_binary(a, working)
    var y = _to_binary(b, working)
    if not x.sign or x.is_zero():
        return _digamma_on_the_right(x, y, working)
    var value = _digamma_on_the_right(
        bigfloat_arithmetics.subtract(BigFloat.from_int(1, 1), x, working),
        y,
        working,
    )
    # `psi(1 - z)` is the conjugate of `psi(1 - a + bi)`.
    value.imag = -value.imag
    var turn = _pi_cotangent(
        _to_binary(_distance_to_a_pole(a)[1], working), y, working
    )
    value.add(-turn.real, -turn.imag, Int.min, working)
    value.real_top = max(value.real_top, turn.real_top)
    return value^


def _digamma_on_the_right(
    a: BigFloat, b: BigFloat, working: Int
) raises BaseError -> _Parts:
    """Returns `psi(a + bi)` for an `a` that is not negative.

    Args:
        a: The real part of the argument.
        b: The imaginary part, positive.
        working: The bits to work in.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var steps = _steps_to_the_right(a, b, working)
    var moved = a.copy()
    if steps > 0:
        moved = bigfloat_arithmetics.add(
            a, BigFloat.from_int(steps, 64), working
        )
    var log = _log(moved, b, working)
    var value = _Parts(
        log.real.copy(), log.imag.copy(), log.top, _leading(log.imag)
    )
    if max(_leading(moved), _leading(b)) <= working:
        # For a larger one the rest is below the last place of either part.
        var half = BigFloat.power_of_two(-1)
        var last = _reciprocal(moved, b, working)
        value.add(
            -bigfloat_arithmetics.multiply(last.real, half, working),
            -bigfloat_arithmetics.multiply(last.imag, half, working),
            Int.min,
            working,
        )
        var series = _stirling_sum[derivative=True](moved, b, working)
        value.add(
            -series.to_float(series.real, working),
            -series.to_float(series.imag, working),
            0,
            working,
        )
    if steps > 0:
        var first = _reciprocal(a, b, working)
        value.add(-first.real, -first.imag, Int.min, working)
    if steps > 1:
        var rest = _sum_of_reciprocals(a, b, (steps - 1) // 8, working)
        value.add(-rest.real, -rest.imag, rest.real_top, working)
    return value^


def _reciprocal(
    a: BigFloat, b: BigFloat, working: Int
) raises BaseError -> _Parts:
    """Returns `1 / (a + bi)`, each part good to its own last place.

    Args:
        a: The real part.
        b: The imaginary part. One of the two is not zero, and neither is
            above `2^working`.
        working: The bits to work in.

    Returns:
        The reciprocal.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var place = max(_leading(a), _leading(b))
    var x = _nudged(a, place, working)
    var y = _nudged(b, place, working)
    var norm = bigfloat_arithmetics.add(
        bigfloat_arithmetics.multiply(x, x, working),
        bigfloat_arithmetics.multiply(y, y, working),
        working,
    )
    # The parts themselves stay as small as they are.
    var real = a.copy()
    if not a.is_zero():
        real = bigfloat_arithmetics.divide(
            a.scaleb(-place), norm, working
        ).scaleb(-place)
    var imag = b.copy()
    if not b.is_zero():
        imag = -bigfloat_arithmetics.divide(
            b.scaleb(-place), norm, working
        ).scaleb(-place)
    var real_top = _leading(real)
    var imag_top = _leading(imag)
    return _Parts(real^, imag^, real_top, imag_top)


def _pi_cotangent(
    f: BigFloat, b: BigFloat, working: Int
) raises BaseError -> _Parts:
    """Returns `pi cot(pi (f + bi))`.

    With `E = e^(-2 pi b)`, `q = 1 - E`, and `s` and `c` the sine and the cosine
    of `pi f`, it is

        pi (4 E s c - q (1 + E) i) / (q^2 + 4 E s^2)

    where nothing cancels.

    Args:
        f: The distance of the real part from the nearest integer.
        b: The imaginary part, positive.
        working: The bits to work in.

    Returns:
        The value, each part good to its own last place, but for a real part
        close to zero at `f = 1/2`.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if max(_leading(f), _leading(b)) < -working:
        # What is left out is `(pi w)^2 / 3` times as much.
        return _reciprocal(f, b, working)
    var turn = pi(working)
    if _leading(b) >= Int(bit_width(UInt(working))):
        # `E` is below the last place.
        return _Parts(BigFloat.zero(working), -turn, 0, 2)
    var one = BigFloat.from_int(1, 1)
    var less = expm1_at_width(
        -bigfloat_arithmetics.multiply(
            bigfloat_arithmetics.multiply(
                turn, _nudged(b, 0, working), working
            ),
            BigFloat.from_int(2, 2),
            working,
        ),
        working,
    )
    var power = bigfloat_arithmetics.add(less, one, working)
    var angle = bigfloat_arithmetics.multiply(
        turn, _nudged(f, 0, working), working
    )
    var sine = _sin_kernel(angle, working)
    var cosine = _cos_kernel(angle, working)
    # `4 E s`.
    var side = bigfloat_arithmetics.multiply(power, sine, working).scaleb(2)
    var under = bigfloat_arithmetics.add(
        bigfloat_arithmetics.multiply(less, less, working),
        bigfloat_arithmetics.multiply(side, sine, working),
        working,
    )
    var factor = bigfloat_arithmetics.divide(turn, under, working)
    side = bigfloat_arithmetics.multiply(side, factor, working)
    var imag = bigfloat_arithmetics.multiply(
        bigfloat_arithmetics.multiply(
            less, bigfloat_arithmetics.add(power, one, working), working
        ),
        factor,
        working,
    )
    var real_top = _leading(side)
    var imag_top = _leading(imag)
    return _Parts(
        bigfloat_arithmetics.multiply(side, cosine, working),
        imag^,
        real_top,
        imag_top,
    )


def _sum_of_reciprocals(
    a: BigFloat, b: BigFloat, blocks: Int, working: Int
) raises BaseError -> _Parts:
    """Returns `1/(z + 1) + 1/(z + 2) + ...` for `z = a + bi`, with eight terms
    for each block.

    It is `P'/P` for the product `P` of `z + 1`, `z + 2` and so on. One division
    does for all of the terms.

    Args:
        a: The real part, not negative.
        b: The imaginary part, positive.
        blocks: The count of blocks, positive.
        working: The bits to work in.

    Returns:
        The sum. The error of both parts goes by the larger one.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    # Fewer places that hold `z` exactly keep the blocks short.
    var x = tightened(a)
    var y = tightened(b)
    var places = 0
    if not x.is_zero():
        places = max(places, min(-x.exponent, working))
    if not y.is_zero():
        places = max(places, min(-y.exponent, working))
    var point = _Scaled(_fixed(x, places), _fixed(y, places), places)
    var parts = _blocks_and_derivative(
        point, point.squared(), 0, blocks, working
    )
    ref product = parts[0]
    ref slope = parts[1]
    # The quotient is `P' conj(P) / |P|^2`.
    var above = slope.times(
        _Scaled(product.real.copy(), -product.imag, product.places)
    )
    var norm = BigFloat.from_rounded_parts(
        product.real * product.real + product.imag * product.imag,
        -2 * product.places,
        working,
        False,
    )
    var real = bigfloat_arithmetics.divide(
        above.to_float(above.real, working), norm, working
    )
    var imag = bigfloat_arithmetics.divide(
        above.to_float(above.imag, working), norm, working
    )
    var top = max(_leading(real), _leading(imag))
    return _Parts(real^, imag^, top, top)


def _blocks_and_derivative(
    z: _Scaled, square: _Scaled, start: Int, stop: Int, bits: Int
) raises BaseError -> Tuple[_Scaled, _Scaled]:
    """Returns the product of some blocks of eight factors, and its derivative.

    With `t = Z (Z + 7)` the block from `Z = z + k` is `f g` for
    `f = t (t + 12)` and `g = t (t + 16) + 60`, and its derivative is

        (2Z + 7) ((2t + 12) g + (2t + 16) f)

    Args:
        z: The argument.
        square: Its exact square.
        start: The first block. Block `n` starts at the factor `z + 8n + 1`.
        stop: One past the last block, above `start`.
        bits: How many bits of a product to keep.

    Returns:
        The product and the derivative.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if stop - start > 1:
        var middle = start + (stop - start) // 2
        var left = _blocks_and_derivative(z, square, start, middle, bits)
        var right = _blocks_and_derivative(z, square, middle, stop, bits)
        var product = left[0].times(right[0])
        product.cut_to(bits)
        var slope = _sum(left[1].times(right[0]), left[0].times(right[1]))
        slope.cut_to(bits)
        return (product^, slope^)

    var k = 8 * start + 1
    var t = _with_real(_sum(square, _scaled_by(z, 2 * k + 7)), k * (k + 7))
    t.cut_to(bits)
    var both = t.squared()
    var f = _sum(both, _scaled_by(t, 12))
    var g = _with_real(_sum(both, _scaled_by(t, 16)), 60)
    f.cut_to(bits)
    g.cut_to(bits)
    var twice = _scaled_by(t, 2)
    var slope = _sum(
        _with_real(twice, 12).times(g), _with_real(twice, 16).times(f)
    )
    slope.cut_to(bits)
    slope = slope.times(_with_real(_scaled_by(z, 2), 2 * k + 7))
    slope.cut_to(bits)
    var product = f.times(g)
    product.cut_to(bits)
    return (product^, slope^)


def _sum(x: _Scaled, y: _Scaled) -> _Scaled:
    """Returns the exact sum of two numbers.

    Args:
        x: One number.
        y: The other.

    Returns:
        The sum.
    """
    if x.places < y.places:
        return _sum(y, x)
    var shift = x.places - y.places
    return _Scaled(
        x.real + (y.real << shift), x.imag + (y.imag << shift), x.places
    )


def _scaled_by(x: _Scaled, factor: Int) -> _Scaled:
    """Returns a number times a small integer.

    Args:
        x: The number.
        factor: The integer.

    Returns:
        The exact product.
    """
    var times = BigInt(factor)
    return _Scaled(x.real * times, x.imag * times, x.places)


def _with_real(x: _Scaled, more: Int) -> _Scaled:
    """Returns a number plus a small integer.

    Args:
        x: The number.
        more: The integer.

    Returns:
        The sum, exact unless `x` has no bits left there.
    """
    var added = BigInt(more)
    if x.places >= 0:
        added = added << x.places
    else:
        added = added >> -x.places
    return _Scaled(x.real + added, x.imag.copy(), x.places)


# ===----------------------------------------------------------------------=== #
# Where a part is extremely close to a short number
# ===----------------------------------------------------------------------=== #


def _beside_a_pole[
    is_real: Bool
](
    a: BigDecimal, b: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> Optional[BigDecimal]:
    """Returns a part of `psi(a + bi)` close to a pole.

    With `w = d + bi` the distance to the pole at `-n`, and `psi` and `psi'` at
    `n + 1`:

        psi(-n + w) = -1/w + psi + (pi^2 / 3 - psi') w + ...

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
        The part, or `None` if `a + bi` is not close to a pole or the terms do
        not settle it.

    Raises:
        OverflowError: If the part is too large or too small to hold.
        BaseError: Propagated from the arithmetic.
    """
    if _size(b) > _CLOSE or (not a.sign and _size(a) > _CLOSE):
        return None
    var parts = _distance_to_a_pole(a)
    ref d = parts[1]
    if _size(d) > _CLOSE:
        return None

    # All of it is multiplied by `d^2 + b^2`. `error` is the power of ten that
    # bounds what is left out, and `size` the one that bounds the sum.
    var near = max(_size(d), _size(b))
    var size = max(_size(d), 2 * near) if is_real else _size(b)
    var error = 3 * near + 1
    if not is_real:
        error += _size(b)
    if error > size - precision:
        return None

    # The constants need no more digits than the part that is left out allows.
    var digits = a.number_of_digits() + b.number_of_digits()
    var width = precision + 20 + min(precision + digits, -near)
    var m = BigDecimal.one().subtract(parts[0], width)
    var d2 = _times(d, d)
    var b2 = _times(b, b)
    var terms: List[BigDecimal]
    comptime if is_real:
        var psi = _digamma_in_binary(m, width)
        terms = [d.copy_negate(), _times(psi, d2), _times(psi, b2)]
        error = max(error, 2 * near + 2 + max(psi.adjusted(), 0) - width)
    else:
        var turn = decimal_pi(width)
        var c = (
            turn.multiply(turn)
            .true_divide(BigDecimal(3), width)
            .subtract(_trigamma_of_an_integer(m, width), width)
        )
        c = _times(c, b)
        terms = [b.copy(), _times(c, d2), _times(c, b2)]
        error = max(error, _size(b) + 2 * near + 2 - width)
    return _decided_sum(
        terms^,
        d2,
        b2,
        error,
        precision,
        rounding_mode,
        "BigComplex.digamma()",
    )


def _trigamma_of_an_integer(
    m: BigDecimal, width: Int
) raises BaseError -> BigDecimal:
    """Returns `psi'(m)`.

    Args:
        m: A positive integer.
        width: The significant digits.

    Returns:
        The value, good to about `width` places.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if m <= BigDecimal(100):
        return _trigamma(Int(m), width)
    return _slope(m, BigDecimal.one(), width, 4 * width)


def _angle_far_to_the_right(
    a: BigDecimal, b: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> Optional[BigDecimal]:
    """Returns the imaginary part of `psi(a + bi)` for a large `a` and a much
    smaller `b`.

    It is close to `b / a`, which can be short. With `r = b / a`:

        r (1 + 1/(2a) - r^2/3 + 1/(6a^2) - r^2/(2a) + r^4/5 + ...)

    The second and the third term can cancel. The next three then mostly do not,
    and where they do, the terms may not settle it.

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
        BaseError: Propagated from the arithmetic.
    """
    if a.sign or a.is_zero() or a.adjusted() < 1:
        return None
    var ratio = _gap(b, a)
    if ratio >= 0:
        return None
    var place = a.adjusted()
    # What is left out is below the third power of the larger of `1/a` and
    # `r^2`. The numerator below is thirty times as much, and has up to five
    # digits more from the parts without their exponents.
    var error = 3 * max(-place, 2 * max(ratio, _LEAST_RATIO)) + 7
    if error > -precision:
        return None

    # All of it times `30 a^5 / b`, with the exponents of the parts left out.
    var x = _without_exponent(a)
    var y = _without_exponent(b)
    var apart = max(b.adjusted() - place, _LEAST_RATIO)
    var x2 = x.multiply(x)
    var y2 = y.multiply(y)
    var terms: List[BigDecimal] = [
        x2.multiply(x2).multiply(BigDecimal(30)),
        _times(x2.multiply(x), BigDecimal(15), -place),
        _times(x2.multiply(y2), BigDecimal(-10), 2 * apart),
        _times(x2, BigDecimal(5), -2 * place),
        _times(x.multiply(y2), BigDecimal(-15), 2 * apart - place),
        _times(y2.multiply(y2), BigDecimal(6), 4 * apart),
    ]
    for i in range(len(terms)):
        terms[i] = _times(terms[i], y)
    return _decided_sum(
        terms^,
        x2.multiply(x2).multiply(x).multiply(BigDecimal(30)),
        BigDecimal(),
        error,
        precision,
        rounding_mode,
        "BigComplex.digamma()",
        b.adjusted() - place,
    )
