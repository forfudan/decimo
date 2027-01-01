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

"""Implements the error function of a `BigComplex` and its complement.

Two series do all the work, both with `t = z^2`:

    erf(z)  = 2z / sqrt(pi) (1 - t/3 + t^2/(2! 5) - t^3/(3! 7) + ...)
    erfc(z) = e^(-t) / (z sqrt(pi)) (1 - 1/(2t) + (1 3)/(2t)^2 - ...)

The first holds everywhere, but its terms grow to about `e^|t|` before they
fall. The second needs a real part that is not negative. Its terms fall to about
`e^(-|t|)` and grow after that, so it is used once `|t|` is above `ln 2` times
the bits wanted.

`erf(-z) = -erf(z)`, and the conjugate of `z` gives the conjugate. So everything
here is for a real part that is not negative and an imaginary part above zero.

Each part is correctly rounded on its own, by working it out wider until the
rounding is decided. The real part can be so close to 1, or to 2 for `erfc`,
that no reasonable width does that. Then only the side it is on matters.
"""

from std.bit import bit_width

from decimo.bigcomplex.bigcomplex import BigComplex
from decimo.bigcomplex.exponential import (
    _START,
    _check_precision,
    _mirrored,
    _signed_zero,
    _undecided,
    _widest,
)
from decimo.bigcomplex.gamma import (
    _LARGEST_EXPONENT,
    _MOST_BITS,
    _ROOM,
    _fixed,
    _leading,
    _lost,
    _more_bits,
    _out_of_range,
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
from decimo.bigdecimal.special import _erf_in_binary, _erfc_in_binary
import decimo.bigfloat.arithmetics as bigfloat_arithmetics
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.constants import pi
from decimo.bigfloat.exponential import exp_at_width, sqrt
from decimo.bigfloat.trigonometric import _cos_kernel, _sin_kernel
from decimo.bigint.bigint import BigInt
from decimo.errors import BaseError, OverflowError
from decimo.rounding_mode import RoundingMode


comptime _SLACK = 8
"""Units in the last place a part may be off by at the width it is worked out
to. That covers the bound of the functions of a real number and the term left
out next to an axis."""

comptime _ERFC = 0
"""Asks for `1 - erf(z)` as the real part."""

comptime _ERF = 1
"""Asks for `erf(z)` as the real part."""

comptime _ERFC_ON_THE_LEFT = 2
"""Asks for `1 + erf(z)` as the real part, which is that of `erfc(-z)`."""


# ===----------------------------------------------------------------------=== #
# The functions
# ===----------------------------------------------------------------------=== #


def erf(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns the error function, each part correctly rounded.

    A part that is zero in `z` is a zero of the same sign in the result.

    Args:
        z: The argument.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The value.

    Raises:
        ValueError: If the precision is not positive.
        OverflowError: If a part is too large or too small to hold, or both
            parts of `z` are too large to reduce the angle of `e^(-z^2)`.
        BaseError: If the rounding of a part could not be decided.
    """
    _check_precision(precision, "BigComplex.erf()")
    if z.imag.is_zero():
        var value = _signed_zero(z.real.sign)
        if not z.real.is_zero():
            value = z.real.erf(precision, rounding_mode)
        return BigComplex(value, _signed_zero(z.imag.sign))
    var answer = _rounded_parts(
        z,
        _ERF,
        precision,
        _mirrored(rounding_mode) if z.real.sign else rounding_mode,
        _mirrored(rounding_mode) if z.imag.sign else rounding_mode,
        "BigComplex.erf()",
    )
    answer.real.sign = answer.real.sign != z.real.sign
    answer.imag.sign = answer.imag.sign != z.imag.sign
    return answer^


def erfc(
    z: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns `1 - erf(z)`, each part correctly rounded.

    For a real `z` the imaginary part is a zero with the sign opposite to that
    of `z`, since `erfc` falls everywhere on the real axis.

    Args:
        z: The argument.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The value.

    Raises:
        ValueError: If the precision is not positive.
        OverflowError: If a part is too large or too small to hold, or both
            parts of `z` are too large to reduce the angle of `e^(-z^2)`.
        BaseError: If the rounding of a part could not be decided.
    """
    _check_precision(precision, "BigComplex.erfc()")
    if z.imag.is_zero():
        return BigComplex(
            z.real.erfc(precision, rounding_mode),
            _signed_zero(not z.imag.sign),
        )
    var answer = _rounded_parts(
        z,
        _ERFC_ON_THE_LEFT if z.real.sign else _ERFC,
        precision,
        rounding_mode,
        rounding_mode if z.imag.sign else _mirrored(rounding_mode),
        "BigComplex.erfc()",
    )
    answer.imag.sign = answer.imag.sign == z.imag.sign
    return answer^


def _rounded_parts(
    z: BigComplex,
    kind: Int,
    precision: Int,
    real_mode: RoundingMode,
    imag_mode: RoundingMode,
    function: String,
) raises BaseError -> BigComplex:
    """Returns the parts for `|a| + |b|i`, each correctly rounded.

    Args:
        z: The argument `a + bi`, with `b` not zero.
        kind: Which real part to return.
        precision: The significant digits of each part.
        real_mode: How to round the real part.
        imag_mode: How to round the imaginary part.
        function: The caller, for the message.

    Returns:
        The real part asked for, and the imaginary part of `erf(|a| + |b|i)`.

    Raises:
        OverflowError: If a part is too large or too small to hold, or both
            parts of `z` are too large to reduce the angle of `e^(-z^2)`.
        BaseError: If the rounding of a part could not be decided.
    """
    var a = abs(z.real)
    var b = abs(z.imag)
    var power = _power(a, b, function)
    var widest = _widest(z, precision)
    var real: Optional[BigDecimal]
    if a.is_zero():
        real = BigDecimal() if kind == _ERF else BigDecimal(1)
    else:
        real = _beside_a_whole_number(
            a, b, power, kind, precision, real_mode, 4 * widest, function
        )
    var imag = Optional[BigDecimal](None)
    var width = precision + _START
    while not (Bool(real) and Bool(imag)):
        if width > widest:
            raise _undecided(function)
        if not real:
            real = _settled_answer(
                _wide_real(a, b, kind, width, 4 * widest, function),
                width,
                _SLACK,
                precision,
                real_mode,
            )
        if not imag:
            imag = _settled_answer(
                _wide_imag(a, b, width, 4 * widest, function),
                width,
                _SLACK,
                precision,
                imag_mode,
            )
        width += width - precision
    return BigComplex(real.take(), imag.take())


def _power(
    a: BigDecimal, b: BigDecimal, function: String
) raises BaseError -> BigDecimal:
    """Returns `b^2 - a^2`, the logarithm of the size of `e^(-z^2)`.

    Args:
        a: The real part, not negative.
        b: The imaginary part, positive.
        function: The caller, for the message.

    Returns:
        The value to a few digits, or zero if both parts are below 0.1.

    Raises:
        OverflowError: If `e` to that power is out of range, or the angle of
            `e^(-z^2)` is too large to reduce.
        BaseError: Propagated from the arithmetic.
    """
    var above = _size(b) > _size(a)
    var most = max(_size(a), _size(b))
    if most < 0:
        return BigDecimal()
    var apart = most - min(_size(a), _size(b))
    if most > 10 and apart > 1:
        raise _out_of_range(not above, function)
    var power: BigDecimal
    if apart > 30:
        power = b.multiply(b, 20) if above else -a.multiply(a, 20)
    else:
        var difference = b.subtract(a)
        var sum = b.add(a)
        # The product itself could be too large to hold.
        if _size(difference) + _size(sum) > 22:
            raise _out_of_range(difference.sign, function)
        power = BigDecimal()
        if not difference.is_zero():
            power = difference.multiply(sum, 20)
    if abs(power) > BigDecimal(_LARGEST_EXPONENT):
        raise _out_of_range(power.sign, function)
    if most > _MOST_BITS // 8:
        raise OverflowError(
            message="The angle of the result is too large to reduce.",
            function=function,
        )
    return power^


def _beside_a_whole_number(
    a: BigDecimal,
    b: BigDecimal,
    power: BigDecimal,
    kind: Int,
    precision: Int,
    rounding_mode: RoundingMode,
    most: Int,
    function: String,
) raises BaseError -> Optional[BigDecimal]:
    """Returns the real part if it is too close to 1 or 2 for its digits to
    tell on which side it is.

    Args:
        a: The real part of the argument, positive.
        b: The imaginary part, positive.
        power: What `_power()` returns.
        kind: Which real part to return.
        precision: The significant digits.
        rounding_mode: How to round.
        most: The most digits to lose to a cancellation.
        function: The caller, for the message.

    Returns:
        The rounded part, or `None` if it is not that close.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    # `|erfc(z)|` is not above `e^(b^2 - a^2)`, and for a large `z` close to the
    # diagonal or below it not above that over `|z|` either. In places:
    var spare = max(max(_size(a), _size(b)) - 2, 0) - precision - 4
    var limit = BigDecimal(spare * 2 if spare > 0 else spare * 5 // 2)
    if kind != _ERFC and power < limit:
        var rest = _wide_real(a, b, _ERFC, _START, most, function)
        return _rounded_beside(
            BigDecimal(kind), precision, rounding_mode, not rest.sign
        )
    if kind != _ERF and _size(a) < 0:
        # `erf(z)` has a real part below `1.13 a e^(b^2)`. It is positive for
        # an `a` far below `e^(-b^2)`.
        var growth = power.multiply(BigDecimal("0.4342944819032518277"), 20)
        var grown = _size(a) + Int(growth) + 2
        if grown < -(precision + 3):
            return _rounded_beside(
                BigDecimal(1), precision, rounding_mode, kind == _ERFC
            )
    return None


# ===----------------------------------------------------------------------=== #
# Each part, a few digits wider than asked
# ===----------------------------------------------------------------------=== #


def _square(x: BigDecimal) raises BaseError -> Float64:
    """Returns about `x^2`.

    Args:
        x: The value, below `10^100`.

    Returns:
        The square, or zero for a small value.

    Raises:
        BaseError: Propagated from the conversion.
    """
    if _size(x) < -100:
        return 0.0
    var root = Float64(x)
    return root * root


def _short_square(x: BigDecimal, width: Int) raises BaseError -> BigDecimal:
    """Returns `x^2`, good enough for `e^(x^2)` to `width` digits.

    Args:
        x: The value, below `10^10`.
        width: The significant digits of the exponential.

    Returns:
        The square, or zero if it is too small to matter. It could be out of
        range then.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if 2 * _size(x) < -width - 2:
        return BigDecimal()
    return x.multiply(x, width + 22)


def _is_tiny_beside(x: BigDecimal, other: BigDecimal, width: Int) -> Bool:
    """Returns whether `4 x^2 (other^2 + 1)` is below `10^-(width + 2)`.

    `erf(z)` is then a value on one axis plus a multiple of `x`, to the last
    digit of each part.

    Args:
        x: One part of the argument.
        other: The other.
        width: The significant digits.

    Returns:
        True when it surely is.
    """
    return 2 * (_size(x) + max(_size(other), 0)) + 1 < -width - 2


def _slope(square: BigDecimal, width: Int) raises BaseError -> BigDecimal:
    """Returns `2 / sqrt(pi) e^square`, the derivative of `erf` on an axis.

    Args:
        square: The exponent, not larger than `_LARGEST_EXPONENT`.
        width: The significant digits.

    Returns:
        The value, off by less than a unit.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var bits = _bits_for_digits(width)
    var result = _two_over_root_pi(bits)
    if _size(square) >= -width - 2:
        var wide = bits + max(_size(square), 0) * 4
        result = bigfloat_arithmetics.multiply(
            result, exp_at_width(_to_binary(square, wide), bits), bits
        )
    return _to_decimal(result, width)


def _two_over_root_pi(working: Int) raises BaseError -> BigFloat:
    """Returns `2 / sqrt(pi)`.

    Args:
        working: The bits.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    return sqrt(
        bigfloat_arithmetics.divide(
            BigFloat.from_int(4, 3), pi(working + 2), working + 2
        ),
        working,
    )


def _wide_real(
    a: BigDecimal,
    b: BigDecimal,
    kind: Int,
    width: Int,
    most: Int,
    function: String,
) raises BaseError -> BigDecimal:
    """Returns the real part, within `_SLACK` units.

    Args:
        a: The real part of the argument, positive.
        b: The imaginary part, positive.
        kind: Which real part to return.
        width: The significant digits.
        most: The most digits to lose to a cancellation.
        function: The caller, for the message.

    Returns:
        The value.

    Raises:
        OverflowError: If the part is too large or too small to hold.
        BaseError: If the part is too close to zero for `most`.
    """
    # Next to the imaginary axis it is `a erf'(bi)`.
    var wider = width + 3
    while _is_tiny_beside(a, b, wider):
        var part = _times(_slope(_short_square(b, wider), wider), a)
        if kind == _ERF:
            return part^
        if kind == _ERFC:
            part = -part
        if part.adjusted() > width + 2:
            return part^
        if part.adjusted() >= -width - 3:
            part = part.add(BigDecimal(1))
        else:
            part = BigDecimal(1)
        if part.is_zero():
            wider *= 2
            continue
        if wider + part.adjusted() >= width + 3:
            return part^
        wider = width + 3 - part.adjusted()
    # Next to the real axis it is that of `a`.
    if _is_tiny_beside(b, a, width):
        if kind == _ERF:
            return _erf_in_binary(a, width)
        return _erfc_in_binary(a.copy() if kind == _ERFC else -a, width)
    return _from_binary[True](a, b, kind, width, most, function)


def _wide_imag(
    a: BigDecimal, b: BigDecimal, width: Int, most: Int, function: String
) raises BaseError -> BigDecimal:
    """Returns the imaginary part of `erf(a + bi)`, within `_SLACK` units.

    Args:
        a: The real part of the argument, not negative.
        b: The imaginary part, positive.
        width: The significant digits.
        most: The most digits to lose to a cancellation.
        function: The caller, for the message.

    Returns:
        The value.

    Raises:
        OverflowError: If the part is too large or too small to hold.
        BaseError: If the part is too close to zero for `most`.
    """
    # Next to the real axis it is `b erf'(a)`.
    if _is_tiny_beside(b, a, width):
        return _times(_slope(-_short_square(a, width), width), b)
    # Next to the imaginary axis it is that of `bi`.
    if _is_tiny_beside(a, b, width):
        return _from_binary[False](BigDecimal(), b, _ERF, width, most, function)
    return _from_binary[False](a, b, _ERF, width, most, function)


def _from_binary[
    is_real: Bool
](
    a: BigDecimal,
    b: BigDecimal,
    kind: Int,
    width: Int,
    most: Int,
    function: String,
) raises BaseError -> BigDecimal:
    """Returns one part, worked out in the binary layer.

    Parameters:
        is_real: Whether to return the real part.

    Args:
        a: The real part of the argument, not negative.
        b: The imaginary part, positive.
        kind: Which real part to return.
        width: The significant digits.
        most: The most digits to lose to a cancellation.
        function: The caller, for the message.

    Returns:
        The value.

    Raises:
        OverflowError: If the part is too large or too small to hold.
        BaseError: If the part is too close to zero for `most`.
    """
    var target = _bits_for_digits(width)
    var is_far = max(_size(a), _size(b)) > 9
    # `|z^2|` in bits, and those the power series is likely to lose.
    var reach = 0
    var loss = 0
    if not is_far:
        var real_square = _square(a)
        var imag_square = _square(b)
        reach = Int((real_square + imag_square) * 1.4427)
        var decay = Int((real_square - imag_square) * 1.4427)
        comptime if is_real:
            if kind == _ERF:
                loss = max((_size(b) - _size(a)) * 10 // 3, 0)
            else:
                loss = max(decay, 0)
        else:
            loss = max(decay + max(_size(a) - _size(b), 0) * 10 // 3, 0)
    var extra = 0
    while True:
        var by_power_series = (
            not is_far and reach <= _places(target + extra) + 8
        )
        if by_power_series:
            extra = max(extra, loss + 8)
        var working = target + extra
        var part: BigFloat
        var top: Int
        if by_power_series:
            part, top = _by_power_series[is_real](a, b, working, reach)
            comptime if is_real:
                if kind != _ERF:
                    part = bigfloat_arithmetics.add(
                        BigFloat.from_int(1, 1),
                        -part if kind == _ERFC else part.copy(),
                        working,
                    )
                    top = max(top, 0)
        else:
            part, top = _by_asymptotic_series[is_real](a, b, working)
            comptime if is_real:
                if kind != _ERFC:
                    part = bigfloat_arithmetics.subtract(
                        BigFloat.from_int(kind, 2), part, working
                    )
                    top = max(top, 1)
            else:
                part = -part
        var needed = _lost(top, part, working)
        if needed <= extra + _ROOM:
            return _to_decimal(part, width)
        extra = _more_bits(
            needed, extra, target, _bits_for_digits(most), function
        )


# ===----------------------------------------------------------------------=== #
# The two series
# ===----------------------------------------------------------------------=== #


def _places(working: Int) -> Int:
    """Returns the binary places the asymptotic series is summed in.

    Args:
        working: The bits the result has to be good to.

    Returns:
        A few more, for the truncation of the terms.
    """
    return working + 2 * Int(bit_width(UInt(working))) + 8


def _by_power_series[
    is_real: Bool
](
    a: BigDecimal, b: BigDecimal, working: Int, reach: Int
) raises BaseError -> Tuple[BigFloat, Int]:
    """Returns one part of `erf(a + bi)` by the series around zero.

    Parameters:
        is_real: Whether to return the real part.

    Args:
        a: The real part of the argument, not negative.
        b: The imaginary part, positive.
        working: The bits to work in.
        reach: About `|z^2| / ln 2`.

    Returns:
        The part, and the leading bit its error goes by: the part is off by a
        small multiple of `2^(top - working)`.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    The terms are collected in `m` sums, one for each power of `-z^2` below
    `m`, so that most steps only divide by a small integer. This is Smith's
    method, as in the series for a real argument.
    """
    var x = _to_binary(a, working)
    var y = _to_binary(b, working)
    var top = max(_leading(x), _leading(y))
    # The power of two `|z^2|` is below, twice that of either part and one.
    var size = 2 * top + 3
    var terms = working if size >= 0 else working // -size + 1
    var block = 1
    while block * block < terms and block < 64:
        block += 1
    # An error in a term grows by as much as the terms do.
    var scale = (
        working
        + 2 * Int(bit_width(UInt(working)))
        + 8
        + reach
        + block * max(size, 0)
    )

    var fine = scale + max(top, 0) + 4
    var x_fixed = _fixed(_to_binary(a, fine + max(top, 0) + 4), fine)
    var y_fixed = _fixed(_to_binary(b, fine + max(top, 0) + 4), fine)
    var down = 2 * fine - scale
    var real_powers = List[BigInt](capacity=block + 1)
    var imag_powers = List[BigInt](capacity=block + 1)
    real_powers.append(BigInt.one() << scale)
    imag_powers.append(BigInt.zero())
    real_powers.append((y_fixed - x_fixed) * (y_fixed + x_fixed) >> down)
    imag_powers.append(-(x_fixed * y_fixed) >> (down - 1))
    for i in range(2, block + 1):
        ref real = real_powers[i - 1]
        ref imag = imag_powers[i - 1]
        var next_real = (real * real_powers[1] - imag * imag_powers[1]) >> scale
        var next_imag = (real * imag_powers[1] + imag * real_powers[1]) >> scale
        real_powers.append(next_real^)
        imag_powers.append(next_imag^)

    var real_sums = List[BigInt](capacity=block)
    var imag_sums = List[BigInt](capacity=block)
    for _ in range(block):
        real_sums.append(BigInt.zero())
        imag_sums.append(BigInt.zero())
    var real_term = BigInt.one() << scale
    var imag_term = BigInt.zero()
    var n = 0
    # A shift rounds down, so a small negative term stops at -1.
    while real_term.bit_length() > 1 or imag_term.bit_length() > 1:
        for i in range(block):
            var odd = BigInt(2 * n + 1)
            real_sums[i] += real_term.truncate_divide(odd)
            imag_sums[i] += imag_term.truncate_divide(odd)
            n += 1
            var count = BigInt(n)
            real_term = real_term.truncate_divide(count)
            imag_term = imag_term.truncate_divide(count)
        var next_real = (
            real_term * real_powers[block] - imag_term * imag_powers[block]
        ) >> scale
        imag_term = (
            real_term * imag_powers[block] + imag_term * real_powers[block]
        ) >> scale
        real_term = next_real^
    var real_total = real_sums[0].copy()
    var imag_total = imag_sums[0].copy()
    for i in range(1, block):
        real_total += (
            real_sums[i] * real_powers[i] - imag_sums[i] * imag_powers[i]
        ) >> scale
        imag_total += (
            real_sums[i] * imag_powers[i] + imag_sums[i] * real_powers[i]
        ) >> scale

    var real = _to_float(real_total, scale, working)
    var imag = _to_float(imag_total, scale, working)
    var first: BigFloat
    var second: BigFloat
    comptime if is_real:
        first = bigfloat_arithmetics.multiply(x, real, working)
        second = -bigfloat_arithmetics.multiply(y, imag, working)
    else:
        first = bigfloat_arithmetics.multiply(y, real, working)
        second = bigfloat_arithmetics.multiply(x, imag, working)
    # Each sum is off by a unit of `working` places, too.
    top = max(top, max(_leading(first), _leading(second)))
    return (
        bigfloat_arithmetics.multiply(
            bigfloat_arithmetics.add(first, second, working),
            _two_over_root_pi(working),
            working,
        ),
        top,
    )


def _to_float(
    value: BigInt, places: Int, working: Int
) raises BaseError -> BigFloat:
    """Returns `value / 2^places`.

    Args:
        value: The integer.
        places: The power of two.
        working: The bits to keep.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the construction.
    """
    if value.is_zero():
        return BigFloat.zero(working)
    return BigFloat.from_rounded_parts(abs(value), -places, working, value.sign)


def _by_asymptotic_series[
    is_real: Bool
](a: BigDecimal, b: BigDecimal, working: Int) raises BaseError -> Tuple[
    BigFloat, Int
]:
    """Returns one part of `erfc(a + bi)` by the series for a large argument.

    Parameters:
        is_real: Whether to return the real part.

    Args:
        a: The real part of the argument, not negative.
        b: The imaginary part, positive.
        working: The bits to work in. `|z^2|` is above `ln 2` times
            `_places(working)`.

    Returns:
        The part, and the leading bit its error goes by: the part is off by a
        small multiple of `2^(top - working)`.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    What is left out after a term is below the next one times a small multiple
    of the square root of its number, up to the imaginary axis.
    """
    var above = 2 * (max(_size(a), _size(b)) * 10 // 3 + 2)
    var x = _to_binary(a, working + above)
    var y = _to_binary(b, working + above)
    var power = bigfloat_arithmetics.multiply(
        bigfloat_arithmetics.subtract(y, x, working + above),
        bigfloat_arithmetics.add(y, x, working + above),
        working + above,
    )
    var angle = bigfloat_arithmetics.multiply(x, y, working + above)
    angle = bigfloat_arithmetics.add(angle, angle, working + above)
    var norm = bigfloat_arithmetics.add(
        bigfloat_arithmetics.multiply(x, x, working),
        bigfloat_arithmetics.multiply(y, y, working),
        working,
    )

    # `-1/(2 z^2)` is `(power + angle i) / (2 |z|^4)`.
    var scale = _places(working)
    var under = bigfloat_arithmetics.multiply(norm, norm, working)
    under = bigfloat_arithmetics.add(under, under, working)
    var real_step = _signed_fixed(
        bigfloat_arithmetics.divide(power, under, working), scale
    )
    var imag_step = _signed_fixed(
        bigfloat_arithmetics.divide(angle, under, working), scale
    )
    var real_term = BigInt.one() << scale
    var imag_term = BigInt.zero()
    var real_total = real_term.copy()
    var imag_total = BigInt.zero()
    var odd = 1
    # The terms grow again past the one numbered `|z^2|`, and with them what the
    # shifts rounded off, so the sum has to end before. `|z^2|` is above
    # `ln 2 * scale`, twice of which is above `18/13 * scale`. The terms are
    # below a few units there.
    while (real_term.bit_length() > 1 or imag_term.bit_length() > 1) and (
        odd * 13 <= 18 * scale
    ):
        var factor = BigInt(odd)
        var next_real = (
            (real_term * real_step - imag_term * imag_step) * factor
        ) >> scale
        imag_term = (
            (real_term * imag_step + imag_term * real_step) * factor
        ) >> scale
        real_term = next_real^
        real_total += real_term
        imag_total += imag_term
        odd += 2
    var real_sum = _to_float(real_total, scale, working)
    var imag_sum = _to_float(imag_total, scale, working)

    # Times the conjugate of `z`, with `|z|^2` below it, and `e^(-i angle)`.
    var sum = _product(real_sum, imag_sum, x, -y, working)
    var turned = _product(
        sum[0],
        sum[1],
        _cos_kernel(angle, working),
        -_sin_kernel(angle, working),
        working,
    )
    var size = bigfloat_arithmetics.divide(
        exp_at_width(power, working),
        bigfloat_arithmetics.multiply(
            norm, sqrt(pi(working + 2), working), working
        ),
        working,
    )
    var part = turned[0].copy() if is_real else turned[1].copy()
    # `|z|` times the size, and the rounding of either part goes by that.
    var top = max(_leading(x), _leading(y)) + _leading(size) + 1
    return bigfloat_arithmetics.multiply(part, size, working), top


def _signed_fixed(x: BigFloat, places: Int) -> BigInt:
    """Returns `x * 2^places` cut to an integer.

    Args:
        x: The value.
        places: The power of two.

    Returns:
        The integer.
    """
    if x.is_zero() or _leading(x) < -places:
        return BigInt.zero()
    var size = _shifted(x.significand, -(x.exponent + places))
    return -size if x.sign else size^


def _product(
    a: BigFloat, b: BigFloat, c: BigFloat, d: BigFloat, working: Int
) raises BaseError -> Tuple[BigFloat, BigFloat]:
    """Returns the parts of `(a + bi) (c + di)`.

    Args:
        a: The real part of one factor.
        b: Its imaginary part.
        c: The real part of the other.
        d: Its imaginary part.
        working: The bits to work in.

    Returns:
        The two parts.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    return (
        bigfloat_arithmetics.subtract(
            bigfloat_arithmetics.multiply(a, c, working),
            bigfloat_arithmetics.multiply(b, d, working),
            working,
        ),
        bigfloat_arithmetics.add(
            bigfloat_arithmetics.multiply(a, d, working),
            bigfloat_arithmetics.multiply(b, c, working),
            working,
        ),
    )
