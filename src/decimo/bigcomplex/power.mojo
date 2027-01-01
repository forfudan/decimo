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
"""Implements the power of a `BigComplex`.

`z^w` is `e^(w ln(z))`, and each part of it is correctly rounded on its own,
by working it out wider until the rounding is decided. No width decides a part
that is zero or lies on a rounding boundary, so those are found first:

- On the axes and the diagonals the angle of `z^w` can be a multiple of 45
  degrees. One part is then zero, or the two are the same size.
- A whole exponent gives short parts: `(1+2j)^2` is `-3+4j`.
- So does a fraction when `z` is a perfect power: `(3+4j)^1.5` is `2+11j`.

What is left can still be too close to a boundary, when a part of `z` or `w`
is tiny: `(1+1E-1000000000j)^3`. Those are worked out with a larger tiny part,
which gives the same digits.
"""

from decimo.bigcomplex.bigcomplex import (
    BigComplex,
    _power_of_ten,
    _rounded,
    _spread,
)
from decimo.bigcomplex.exponential import (
    _START,
    _check_precision,
    _ln_modulus,
    _mirrored,
    _signed_zero,
    _undecided,
    _without_trailing_zeros,
    sqrt,
)
from decimo.bigdecimal.arithmetics import checked_scale
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigdecimal.exponential import (
    _check_exponential_range,
    _exponential_in_binary,
    _fractional_denominator,
    _settled_answer,
    _whole_exponent,
    power_rounded,
)
from decimo.bigdecimal.trigonometric import _cosine_in_binary, _sine_in_binary
from decimo.errors import (
    BaseError,
    OverflowError,
    ValueError,
    ZeroDivisionError,
)
from decimo.rounding_mode import RoundingMode


comptime _POWER_SLACK = 16
"""Units in the last place a part from `_wide_power()` may be off.

Its relative error is below a tenth of a unit of the leading digit's last
place, which is one unit when the leading digit is nine. Sixteen is margin.
"""

comptime _LARGEST_ANGLE = 10_000_000
"""Digits before the point the angle of a power may have.

Reducing it to one turn takes that many digits of `π`. An exponent such as
`1E+1000000000` would run out of memory.
"""

comptime _STEP = 8
"""Decimal places between the two tiny parts `_power_in_the_limit()` tries."""


def power(
    z: BigComplex, w: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns the principal value of `z^w`, each part correctly rounded.

    That is `e^(w ln(z))`, with the logarithm `ln()` gives, so the sign of a
    zero imaginary part of `z` picks the side of the negative real axis.

    Args:
        z: The base.
        w: The exponent.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The power. When `z` and `w` are both real and so is the power, its
        imaginary part has the sign that makes `z.conjugate()^w` the conjugate
        of `z^w`, unless `w` is zero. Any other part that is exactly zero is
        `+0`.

    Raises:
        ValueError: If the precision is not positive, or `z` is zero and the
            real part of `w` is zero.
        ZeroDivisionError: If `z` is zero and the real part of `w` negative.
        OverflowError: If a part, or a square on the way to it, is too large
            or too small to hold, or if the angle of the power is too large
            to reduce.
        BaseError: If the rounding of a part could not be decided.
    """
    _check_precision(precision, "BigComplex.power()")
    if z.is_zero():
        if w.real.is_zero():
            raise ValueError(
                message="Zero to a power with a zero real part is undefined.",
                function="BigComplex.power()",
            )
        if w.real.sign:
            raise ZeroDivisionError(
                message="Zero cannot be raised to a negative power.",
                function="BigComplex.power()",
            )
        return BigComplex()
    if w.is_zero():
        return BigComplex.one()
    if w.imag.is_zero() and w.real == BigDecimal.one():
        return BigComplex(
            _rounded(z.real, precision, rounding_mode),
            _rounded(z.imag, precision, rounding_mode),
        )

    var eighths = _eighths_of_a_turn(z)
    if w.imag.is_zero():
        if eighths:
            var answer = _power_on_a_ray(
                z, w.real, eighths.value(), precision, rounding_mode
            )
            if answer:
                return answer.take()
        elif w.real.is_integer():
            var answer = _short_whole_power(z, w.real, precision, rounding_mode)
            if answer:
                return answer.take()
        elif w.real == BigDecimal("0.5"):
            return sqrt(z, precision, rounding_mode)
        else:
            var root = _exact_root(z, w.real)
            if root:
                var found = root.take()
                return power(found[0], found[1], precision, rounding_mode)

    # The angle of the power is `c arg(z) + d ln(|z|)` for `w = c + di`. On
    # the unit circle the second term is zero, so the angle can be a whole
    # number of quarter turns. Otherwise the two terms cannot add up to one:
    # logarithms of algebraic numbers do not cancel (Baker's theorem).
    var real_is_zero = False
    var imag_is_zero = False
    if not w.imag.is_zero() and _is_on_the_unit_circle(z):
        if eighths:
            if eighths.value() == 0:
                return BigComplex.one()
            var turn = _turn(w.real, eighths.value())
            if turn:
                real_is_zero = turn.value() % 4 == 2
                imag_is_zero = turn.value() % 4 == 0
        elif w.real.is_zero():
            imag_is_zero = True
    return _power_in_the_limit(
        z, w, precision, rounding_mode, real_is_zero, imag_is_zero
    )


# ===----------------------------------------------------------------------=== #
# Powers with an exact zero, or two parts of the same size
# ===----------------------------------------------------------------------=== #


def _eighths_of_a_turn(z: BigComplex) raises BaseError -> Optional[Int]:
    """Returns the angle of `z` in units of 45 degrees, if it is a whole one.

    Args:
        z: The value, not zero.

    Returns:
        A number from `-4` to `4`, or `None` off the axes and diagonals. The
        negative real axis is `-4` for an imaginary part of `-0`.

    Raises:
        BaseError: Propagated from the comparison.
    """
    var angle: Int
    if z.imag.is_zero():
        angle = 4 if z.real.sign else 0
    elif z.real.is_zero():
        angle = 2
    elif z.real.compare_absolute(z.imag) == 0:
        angle = 3 if z.real.sign else 1
    else:
        return None
    return -angle if z.imag.sign else angle


def _turn(c: BigDecimal, eighths: Int) raises BaseError -> Optional[Int]:
    """Returns `c * eighths` modulo 8, if the product is whole.

    Args:
        c: A real exponent.
        eighths: The angle of the base in units of 45 degrees.

    Returns:
        The angle of the power, from `0` to `7`, or `None`.

    Raises:
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    if eighths == 0:
        return 0
    var product = c.multiply(BigDecimal(eighths))
    if not product.is_integer():
        return None
    # The last three digits decide, and they are all there is to look at in
    # a product such as `1E+1000000000`.
    var last = 0
    for place in range(2, -1, -1):
        last *= 10
        if place + product.scale >= 0:
            last += Int(product.coefficient.ith_digit(place + product.scale))
    last %= 8
    return (8 - last) % 8 if product.sign else last


def _power_on_a_ray(
    z: BigComplex,
    c: BigDecimal,
    eighths: Int,
    precision: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> Optional[BigComplex]:
    """Returns `z^c` for a `z` on an axis or a diagonal, when `z^c` is too.

    Its size is then a real power. On a diagonal each part is that over
    `sqrt(2)`.

    Args:
        z: The base, not zero.
        c: The exponent, real and not zero.
        eighths: The angle of `z` in units of 45 degrees.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The power, or `None` if its angle is not a multiple of 45 degrees, or
        if it is on a diagonal and its parts are too long to be on a rounding
        boundary.

    Raises:
        OverflowError: If a part is too large or too small to hold.
        BaseError: Propagated from the `BigDecimal` functions.
    """
    var maybe_turn = _turn(c, eighths)
    if not maybe_turn:
        return None
    var turn = maybe_turn.value()

    # `size` to the power `exponent` is the size of `z^c`.
    var size = abs(z.real) if eighths != 2 and eighths != -2 else abs(z.imag)
    var exponent = c.copy()
    if eighths % 2 != 0:
        size = size.multiply(size).multiply(BigDecimal(2))
        exponent = c.multiply(BigDecimal("0.5"))

    if turn % 2 == 0:
        var negative = turn >= 4
        var mode = _mirrored(rounding_mode) if negative else rounding_mode
        var part = _short_real_power(size, exponent, precision, mode)
        part.sign = negative
        if turn % 4 == 2:
            return BigComplex(BigDecimal(), part)
        # Real. The sign of the zero is that of `c a^(c - 1) b`.
        var sign = False
        if z.imag.is_zero():
            sign = z.imag.sign != c.sign
            if z.real.sign and not c.is_odd():
                sign = not sign
        return BigComplex(part, _signed_zero(sign))

    # Each part squared is half of `size^(2 * exponent)`. A part can only be
    # on a boundary when that square is short.
    exponent = exponent.multiply(BigDecimal(2))
    var wide = 2 * precision + 6
    var square = power_rounded(size, exponent, wide, RoundingMode.ROUND_DOWN)
    if square != power_rounded(size, exponent, wide, RoundingMode.ROUND_UP):
        return None
    square = square.multiply(BigDecimal("0.5"))
    var minus_real = turn == 3 or turn == 5
    var minus_imag = turn >= 5
    return BigComplex(
        _signed_root(square, minus_real, precision, rounding_mode),
        _signed_root(square, minus_imag, precision, rounding_mode),
    )


def _signed_root(
    square: BigDecimal,
    negative: Bool,
    precision: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> BigDecimal:
    """Returns `sqrt(square)` or its negative, correctly rounded.

    Args:
        square: A positive value.
        negative: Whether to return the negative root.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The root, without zeros at the end of its fraction if it is exact.

    Raises:
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    var mode = _mirrored(rounding_mode) if negative else rounding_mode
    var root = square.sqrt(precision, mode)
    if root.multiply(root) == square:
        root = _without_trailing_zeros(root)
    root.sign = negative
    return root^


def _short_real_power(
    base: BigDecimal,
    exponent: BigDecimal,
    precision: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> BigDecimal:
    """Returns `base^exponent`, without zeros at the end when it is exact.

    `BigDecimal.power()` pads a fractional power to the precision. Here
    `(-4)^0.5` is `2j`, as `sqrt()` gives it.

    Args:
        base: The base, positive.
        exponent: The exponent.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The power.

    Raises:
        OverflowError: If the power is too large or too small to hold.
        BaseError: Propagated from the `BigDecimal` power.
    """
    if base == BigDecimal.one():
        return BigDecimal.one()
    var answer = power_rounded(base, exponent, precision, rounding_mode)
    if exponent.is_integer() or answer.number_of_trailing_zeros() == 0:
        return answer^
    # Exact when rounding either way gives it.
    if (
        power_rounded(base, exponent, precision, RoundingMode.ROUND_DOWN)
        == answer
        and power_rounded(base, exponent, precision, RoundingMode.ROUND_UP)
        == answer
    ):
        return _without_trailing_zeros(answer)
    return answer^


def _is_on_the_unit_circle(z: BigComplex) raises BaseError -> Bool:
    """Returns whether `|z|` is exactly one, as for `0.6+0.8j`.

    Args:
        z: The value, not zero.

    Returns:
        Whether it is on the unit circle.

    Raises:
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    var one = BigDecimal.one()
    if z.imag.is_zero() or z.real.is_zero():
        return abs(z.real) == one or abs(z.imag) == one
    if max(z.real.adjusted(), z.imag.adjusted()) != -1:
        return False
    # The squares have to cancel down to their last digits.
    if _spread(z.real, z.imag) > _digits(z):
        return False
    return z.real.multiply(z.real).add(z.imag.multiply(z.imag)) == one


# ===----------------------------------------------------------------------=== #
# Powers short enough to be on a rounding boundary
# ===----------------------------------------------------------------------=== #


def _digits(z: BigComplex) -> Int:
    """Returns the digits of the two parts, together.

    Args:
        z: The value.

    Returns:
        The number of digits.
    """
    return z.real.number_of_digits() + z.imag.number_of_digits()


def _span(z: BigComplex) -> Int:
    """Returns how many digits the parts take when written to the same scale.

    Args:
        z: The value, with neither part zero.

    Returns:
        The places from the first digit of either part to the last digit of
        either that is not a trailing zero.
    """
    var first = max(z.real.adjusted(), z.imag.adjusted())
    var last = min(
        z.real.number_of_trailing_zeros() - z.real.scale,
        z.imag.number_of_trailing_zeros() - z.imag.scale,
    )
    return first - last + 1


def _short_whole_power(
    z: BigComplex, c: BigDecimal, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> Optional[BigComplex]:
    """Returns `z^c` for a whole `c`, from the exact power if that is short.

    Off the axes and diagonals the exact power grows by at least `sqrt(5)`
    for each unit of `|c|`, zeros at its end left out. So one longer than
    this forms is too long to be on a rounding boundary, and the deciding
    loop settles it. A small `|c|` is always formed: the parts of `z^2` can be
    short although `z` is long, as in `(2^100 + 5^100 j)^2`.

    Args:
        z: The base, with neither part zero.
        c: The exponent, whole and not zero.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The power, or `None` if the exact power is too long to form.

    Raises:
        OverflowError: If a part is too large or too small to hold.
        BaseError: Propagated from the arithmetic.
    """
    var whole = _whole_exponent(c)
    if not whole:
        return None
    var count = whole.value()
    var value: BigComplex
    if count == 1:
        value = z.copy()
    elif count == 2 and not c.sign:
        # The two squares may be far apart, which only the rounded
        # difference can take.
        return z.multiply(z, precision, rounding_mode)
    else:
        var most = 8 * precision + 64 + 16 * _digits(z)
        if _span(z) > most // count:
            return None
        value = _exact_power(z, count)
    if c.sign:
        return BigComplex.one().true_divide(value, precision, rounding_mode)
    return BigComplex(
        _rounded(value.real, precision, rounding_mode),
        _rounded(value.imag, precision, rounding_mode),
    )


def _exact_power(z: BigComplex, count: Int) raises BaseError -> BigComplex:
    """Returns `z^count` exactly, by squaring.

    Args:
        z: The base.
        count: The exponent, positive.

    Returns:
        The power.

    Raises:
        BaseError: Propagated from the `BigDecimal` arithmetic.
    """
    var result = BigComplex.one()
    var square = z.copy()
    var rest = count
    while True:
        if rest % 2 == 1:
            result = result.multiply(square)
        rest //= 2
        if rest == 0:
            return result^
        square = square.multiply(square)


def _exact_root(
    z: BigComplex, c: BigDecimal
) raises BaseError -> Optional[Tuple[BigComplex, BigDecimal]]:
    """Returns `r` and a whole `p` with `z^c = r^p`, if there is such an `r`.

    `c` is `p / q` in lowest terms. The only way for a part of `z^c` to be
    rational, off the axes and diagonals, is that `z` is the `q`-th power of
    some `r` with rational parts. Then `10^t r` has whole parts when
    `10^(q t) z` does, so rounding the root at that place finds it, and
    raising it back proves it.

    Args:
        z: The base, with neither part zero.
        c: The exponent, not whole.

    Returns:
        The root and the whole exponent, or `None`.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    # A `q`-th power is at least `sqrt(5)^q` in size, zeros at its end left
    # out, so it has at least `q / 3` digits. Its two parts overlap.
    var span = _span(z)
    if span > 2 * _digits(z) + 8:
        return None
    var q = _fractional_denominator(c, 3 * span + 8)
    if q == 0:
        return None

    var degree = BigDecimal(q)
    var scale = max(z.real.scale, z.imag.scale)
    var root_scale = -(-scale // q)
    var width = max(z.real.adjusted(), z.imag.adjusted()) // q
    width = max(width + root_scale, 0) + 12
    var near = _wide_power(
        z,
        BigComplex(BigDecimal.one().true_divide(degree, 80)),
        width,
        16 * _digits(z) + 4096,
        True,
        True,
    )
    if not near:
        return None
    var wide = near.take()
    var place = _power_of_ten(-root_scale)
    var root = BigComplex(wide.real.quantize(place), wide.imag.quantize(place))
    # Most values are nowhere near a root, and need no power to show it.
    var off = root.subtract(wide)
    var reach = _power_of_ten(-root_scale - 4)
    if (
        off.real.compare_absolute(reach) > 0
        or off.imag.compare_absolute(reach) > 0
        or _exact_power(root, q) != z
    ):
        return None
    root = BigComplex(
        _without_trailing_zeros(root.real), _without_trailing_zeros(root.imag)
    )
    return (root^, c.multiply(degree))


# ===----------------------------------------------------------------------=== #
# The deciding loop
# ===----------------------------------------------------------------------=== #


def _wide_power(
    z: BigComplex,
    w: BigComplex,
    width: Int,
    most: Int,
    want_real: Bool,
    want_imag: Bool,
) raises BaseError -> Optional[BigComplex]:
    """Returns `z^w` with each part within `_POWER_SLACK` units at `width`.

    With `z = r e^(it)` and `w = c + di`, the size of the power is `e^x` for
    `x = c ln(r) - d t` and its angle is `y = c t + d ln(r)`. An error in `x`
    is a relative error of the power. One in `y` is an absolute error of the
    sine or the cosine, so it counts for more when that is small. How small
    shows only afterwards, and then the logarithm is taken again with as many
    digits as that needs.

    Args:
        z: The base, not zero.
        w: The exponent, not zero.
        width: The significant digits of each part.
        most: The most digits to lose to a small sine or cosine.
        want_real: Whether the real part is needed; it is not exactly zero.
        want_imag: Whether the imaginary part is needed; it is not exactly
            zero.

    Returns:
        The power, with `0` for a part that is not needed. `None` if a part is
        too close to zero for `most`.

    Raises:
        OverflowError: If a part is too large or too small to hold, or if the
            angle has more than `_LARGEST_ANGLE` digits.
        BaseError: Propagated from the `BigDecimal` functions.
    """
    comptime EVEN = RoundingMode.ROUND_HALF_EVEN
    var inner = width + 3
    var digits = width + _START
    while True:
        var log = _ln_modulus(z, digits, EVEN)
        var angle = z.arg(digits, EVEN)
        var first = w.real.multiply(log)
        var second = w.imag.multiply(angle)
        var x = first.subtract(second, digits)
        var x_top = _top(first, second)
        first = w.real.multiply(angle)
        second = w.imag.multiply(log)
        var y = first.add(second, digits)
        var y_top = _top(first, second)
        # Both sums are off by less than `10^(top + 3 - digits)`. An `x` far
        # out of range ends here, unless it is only what is left of two terms
        # that cancel.
        if x.adjusted() >= 20 and x.adjusted() > x_top + 3 - digits:
            _check_exponential_range(x, width)
        var needed = max(x_top, y_top, 0) + width + 5
        if digits < needed:
            if max(x_top, y_top) > _LARGEST_ANGLE:
                raise OverflowError(
                    message=(
                        "The angle of the power is too large to reduce to one"
                        " turn."
                    ),
                    function="BigComplex.power()",
                )
            digits = needed
            continue
        if not x.is_zero():
            _check_exponential_range(x, width)

        var real = BigDecimal()
        var imag = BigDecimal()
        var lost = 0
        if y.is_zero() and want_imag:
            needed = 2 * digits
        else:
            # `cos(y)` is one, and `sin(y)` is `y`, to the last digit when
            # `y` is tiny. The kernels would add it to one exactly.
            var tiny = y.is_zero() or 2 * y.adjusted() < -inner - 1
            if want_real:
                real = BigDecimal.one() if tiny else _cosine_in_binary(y, inner)
                lost = max(lost, y_top - real.adjusted())
            if want_imag:
                imag = y.copy() if tiny else _sine_in_binary(y, inner)
                lost = max(lost, y_top - imag.adjusted())
            needed = lost + width + 5
        if digits < needed:
            if needed > width + most + max(y_top, 0):
                return None
            digits = needed
            continue

        if not x.is_zero() and x.adjusted() >= -inner - 1:
            var size = _exponential_in_binary(x, inner)
            real = real.multiply(size, inner)
            imag = imag.multiply(size, inner)
        return BigComplex(real, imag)


def _top(x: BigDecimal, y: BigDecimal) -> Int:
    """Returns the larger adjusted exponent, leaving out zeros.

    Args:
        x: One value.
        y: The other.

    Returns:
        The exponent, or a very small number when both are zero.
    """
    var top = Int.min // 4
    if not x.is_zero():
        top = max(top, x.adjusted())
    if not y.is_zero():
        top = max(top, y.adjusted())
    return top


def _decided_power(
    z: BigComplex,
    w: BigComplex,
    precision: Int,
    rounding_mode: RoundingMode,
    real_is_zero: Bool,
    imag_is_zero: Bool,
    widest: Int,
) raises BaseError -> BigComplex:
    """Returns `z^w`, worked out wider until both parts are settled.

    Args:
        z: The base, not zero.
        w: The exponent, not zero.
        precision: The significant digits of each part.
        rounding_mode: How to round.
        real_is_zero: Whether the real part is known to be zero.
        imag_is_zero: Whether the imaginary part is.
        widest: The most digits to try.

    Returns:
        The power.

    Raises:
        OverflowError: If a part is too large or too small to hold.
        BaseError: If the rounding of a part could not be decided.
    """
    var real: Optional[BigDecimal] = None
    var imag: Optional[BigDecimal] = None
    if real_is_zero:
        real = BigDecimal()
    if imag_is_zero:
        imag = BigDecimal()
    var width = precision + _START
    while width <= widest:
        var near = _wide_power(z, w, width, widest, not real, not imag)
        if not near:
            break
        var wide = near.take()
        if not real:
            real = _settled_answer(
                wide.real, width, _POWER_SLACK, precision, rounding_mode
            )
        if not imag:
            imag = _settled_answer(
                wide.imag, width, _POWER_SLACK, precision, rounding_mode
            )
        if Bool(real) and Bool(imag):
            return BigComplex(real.take(), imag.take())
        width += width - precision
    raise _undecided("BigComplex.power()")


# ===----------------------------------------------------------------------=== #
# A part of the base or the exponent too small to show
# ===----------------------------------------------------------------------=== #


def _power_in_the_limit(
    z: BigComplex,
    w: BigComplex,
    precision: Int,
    rounding_mode: RoundingMode,
    real_is_zero: Bool,
    imag_is_zero: Bool,
) raises BaseError -> BigComplex:
    """Returns `z^w`, also when a part of `z` or `w` is too small to show.

    `(1+1E-1000000000j)^3` is `1 - 3E-2000000000` and `3E-1000000000` less a
    hair. No width shows which side of `1` and `3` the parts are on. But the
    sides do not depend on how small the tiny part `t` is, once it is small
    enough: each part is `u t^k (1 + v t^m + ...)`, whose first term is all
    that shows and whose second only says which side. So this works out
    `(1+1E-1000j)^3` instead, which the deciding loop can settle. The digits
    are the same. How far the exponent has to move follows from doing it with
    two tiny parts that are `_STEP` places apart.

    Args:
        z: The base, not zero.
        w: The exponent, not zero.
        precision: The significant digits of each part.
        rounding_mode: How to round.
        real_is_zero: Whether the real part is known to be zero.
        imag_is_zero: Whether the imaginary part is.

    Returns:
        The power.

    Raises:
        OverflowError: If a part is too large or too small to hold.
        BaseError: If the rounding of a part could not be decided.
    """
    var digits = precision + _digits(z) + _digits(w)
    var room = 16 * digits + 200
    var below = _places_below(z, w)
    var moves = _moves(below, w.imag.is_zero(), room)
    var by: List[Int] = [0, 0, 0]
    for move in moves:
        for i in range(3):
            by[i] += move[0] * move[i + 1]

    var left = 0
    for i in range(3):
        left += below[i] - by[i]
    var widest = 4 * digits + 4096 + 4 * min(left, 8 * room)

    var near = _decided_power(
        _with_smaller_part_raised(z, by[0]),
        BigComplex(_raised(w.real, by[1]), _raised(w.imag, by[2])),
        precision,
        rounding_mode,
        real_is_zero,
        imag_is_zero,
        widest,
    )
    var answer = near.copy()
    for move in moves:
        var far = _decided_power(
            _with_smaller_part_raised(z, by[0] - _STEP * move[1]),
            BigComplex(
                _raised(w.real, by[1] - _STEP * move[2]),
                _raised(w.imag, by[2] - _STEP * move[3]),
            ),
            precision,
            rounding_mode,
            real_is_zero,
            imag_is_zero,
            widest,
        )
        answer = _lowered(answer, near, far, move[0])
    return answer^


def _places_below(z: BigComplex, w: BigComplex) -> List[Int]:
    """Returns how many places below one the three parts that can be tiny are.

    These are the smaller part of `z` against the larger, and the two parts
    of `w`. The first counts times `|w|` and the others times `|ln(z)|`, when
    those are large.

    Args:
        z: The base, not zero.
        w: The exponent.

    Returns:
        The three numbers of places. `0` for a part that is zero or not small.
    """
    var log_size = String(abs(_top(z.real, z.imag))).byte_length() + 2
    var below: List[Int] = [0, 0, 0]
    if not z.real.is_zero() and not z.imag.is_zero():
        var w_size = max(_top(w.real, w.imag) + 1, 0)
        below[0] = max(_spread(z.real, z.imag) - w_size, 0)
    if not w.real.is_zero():
        below[1] = max(-w.real.adjusted() - log_size, 0)
    if not w.imag.is_zero():
        below[2] = max(-w.imag.adjusted() - log_size, 0)
    return below^


def _moves(below: List[Int], real_exponent: Bool, room: Int) -> List[List[Int]]:
    """Returns how to raise the tiny parts to bring them in reach.

    A part of the answer has a first term, and a second that says which side
    of it the part is on. The second can be the sum of terms in several tiny
    parts, and raising those must not change which one is the largest.

    With a real exponent `s` and a smaller part `t` of the base, relative to
    the larger, the second term is `u s + v t^2`. The real part of
    `(-1+tj)^s` is `1 + s t^2 / 2 - s^2 π^2 / 2`, so there it is `t^2 - π^2 s`.
    So `s` stays far below `t^2`, far above it, or close to it, as it was.

    With a complex exponent there are more kinds of terms. All tiny parts are
    then raised by the same number of places, which keeps the order of any
    two products of as many tiny parts. That works only if the parts are of
    about the same size. If they are not, none is raised.

    Args:
        below: The places from `_places_below()`.
        real_exponent: Whether the imaginary part of the exponent is zero.
        room: The places a tiny part must be below the rest to be out of the
            way.

    Returns:
        The moves. Each is a number of places, and then how many times that
        number the three parts of `below` are raised.
    """
    var moves = List[List[Int]]()
    if real_exponent:
        var t = below[0]
        var s = below[1]
        var t_target = room + 2 * s
        var s_target = room + 4 * t
        if t > room and s > room:
            if s > 2 * t + room:
                t_target = room
                s_target = 3 * room
            elif s < 2 * t - room:
                t_target = 2 * room
                s_target = room
            else:
                if t > 2 * room:
                    moves.append([t - 2 * room, 1, 2, 0])
                return moves^
        if t > t_target:
            moves.append([t - t_target, 1, 0, 0])
        if s > s_target:
            moves.append([s - s_target, 0, 1, 0])
        return moves^

    # From the largest part down, until one is tiny next to the rest.
    var ordinary = 0
    var last = 0
    while True:
        var lowest = Int.max
        var highest = 0
        for places in below:
            if places > last:
                lowest = min(lowest, places)
                highest = max(highest, places)
        if highest == 0:
            return moves^
        if lowest > room + 4 * ordinary:
            var places = lowest - 3 * room - 4 * ordinary
            if places > 0 and highest - lowest <= room:
                var move: List[Int] = [places]
                for i in range(3):
                    move.append(1 if below[i] >= lowest else 0)
                moves.append(move^)
            return moves^
        for places in below:
            if places == lowest:
                ordinary += places
        last = lowest


def _raised(x: BigDecimal, places: Int) -> BigDecimal:
    """Returns `x * 10^places`, exactly.

    Args:
        x: The value.
        places: The power of ten.

    Returns:
        The value.
    """
    return BigDecimal(x.coefficient.copy(), x.scale - places, x.sign)


def _with_smaller_part_raised(z: BigComplex, places: Int) -> BigComplex:
    """Returns `z` with its smaller part times `10^places`.

    Args:
        z: The value.
        places: The power of ten; `0` leaves `z` alone.

    Returns:
        The value.
    """
    if places == 0:
        return z.copy()
    if z.real.adjusted() < z.imag.adjusted():
        return BigComplex(_raised(z.real, places), z.imag)
    return BigComplex(z.real, _raised(z.imag, places))


def _lowered(
    z: BigComplex, near: BigComplex, far: BigComplex, places: Int
) raises BaseError -> BigComplex:
    """Returns `z` with each part as small as the tiny part makes it.

    Args:
        z: The power, worked out with the tiny part raised.
        near: The power with the tiny part raised, and nothing else lowered.
        far: The same with a tiny part `_STEP` places smaller.
        places: How far the tiny part was raised.

    Returns:
        The power.

    Raises:
        OverflowError: If a part is too small to hold.
        BaseError: If a part of `near` and `far` differs in more than the
            exponent.
    """
    return BigComplex(
        _lowered_part(z.real, near.real, far.real, places),
        _lowered_part(z.imag, near.imag, far.imag, places),
    )


def _lowered_part(
    x: BigDecimal, near: BigDecimal, far: BigDecimal, places: Int
) raises BaseError -> BigDecimal:
    """Returns `x * 10^(-k places)`, for a part that goes with `t^k`.

    Args:
        x: The part.
        near: The part worked out with the larger tiny part.
        far: The same with a tiny part `_STEP` places smaller.
        places: How far the tiny part was raised.

    Returns:
        The value.

    Raises:
        OverflowError: If the result is too small to hold.
        BaseError: If `near` and `far` differ in more than the exponent.
    """
    if near.is_zero():
        return x.copy()
    var moved = near.adjusted() - far.adjusted()
    if moved % _STEP != 0 or _raised(far, moved) != near:
        raise _undecided("BigComplex.power()")
    var lower = moved // _STEP * places
    _ = checked_scale(x.scale + lower, "BigComplex.power()")
    return _raised(x, -lower)
