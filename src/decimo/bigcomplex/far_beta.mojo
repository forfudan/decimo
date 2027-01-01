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

"""Implements the beta function of `BigComplex` values with extremely large or
small parts.

No width can hold such a part next to an ordinary one, so the logarithms of
`beta` do not work here. Instead, `beta(z, w)` is taken apart on paper into
factors that are each easy to work out:

- Next to an integer, `gamma(j + d)` is a rational number, or that over `d`
  next to a pole, times `exp(c1 d + c2 d^2 / 2 + ...)`. The rational factors are
  kept exactly, so that a result next to a rounding boundary can be decided.
- For a huge `w`, `gamma(w) / gamma(w + z)` is
  `w^-z (1 + z (1 - z) / (2w) + ...)`, and with the reflection formula also to
  the left of zero.
- If only the sum is moderate, `gamma(w)` is reflected, which leaves such a
  quotient too.
- A tiny part of any other argument changes the value by a factor of
  `exp(d psi(z) + ...)`.

Each factor is a pair of `_Sparse` sums that say how much they lack. The result
is their quotient, tried at growing widths until the rounding is decided.
"""

from decimo.bigcomplex.bigcomplex import BigComplex, _power_of_ten
from decimo.bigcomplex.exponential import _START, _undecided
from decimo.bigcomplex.gamma import (
    _FLOOR,
    _leading_sum,
    _out_of_range,
    _size,
    _without_exponent,
)
from decimo.bigcomplex.sparse import _COMPLETE, _quotient, _Sparse
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigdecimal.constants import pi as decimal_pi
from decimo.bigdecimal.special import product_range
from decimo.errors import BaseError, RuntimeError
from decimo.rounding_mode import RoundingMode


comptime _TINY = -300
"""The power of ten below which a part, or a distance from an integer, is
treated as a small change."""

comptime _HUGE = 300
"""The power of ten above which an argument is treated as huge."""

comptime _MOST_STEPS = 1000
"""The largest integer, on either side of zero, whose gamma function is worked
out exactly."""


# ===----------------------------------------------------------------------=== #
# Complex numbers in pieces
# ===----------------------------------------------------------------------=== #


struct _Value(Copyable, Movable):
    """A complex number `(real + imag i) * 10^places`."""

    var real: _Sparse
    """The real part."""
    var imag: _Sparse
    """The imaginary part."""
    var places: Int128
    """The power of ten."""

    def __init__(
        out self, var real: _Sparse, var imag: _Sparse
    ) raises BaseError:
        """Creates a number whose larger part is just below one.

        Args:
            real: The real part.
            imag: The imaginary part.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        self.places = 0
        var size = max(real.bound(), imag.bound())
        if size > _FLOOR:
            self.places = Int128(size)
            self.real = real.shifted(-size)
            self.imag = imag.shifted(-size)
        else:
            self.real = real^
            self.imag = imag^

    def __init__(out self, z: BigComplex) raises BaseError:
        """Creates an exact number.

        Args:
            z: The number.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        self = Self(_Sparse(z.real), _Sparse(z.imag))

    def __init__(out self, x: BigDecimal) raises BaseError:
        """Creates an exact real number.

        Args:
            x: The number.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        self = Self(_Sparse(x), _Sparse())

    def times(self, other: Self, width: Int) raises BaseError -> Self:
        """Returns a product.

        Args:
            other: The other factor.
            width: The digits to keep of each piece.

        Returns:
            The product.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        var real = _Sparse()
        real.put_product(self.real, other.real)
        real.put_product(self.imag, other.imag, negate=True)
        var imag = _Sparse()
        imag.put_product(self.real, other.imag)
        imag.put_product(self.imag, other.real)
        var out = Self(real.trimmed(width), imag.trimmed(width))
        out.places += self.places + other.places
        return out^

    def plus(self, other: Self) raises BaseError -> Self:
        """Returns a sum.

        Args:
            other: The other term.

        Returns:
            The sum.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        var real = self.held(self.real)
        real.put_all(other.held(other.real))
        var imag = self.held(self.imag)
        imag.put_all(other.held(other.imag))
        return Self(real^, imag^)

    def held(self, part: _Sparse) raises BaseError -> _Sparse:
        """Returns a part with its power of ten.

        Args:
            part: The real or the imaginary part.

        Returns:
            The part itself.

        Raises:
            BaseError: If it is too large.
        """
        if self.places > Int128(-_FLOOR):
            raise _undecided("BigComplex.beta()")
        # From there on every term is below `10^_FLOOR` and is left out, so that
        # none is held with a wrong power.
        return part.shifted(Int(max(self.places, Int128(3 * (_FLOOR // 2)))))

    def negated(self) raises BaseError -> Self:
        """Returns the number with the other sign.

        Returns:
            The number.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        return self.times(Self(BigDecimal(-1)), 1 << 40)

    def conjugate(self) raises BaseError -> Self:
        """Returns the complex conjugate.

        Returns:
            The conjugate.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        var out = self.copy()
        for i in range(len(out.imag.terms)):
            out.imag.terms[i] = out.imag.terms[i].copy_negate()
        return out^

    def size(self) -> Int:
        """Returns a power of ten that both parts are below.

        Returns:
            The power, or `_FLOOR` if that is larger.
        """
        var size = Int128(max(self.real.bound(), self.imag.bound()))
        return Int(
            min(max(size + self.places, Int128(_FLOOR)), Int128(-_FLOOR))
        )

    def is_zero(self) -> Bool:
        """Returns whether the number is exactly zero.

        Returns:
            Whether it is.
        """
        return self.real.is_zero() and self.imag.is_zero()

    def miss(mut self, size: Int, slant: Int = 0) raises BaseError:
        """Notes an error of either part.

        Args:
            size: The power of ten it is below.
            slant: How much smaller it is for the imaginary part, as a power of
                ten that is not positive.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        var here = Int(max(Int128(size) - self.places, Int128(_FLOOR)))
        self.real.missing = max(self.real.missing, here)
        var there = Int(
            max(Int128(size) + Int128(slant) - self.places, Int128(_FLOOR))
        )
        self.imag.missing = max(self.imag.missing, there)


def _about(x: BigDecimal, width: Int) raises BaseError -> _Sparse:
    """Returns a number that was rounded to `width` digits.

    Args:
        x: The number. Zero is exact.
        width: The digits.

    Returns:
        The number and its error.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var out = _Sparse(x)
    if not x.is_zero():
        out.missing = max(x.adjusted() - width + 1, _FLOOR)
    return out^


def _about(z: BigComplex, width: Int) raises BaseError -> _Value:
    """Returns a number whose parts were each rounded to `width` digits.

    Args:
        z: The number. A part that is zero is exact.
        width: The digits.

    Returns:
        The number and its error.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    return _Value(_about(z.real, width), _about(z.imag, width))


def _one_plus(change: _Value, width: Int) raises BaseError -> _Value:
    """Returns `exp(change)` for a small change.

    Args:
        change: The exponent.
        width: The digits to keep of each piece.

    Returns:
        The value, off by the fourth power.

    Raises:
        BaseError: If the change is not small.
    """
    var size = change.size()
    if size > -2:
        raise _undecided("BigComplex.beta()")
    var square = change.times(change, width).times(
        _Value(BigDecimal("0.5")), width
    )
    var sixth = _about(
        BigDecimal.one().true_divide(BigDecimal(3), width), width
    )
    var cube = square.times(change, width).times(
        _Value(sixth^, _Sparse()), width
    )
    var out = _Value(BigDecimal.one()).plus(change).plus(square).plus(cube)
    # The imaginary part of the fourth power has a factor of that of the
    # change.
    var slant = Int(
        max(
            Int128(change.imag.bound()) + change.places - Int128(size),
            Int128(_FLOOR),
        )
    )
    out.miss(4 * max(size, _FLOOR // 4), min(slant + 1, 0))
    return out^


def _turn(
    angle: _Sparse, width: Int
) raises BaseError -> Tuple[_Sparse, _Sparse]:
    """Returns the cosine and the sine.

    Args:
        angle: The angle.
        width: The digits wanted of both.

    Returns:
        The two values.

    Raises:
        BaseError: If the angle is too large.
    """
    var size = angle.bound()
    if size > 2 * _HUGE:
        raise _undecided("BigComplex.beta()")
    if angle.is_zero():
        return (_Sparse(BigDecimal.one()), _Sparse())
    if size < -width // 2:
        var cosine = _Sparse(BigDecimal.one())
        cosine.missing = max(2 * max(size, _FLOOR // 2), _FLOOR)
        var sine = angle.copy()
        sine.missing = max(sine.missing, 3 * max(size, _FLOOR // 3))
        return (cosine^, sine^)
    var digits = width + max(size, 0) + 5
    var value = _leading_sum(angle.terms, digits)
    var error = angle.missing
    if not value.is_zero():
        error = max(error, value.adjusted() - digits + 2)
    var cosine = _about(value.cos(width + 2), width)
    var sine = _about(value.sin(width + 2), width)
    cosine.missing = max(cosine.missing, error)
    sine.missing = max(sine.missing, error)
    return (cosine^, sine^)


def _exponential(x: _Sparse, y: _Sparse, width: Int) raises BaseError -> _Value:
    """Returns `exp(x + yi)`.

    Args:
        x: The real part of the exponent.
        y: The imaginary part.
        width: The digits wanted.

    Returns:
        The value.

    Raises:
        OverflowError: If it is far out of range.
        BaseError: If the imaginary part is too large.
    """
    var digits = width + 25
    var value = _leading_sum(x.terms, digits)
    # Past this the power of ten does not fit in an `Int`, and no other factor
    # brings it back.
    if value.compare_absolute(BigDecimal("2E+19")) > 0:
        raise _out_of_range(value.sign, "BigComplex.beta()")
    var error = x.missing
    if not value.is_zero():
        error = max(error, value.adjusted() - digits + 2)
    if error > -2:
        raise _undecided("BigComplex.beta()")
    var ten = BigDecimal(10).ln(digits + 25)
    var places = value.true_divide(ten, 40).to_integral_value(
        RoundingMode.ROUND_HALF_EVEN
    )
    var rest = value.subtract(places.multiply(ten), digits)
    var size = _about(rest.exp(width + 2), width)
    size.missing = max(size.missing, error + 2)
    var parts = _turn(y, width)
    var out = _Value(parts[0].copy(), parts[1].copy()).times(
        _Value(size^, _Sparse()), width
    )
    out.places += Int128(Int(places))
    return out^


def _log(z: BigComplex, width: Int) raises BaseError -> _Value:
    """Returns `ln(z)`, also if its angle is too small for a `BigDecimal`.

    Args:
        z: The argument, not zero.
        width: The digits wanted.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if z.imag.is_zero() or _size(z.imag) - _size(z.real) > _FLOOR // 4:
        return _about(z.ln(width), width)
    # The angle is `y / x`, up to its cube.
    var y = _without_exponent(z.imag)
    var x = _without_exponent(z.real)
    var ratio = y.true_divide(x, width + 5)
    var small = _Sparse()
    small.put_times(
        ratio,
        BigDecimal.one(),
        (y.scale - z.imag.scale) - (x.scale - z.real.scale),
    )
    small.miss(small.size(), -width)
    if z.real.sign:
        var turn = decimal_pi(width + 2)
        small.put_all(_about(-turn if z.imag.sign else turn^, width))
    return _Value(_about(z.real.copy_abs().ln(width), width), small^)


# ===----------------------------------------------------------------------=== #
# Where an argument is
# ===----------------------------------------------------------------------=== #


struct _Near(Copyable, Movable):
    """The integer next to a number."""

    var whole: BigDecimal
    """The integer."""
    var rest: BigComplex
    """What is left over."""
    var is_near: Bool
    """Whether that is tiny."""

    def __init__(out self, z: BigComplex) raises BaseError:
        """Finds the integer next to the real part of `z`.

        Args:
            z: The number.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        if z.real.adjusted() < -1:
            self.whole = BigDecimal()
        elif z.real.scale <= 0:
            self.whole = z.real.copy()
        else:
            self.whole = z.real.to_integral_value(RoundingMode.ROUND_HALF_EVEN)
        if z.real.scale <= 0 and not z.real.is_zero():
            self.rest = BigComplex(BigDecimal(), z.imag)
        else:
            self.rest = BigComplex(z.real.subtract(self.whole), z.imag)
        self.is_near = (
            _size(self.rest.real) < _TINY and _size(self.rest.imag) < _TINY
        )

    def is_exact(self) -> Bool:
        """Returns whether the number is the integer.

        Returns:
            Whether it is.
        """
        return self.rest.is_zero()

    def is_a_pole(self) -> Bool:
        """Returns whether the integer is zero or negative.

        Returns:
            Whether it is.
        """
        return self.whole.is_zero() or self.whole.sign

    def room(self) -> Int:
        """Returns a power of ten below the distance to the nearest pole.

        Returns:
            The power, zero if there is none close by.
        """
        if not self.is_a_pole():
            return 0
        return min(max(_size(self.rest.real), _size(self.rest.imag)) - 1, 0)

    def steps(self) raises BaseError -> Int:
        """Returns the integer if it is close enough to zero to count to it.

        Returns:
            The integer, or the largest `Int` if it is too large or the number
            is not next to it.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        if (
            not self.is_near
            or self.whole.compare_absolute(BigDecimal(_MOST_STEPS)) > 0
        ):
            return Int.max
        return Int(self.whole)


def _without_tiny_parts(
    z: BigComplex,
) raises BaseError -> Tuple[BigComplex, BigComplex]:
    """Splits a number into its parts of ordinary size and its tiny ones.

    Args:
        z: The number.

    Returns:
        The two numbers.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var base = z.copy()
    var rest = BigComplex()
    if _size(z.real) < _TINY:
        rest.real = z.real.copy()
        base.real = BigDecimal()
    if _size(z.imag) < _TINY:
        rest.imag = z.imag.copy()
        base.imag = BigDecimal()
    return (base^, rest^)


def _without_tiny_terms(
    x: _Sparse,
) raises BaseError -> Tuple[BigDecimal, _Sparse]:
    """Splits a sum into its part of ordinary size and its tiny terms.

    Args:
        x: The sum, exact.

    Returns:
        The two.

    Raises:
        BaseError: If the first has too many digits.
    """
    var base = BigDecimal()
    var rest = _Sparse()
    for term in x.terms:
        if _size(term) < _TINY:
            rest.put(term)
        elif base.is_zero():
            base = term.copy()
        else:
            raise _unsupported()
    return (base^, rest^)


def _extent(z: BigComplex) -> Int:
    """Returns a power of ten that both parts are below.

    Args:
        z: The number.

    Returns:
        The power, or a very small number for zero.
    """
    return max(_size(z.real), _size(z.imag))


def _slant(z: BigComplex, size: Int) -> Int:
    """Returns how close a number is to the real axis.

    What a series leaves out of a function that is real on the axis has an
    imaginary part that is smaller by as much.

    Args:
        z: The number.
        size: A power of ten to compare its imaginary part with.

    Returns:
        A power of ten that is not positive.
    """
    return min(max(_size(z.imag), _FLOOR // 2) - max(size, _FLOOR // 2) + 1, 0)


def _sum(
    z: BigComplex, w: BigComplex, width: Int
) raises BaseError -> BigComplex:
    """Returns `z + w` without writing out the digits in between.

    Args:
        z: One term.
        w: The other.
        width: The digits wanted after the point.

    Returns:
        The sum, still a whole number apart from an integer if it was one.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var digits = width + 2 * abs(_TINY)
    if z.real.scale > 0 or w.real.scale > 0:
        for part in [z.real.copy(), w.real.copy()]:
            if not part.is_zero():
                # A part with digits after the point holds all those before it.
                digits += max(part.adjusted(), 0) if part.scale > 0 else 0
    var more = digits + max(_size(z.imag), _size(w.imag), 0)
    if max(z.imag.scale, w.imag.scale) <= 0:
        more = digits
    return BigComplex(
        z.real.add(w.real, digits), z.imag.add(w.imag, min(more, 4 * digits))
    )


# ===----------------------------------------------------------------------=== #
# The derivatives of the logarithm of gamma
# ===----------------------------------------------------------------------=== #


def _psi(z: BigComplex, width: Int) raises BaseError -> _Value:
    """Returns `psi(z)`.

    Args:
        z: The argument, not a pole.
        width: The digits wanted.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    return _about(z.digamma(width), width)


def _psi(z: BigDecimal, width: Int) raises BaseError -> _Value:
    """Returns `psi(z)` for a real number.

    Args:
        z: The argument, not a pole.
        width: The digits wanted.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    return _Value(_about(z.digamma(width), width), _Sparse())


def _decay(z: BigComplex) raises BaseError -> Int:
    """Returns how small `psi'(z)` is for a large `z`.

    It is about `1 / z`, but to the left of zero there is also a term of
    `(pi / sin(pi z))^2`, which is only small far from the real axis. The same
    goes for `psi''(z)`, with twice the power.

    Args:
        z: The argument.

    Returns:
        A positive power of ten that it is below one by, or zero.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var far = max(_extent(z) - 2, 0)
    if not _Near(z).is_a_pole():
        return far
    # The sine is above `10^(1.3 y)` at a height of `y`.
    var height = _size(z.imag) - 1
    if height < 1:
        return 0
    return far if height > 18 else min(far, 10**height)


def _slope(z: BigComplex, width: Int) raises BaseError -> _Value:
    """Returns `psi'(z)` if `z` is close to the real axis, and only its size if
    not.

    Args:
        z: The argument, not next to a pole.
        width: The digits wanted.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var room = _Near(z).room()
    var off = _size(z.imag) - room
    var far = _decay(z)
    var out = _Value(BigDecimal())
    if off < _TINY // 2:
        # The imaginary part of `psi(x + hi) / h`.
        var place = room - width
        var step = BigComplex(z.real, _power_of_ten(place)).digamma(width)
        step.imag.scale += place
        out = _Value(_about(step.imag, width), _Sparse())
        if z.imag.is_zero():
            return out^
        out.miss(max(off, _FLOOR // 2) - 2 * room + 2 - far)
        return out^
    out.miss(2 - 2 * room - far)
    return out^


struct _Series(Movable):
    """The first derivatives of the logarithm of `gamma` at an integer `n`.

    At a pole they are those of `ln(d gamma(n + d))` for a small `d`.
    """

    var index: BigDecimal
    """The positive integer that they come from."""
    var first: _Value
    """The first derivative."""
    var second: _Value
    """The second."""
    var third: _Value
    """The third."""

    def __init__(out self, whole: BigDecimal, width: Int) raises BaseError:
        """Finds the derivatives.

        Args:
            whole: The integer.
            width: The digits wanted.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        var is_a_pole = whole.is_zero() or whole.sign
        # By reflection, a pole at `-k` has them from `psi(k + 1)`.
        var n = whole.copy()
        if is_a_pole:
            n = BigDecimal.one().subtract(whole, width)
        self.index = n.copy()
        self.first = _psi(n, width)
        self.second = _slope(BigComplex(n), width)
        if is_a_pole:
            var turn = decimal_pi(width + 2)
            var third = turn.multiply(turn).true_divide(BigDecimal(3), width)
            self.second = _Value(_about(third, width - 2), _Sparse()).plus(
                self.second.negated()
            )
        self.third = _Value(BigDecimal())
        if n > BigDecimal(2 * _MOST_STEPS):
            # It is about `1 / n^2`.
            self.third.real.missing = 3 - 2 * _size(n)
            return
        # `psi''(n)` is `-2 (zeta(3) - 1 - 1/2^3 - ... - 1/(n - 1)^3)`.
        var sum = BigDecimal(3).zeta(width + 5)
        for k in range(1, Int(n)):
            sum = sum.subtract(
                BigDecimal.one().true_divide(BigDecimal(k * k * k), width + 5),
                width + 5,
            )
        self.third = _Value(
            _about(sum.multiply(BigDecimal(-2)), width - 8), _Sparse()
        )


# ===----------------------------------------------------------------------=== #
# The cases
# ===----------------------------------------------------------------------=== #


struct _Fraction(Movable):
    """A quotient that is worked out factor by factor."""

    var above: _Value
    """The numerator."""
    var under: _Value
    """The denominator."""
    var width: Int
    """The digits to keep of each piece."""

    def __init__(out self, width: Int) raises BaseError:
        """Creates the number one.

        Args:
            width: The digits to keep.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        self.above = _Value(BigDecimal.one())
        self.under = _Value(BigDecimal.one())
        self.width = width

    def multiply(mut self, factor: _Value) raises BaseError:
        """Multiplies by a factor.

        Args:
            factor: The factor.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        self.above = self.above.times(factor, self.width)

    def divide(mut self, factor: _Value) raises BaseError:
        """Divides by a factor.

        Args:
            factor: The factor, not zero.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        self.under = self.under.times(factor, self.width)


def _product(
    w: BigComplex, first: Int, count: Int, width: Int
) raises BaseError -> _Value:
    """Returns `(w + first) (w + first + 1) ...`.

    Halves are multiplied, so that few factors go through each product and the
    bound of the error grows slowly.

    Args:
        w: The number.
        first: The integer to start from.
        count: The number of factors.
        width: The digits to keep of each piece.

    Returns:
        The product.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if count == 0:
        return _Value(BigDecimal.one())
    if count == 1:
        var real = _Sparse(w.real)
        real.put(BigDecimal(first))
        return _Value(real^, _Sparse(w.imag))
    var half = count // 2
    return _product(w, first, half, width).times(
        _product(w, first + half, count - half, width), width
    )


def _next_to_an_integer(
    steps: Int, change: BigComplex, w: BigComplex, width: Int
) raises BaseError -> _Fraction:
    """Returns `beta(steps + change, w)`.

    With `t = w + steps`, `gamma(w) / gamma(t)` is a product, and
    `gamma(t) / gamma(t + change)` is `(d + change) / d` next to a pole at a
    distance `d`, times the exponential of a small number.

    Args:
        steps: An integer.
        change: A tiny number, not zero unless the integer is positive.
        w: The other argument, not a pole.
        width: The digits to keep.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var out = _Fraction(width)
    var d = _Value(change)
    if steps > 0:
        out.multiply(_Value(product_range(2, steps - 1)))
        out.divide(_product(w, 0, steps, width))
        if change.is_zero():
            return out^
    else:
        if steps % 2 != 0:
            out.multiply(_Value(BigDecimal(-1)))
        out.divide(_Value(product_range(2, -steps)))
        out.divide(d)
        out.multiply(_product(w, steps, -steps, width))

    var half = _Value(BigDecimal("0.5"))
    var series = _Series(BigDecimal(steps), width)
    var square = d.times(d, width)
    var slant = _slant(change, _extent(change))
    var near = _Near(w)
    var total: _Value
    if near.is_near:
        # `gamma` at `t` and at `t + change` from the series at one integer.
        var whole = near.whole.add(BigDecimal(steps), width)
        var rest = _Value(near.rest)
        var near_a_pole = whole.is_zero() or whole.sign
        if near_a_pole:
            out.divide(rest)
            out.multiply(rest.plus(d))
        var other = _Series(whole, width)
        var first = series.first.plus(other.first.negated())
        var second = series.second.plus(other.second.negated())
        var third = series.third.plus(other.third.negated())
        if series.index == other.index:
            # The first and the third are the same, not just close.
            first = _Value(BigDecimal())
            third = _Value(BigDecimal())
            if whole == BigDecimal(steps):
                second = _Value(BigDecimal())
        var cross = d.times(rest, width)
        total = d.times(first, width)
        total = total.plus(square.times(half, width).times(second, width))
        total = total.plus(cross.times(other.second, width).negated())
        var sixth = _Value(
            _about(BigDecimal.one().true_divide(BigDecimal(6), width), width),
            _Sparse(),
        )
        total = total.plus(
            square.times(d, width).times(sixth, width).times(third, width)
        )
        total = total.plus(
            cross.times(rest.plus(d), width)
            .times(half, width)
            .times(other.third, width)
            .negated()
        )
        var size = max(_extent(change), rest.size())
        # The fourth derivatives are about 6 and `2 / n^3`, but at a pole they
        # do not become small. Each term has a
        # factor of the change, and each term of the imaginary part one of an
        # imaginary part too.
        var small = max(_extent(change), _FLOOR // 4)
        size = max(size, _FLOOR // 4)
        total.miss(4 * small + 4, slant)
        slant = max(slant, min(_size(near.rest.imag), 0) - size + 1)
        var far = 0
        if not near_a_pole:
            far = 3 * min(max(_size(other.index) - 2, 0), -_FLOOR // 4)
        total.miss(
            max(small + 3 * size + 4 - far, _FLOOR),
            min(max(slant, _FLOOR), 0),
        )
    else:
        var t = _sum(w, BigComplex(BigDecimal(steps)), width)
        total = d.times(series.first.plus(_psi(t, width).negated()), width)
        total = total.plus(
            square.times(half, width).times(
                series.second.plus(_slope(t, width).negated()), width
            )
        )
        var size = _extent(change)
        total.miss(3 * max(size, _FLOOR // 3) + 3, slant)
        var place = _Near(t)
        var room = place.room()
        slant = max(
            slant, _slant(t, room if place.is_a_pole() else max(_extent(t), 0))
        )
        var far = 2 * min(_decay(t), -_FLOOR // 4)
        total.miss(
            max(3 * max(size - room, _FLOOR // 3) + 3 - far, _FLOOR), slant
        )
    out.multiply(_one_plus(total, width))
    return out^


def _sine(
    whole: _Sparse, height: _Sparse, width: Int
) raises BaseError -> Tuple[_Value, _Sparse]:
    """Returns `sin(pi (f + hi))`, for an `f` between about -1/2 and 1/2.

    Args:
        whole: `f`, what is left over of a number next to an integer.
        height: `h`.
        width: The digits wanted.

    Returns:
        The value over `e^(pi |h|)`, and `|h|`.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var turn = _about(decimal_pi(width + 2), width)
    var is_left = not whole.is_zero() and whole.leads_negative()
    var f = whole.negated() if is_left else whole.copy()
    var is_low = not height.is_zero() and height.leads_negative()
    var h = height.negated() if is_low else height.copy()

    # The sine or the cosine that is small is taken from an exact small angle.
    var is_far = f.bound() >= -1 and _leading_sum(f.terms, 5) > BigDecimal(
        "0.25"
    )
    if is_far:
        var rest = _Sparse(BigDecimal("0.5"))
        rest.put_all(f.negated())
        f = rest^
    var angle = _Sparse()
    angle.put_product(f, turn)
    var parts = _turn(angle, width)
    var cosine = parts[1].copy() if is_far else parts[0].copy()
    var sine = parts[0].copy() if is_far else parts[1].copy()
    if is_left:
        sine = sine.negated()

    # `(1 - e^(-2 pi h)) / 2`, and `(1 + e^(-2 pi h)) / 2`.
    var less = _Sparse()
    if not h.is_zero():
        var size = h.bound()
        var value = _leading_sum(h.terms, width + 5)
        if value > BigDecimal(width):
            less = _Sparse(BigDecimal("0.5"))
            less.missing = -width
        elif size < -width:
            less.put_product(h, turn)
            less.missing = max(
                less.missing, 2 * max(size, _FLOOR // 2) + 2, _FLOOR
            )
        else:
            var power = value.multiply(
                decimal_pi(width + 5), width + 5
            ).multiply(BigDecimal(-2))
            less = _about(
                power.expm1(width + 3).multiply(BigDecimal("-0.5")), width
            )
    var more = _Sparse(BigDecimal.one())
    more.put_all(less.negated())
    if is_low:
        less = less.negated()
    var real = _Sparse()
    real.put_product(sine, more)
    var imag = _Sparse()
    imag.put_product(cosine, less)
    return (_Value(real.trimmed(width), imag.trimmed(width)), h^)


def _log_gamma(
    z: BigComplex, width: Int
) raises BaseError -> Tuple[_Sparse, _Sparse, Bool]:
    """Returns `ln gamma(z)`.

    Args:
        z: The argument, not a pole.
        width: The digits wanted.

    Returns:
        The two parts, and whether the value of `gamma` is the negative of what
        they say. For a real argument the imaginary part is zero.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if z.imag.is_zero():
        var real = _about(z.real.lgamma(width), width)
        var is_odd = False
        if z.real.sign:
            var below = z.real.to_integral_value(RoundingMode.ROUND_FLOOR)
            is_odd = not below.multiply(BigDecimal("0.5")).is_integer()
        return (real^, _Sparse(), is_odd)
    var log = z.lgamma(width)
    return (_about(log.real, width), _about(log.imag, width), False)


def _with_a_huge_one(
    z: BigComplex, w: BigComplex, width: Int
) raises BaseError -> _Fraction:
    """Returns `beta(z, w)` for a huge `w` and a `z` that is not huge.

    With `u` the one of `w` and `-w` that is to the right, it is
    `gamma(z) u^-z (1 + z (1 - z) / (2w) + ...)`, times
    `sin(pi (w + z)) / sin(pi w)` if that is `-w`.

    Args:
        z: One argument, not next to a small integer.
        w: The other.
        width: The digits to keep.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var out = _Fraction(width)
    var split = _without_tiny_parts(z)
    var base = split[0].copy()
    var d = _Value(split[1])
    var digits = width + max(_extent(base), 0) + 25
    var place = _Near(z)
    var is_a_pole = place.is_near and place.is_a_pole()
    var gamma: Tuple[_Sparse, _Sparse, Bool]
    var slope: _Value
    if is_a_pole:
        # `gamma(-k + d)` is `(-1)^k exp(psi(k + 1) d + ...) / (k! d)`.
        base = BigComplex(place.whole)
        d = _Value(place.rest)
        out.divide(d)
        var next = place.whole.copy_negate().add(BigDecimal.one(), digits)
        gamma = (
            _about(next.lgamma(digits), digits).negated(),
            _Sparse(),
            next.multiply(BigDecimal("0.5")).is_integer(),
        )
        slope = _psi(next, width)
    else:
        gamma = _log_gamma(base, digits)
        slope = _psi(base, width)
    if gamma[2]:
        out.multiply(_Value(BigDecimal(-1)))
    var is_left = w.real.sign and not w.real.is_zero()
    var log = _log(-w if is_left else w.copy(), digits)
    var power = log.times(_Value(-base), digits)
    var x = power.held(power.real)
    x.put_all(gamma[0])
    var y = power.held(power.imag)
    y.put_all(gamma[1])

    if is_left:
        # Only what is left over of the real parts next to integers matters.
        var near = _Near(w)
        var more = _Near(z)
        var f = _Sparse(near.rest.real)
        f.put(more.rest.real)
        var is_odd = not more.whole.multiply(BigDecimal("0.5")).is_integer()
        var most = _leading_sum(f.terms, 5)
        if most.compare_absolute(BigDecimal("0.5")) > 0:
            is_odd = not is_odd
            f.put(BigDecimal(1 if most.sign else -1))
        if is_odd:
            out.multiply(_Value(BigDecimal(-1)))
        var height = _Sparse(w.imag)
        height.put(z.imag)
        var above = _sine(f, height, width)
        var under = _sine(_Sparse(near.rest.real), _Sparse(w.imag), width)
        out.multiply(above[0])
        out.divide(under[0])
        var rise = above[1].copy()
        rise.put_all(under[1].negated())
        x.put_product(rise, _about(decimal_pi(digits + 2), digits))
    out.multiply(_exponential(x, y, width))

    var change = d.times(slope.plus(log.negated()), width)
    var far = _over(w, width)
    var half = _Value(BigDecimal("0.5"))
    var one_less = _Value(_with_one(base), _Sparse(-base.imag))
    change = change.plus(
        _Value(base).times(one_less, width).times(far, width).times(half, width)
    )
    var size = max(_extent(base), 0)
    if size + 10 > _extent(w):
        raise _undecided("BigComplex.beta()")
    var room = 0 if is_a_pole else _Near(base).room()
    _miss_the_rest(change, base, room, d, w)
    out.multiply(_one_plus(change, width))
    return out^


def _miss_the_rest(
    mut change: _Value, base: BigComplex, room: Int, d: _Value, w: BigComplex
) raises BaseError:
    """Notes what the expansion in `d` and `1 / w` leaves out.

    Args:
        change: The first terms.
        base: The argument that is not huge, without `d`.
        room: A power of ten below its distance to a pole.
        d: What it was changed by.
        w: The huge argument.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var size = max(_extent(base), 0)
    var far = min(_extent(w), -_FLOOR // 4)
    var slant = max(_slant(base, room), _slant(w, _extent(w)))
    # The square of `1 / w`.
    change.miss(3 * size + 5 - 2 * far, slant)
    if d.is_zero():
        return
    var small = max(d.size(), _FLOOR // 2)
    var low = d.held(d.imag).bound() - small + 1
    slant = max(slant, min(low, 0))
    change.miss(max(2 * (small - room) + 4, _FLOOR), slant)
    change.miss(small + 2 * size + 4 - far, slant)


def _with_one(z: BigComplex) raises BaseError -> _Sparse:
    """Returns the real part of `1 - z`.

    Args:
        z: The number.

    Returns:
        The part.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var out = _Sparse(BigDecimal.one())
    out.put(-z.real)
    return out^


def _over(w: BigComplex, width: Int) raises BaseError -> _Value:
    """Returns `1 / w`.

    Args:
        w: The number, not zero.
        width: The digits wanted.

    Returns:
        The reciprocal, whose parts are good to `width` digits of the larger.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var value = _Value(w)
    var norm = _Sparse()
    norm.put_product(value.real, value.real)
    norm.put_product(value.imag, value.imag)
    var size = BigDecimal.one().true_divide(
        _leading_sum(norm.terms, width + 5), width + 5
    )
    var out = value.conjugate().times(
        _Value(_about(size, width), _Sparse()), width
    )
    out.places -= 2 * value.places
    return out^


def _with_a_moderate_sum(
    z: BigComplex, w: BigComplex, real: _Sparse, imag: _Sparse, width: Int
) raises BaseError -> _Fraction:
    """Returns `beta(z, w)` for two huge arguments whose sum is not huge.

    It is `pi gamma(z) / (gamma(z + 1 - s) gamma(s) sin(pi w))`, where `s` is
    the sum, and the quotient of the first two is
    `z^(s - 1) (1 + s (1 - s) / (2z) + ...)`.

    Args:
        z: The argument that is not to the left of zero.
        w: The other.
        real: The real part of their exact sum, which is not a pole.
        imag: The imaginary part.
        width: The digits to keep.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var out = _Fraction(width)
    var first = _without_tiny_terms(real)
    var second = _without_tiny_terms(imag)
    var base = BigComplex(first[0], second[0])
    var near = _Near(base)
    var is_a_pole = near.is_near and near.is_a_pole()
    if is_a_pole:
        base = BigComplex(near.whole)
        first[1].put(near.rest.real)
        second[1].put(near.rest.imag)
    var d = _Value(first[1].copy(), second[1].copy())
    var digits = width + max(_extent(base), 0) + 25
    var log = _log(z, digits)
    var one_less = _Value(_with_one(base), _Sparse(-base.imag))
    var power = log.times(one_less.negated(), digits)
    var x = power.held(power.real)
    var y = power.held(power.imag)
    var slope: _Value
    if is_a_pole:
        # `1 / gamma(-k + d)` is `(-1)^k k! d exp(-psi(k + 1) d + ...)`.
        out.multiply(d)
        var next = near.whole.copy_negate().add(BigDecimal.one(), digits)
        x.put_all(_about(next.lgamma(digits), digits))
        if next.multiply(BigDecimal("0.5")).is_integer():
            out.multiply(_Value(BigDecimal(-1)))
        slope = _psi(next, width)
    else:
        var gamma = _log_gamma(base, digits)
        x.put_all(gamma[0].negated())
        y.put_all(gamma[1].negated())
        if gamma[2]:
            out.multiply(_Value(BigDecimal(-1)))
        slope = _psi(base, width)

    var turn = decimal_pi(digits + 2)
    out.multiply(_Value(_about(turn, digits), _Sparse()))
    var place = _Near(w)
    if not place.whole.multiply(BigDecimal("0.5")).is_integer():
        out.multiply(_Value(BigDecimal(-1)))
    var under = _sine(_Sparse(place.rest.real), _Sparse(w.imag), width)
    out.divide(under[0])
    x.put_product(under[1].negated(), _about(turn, digits))
    out.multiply(_exponential(x, y, width))

    var change = d.times(log.plus(slope.negated()), width)
    change = change.plus(
        _Value(base)
        .times(one_less, width)
        .times(_over(z, width), width)
        .times(_Value(BigDecimal("0.5")), width)
    )
    var size = max(_extent(base), 0)
    if size + 10 > _extent(z):
        raise _undecided("BigComplex.beta()")
    var room = 0 if is_a_pole else _Near(base).room()
    _miss_the_rest(change, base, room, d, z)
    out.multiply(_one_plus(change, width))
    return out^


def _with_tiny_parts(
    z: BigComplex, w: BigComplex, width: Int
) raises BaseError -> _Fraction:
    """Returns `beta(z, w)` for arguments that are not huge and not next to
    small integers.

    Args:
        z: One argument.
        w: The other.
        width: The digits to keep.

    Returns:
        The value.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var out = _Fraction(width)
    var first = _without_tiny_parts(z)
    var second = _without_tiny_parts(w)
    var a = first[0].copy()
    var b = second[0].copy()
    var dz = _Value(first[1])
    var dw = _Value(second[1])
    for near in [_Near(a), _Near(b)]:
        if near.is_near and near.is_a_pole():
            raise _unsupported()
    var base = BigComplex(a.real.add(b.real), a.imag.add(b.imag))
    var near = _Near(base)
    var room = _Near(a).room()
    # A power of ten below the distance of any of them to a pole.
    var closest: Int
    var change: _Value
    if near.is_near and near.is_a_pole():
        # With `a + b = -k`, `gamma(a) gamma(b)` is
        # `(-1)^(k + 1) pi / (sin(pi a) a (a + 1) ... (a + k))`.
        var steps = near.steps()
        if steps == Int.max:
            raise _unsupported()
        steps = -steps
        var rest = _Value(near.rest).plus(dz).plus(dw)
        out.multiply(rest)
        out.multiply(_Value(-product_range(2, steps)))
        out.multiply(_Value(_about(decimal_pi(width + 2), width), _Sparse()))
        out.divide(_product(a, 0, steps + 1, width))
        var place = _Near(a)
        if not place.whole.multiply(BigDecimal("0.5")).is_integer():
            out.multiply(_Value(BigDecimal(-1)))
        var under = _sine(_Sparse(place.rest.real), _Sparse(a.imag), width)
        out.divide(under[0])
        var x = _Sparse()
        x.put_product(
            under[1].negated(),
            _about(decimal_pi(width + _HUGE + 25), width + _HUGE + 23),
        )
        out.multiply(_exponential(x, _Sparse(), width))
        var opposite = BigComplex(near.whole.subtract(a.real), -a.imag)
        change = dz.times(_psi(a, width), width)
        change = change.plus(
            rest.plus(dz.negated()).times(_psi(opposite, width), width)
        )
        change = change.plus(
            rest.times(_psi(BigDecimal(steps + 1), width), width).negated()
        )
        room = min(room, _Near(opposite).room())
        closest = room
        room = 2 * (max(rest.size(), dz.size()) - room)
    else:
        out.multiply(
            _about(a.beta(width, RoundingMode.ROUND_HALF_EVEN, other=b), width)
        )
        var slope = _psi(base, width).negated()
        change = dz.times(_psi(a, width).plus(slope), width)
        change = change.plus(dw.times(_psi(b, width).plus(slope), width))
        room = min(room, _Near(b).room(), near.room())
        closest = room
        room = 2 * (max(dz.size(), dw.size()) - room)
    var slant = max(_slant(a, closest), _slant(b, closest))
    var low = max(_size(first[1].imag), _size(second[1].imag), _FLOOR // 2)
    var most = max(_extent(first[1]), _extent(second[1]), _FLOOR // 2)
    slant = max(slant, min(low - most + 1, 0))
    change.miss(max(room + 5, _FLOOR), slant)
    out.multiply(_one_plus(change, width))
    return out^


def _unsupported() -> BaseError:
    """Returns the error for arguments that no case covers.

    Returns:
        The error.
    """
    return RuntimeError(
        "BigComplex.beta(): the arguments are too large or too close to a pole"
        " for the digits of the result to be found"
    )


def _with_a_huge_sum(
    z: BigComplex, w: BigComplex
) raises BaseError -> BaseError:
    """Returns the error for two huge arguments with a huge sum `s`.

    The logarithm of the size of the value is about the real part of
    `z ln z + w ln w - s ln s`. That is nearly always far out of range.

    Args:
        z: One argument.
        w: The other.

    Returns:
        The error.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var apart = _extent(w) - _extent(z)
    if apart < 0:
        return _with_a_huge_sum(w, z)
    var total = _Value(BigDecimal())
    var width = 60
    if apart > 40:
        # `gamma(w) / gamma(w + z)` is about `w^-z`, unless `z` takes `w` over
        # the negative axis.
        if w.real.sign and _size(w.imag) < _size(z.imag) + 2:
            return _unsupported()
        var log = _log(z, width)
        log = log.plus(_log(w, width).negated())
        log = log.plus(_Value(BigDecimal(-1)))
        log.miss(25 - apart)
        total = _about(z, width).times(log, width)
        total.places -= Int128(_extent(z))
    else:
        # Terms of the size of the larger one can cancel.
        width += 2 * apart
        var sum = BigComplex(
            z.real.add(w.real, width), z.imag.add(w.imag, width)
        )
        for i in range(3):
            var x = z.copy() if i == 0 else (w.copy() if i == 1 else sum.copy())
            var term = _about(x, width).times(_log(x, width), width)
            # Of a huge number the first digits are enough.
            term.places -= Int128(_extent(z))
            total = total.plus(term.negated() if i == 2 else term.copy())
    var real = total.held(total.real)
    if real.is_known(2) and real.bound() + _extent(z) > 25:
        return _out_of_range(real.leads_negative(), "BigComplex.beta()")
    return _unsupported()


# ===----------------------------------------------------------------------=== #
# The function
# ===----------------------------------------------------------------------=== #


def _far_beta(
    z: BigComplex,
    w: BigComplex,
    zeros: Tuple[Bool, Bool],
    precision: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> BigComplex:
    """Returns `beta(z, w)` for arguments with extremely large or small parts.

    Args:
        z: One argument.
        w: The other. Neither is a pole, and one of them is not real.
        zeros: Whether the real and the imaginary part are known to be zero.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The value, each part correctly rounded.

    Raises:
        OverflowError: If a part is too large or too small to hold.
        BaseError: If the value, or the rounding of a part, could not be decided.
    """
    var digits = z.real.number_of_digits() + z.imag.number_of_digits()
    digits += w.real.number_of_digits() + w.imag.number_of_digits()
    var widest = 4 * (precision + digits) + 2500
    var width = precision + _START + 20
    var real: Optional[BigDecimal] = None
    var imag: Optional[BigDecimal] = None
    if zeros[0]:
        real = BigDecimal()
    if zeros[1]:
        imag = BigDecimal()
    var lost = Int128(1) << 100
    while True:
        var value = _fraction(z, w, width)
        var above = value.above.times(value.under.conjugate(), width)
        var under = _Sparse()
        under.put_product(value.under.real, value.under.real)
        under.put_product(value.under.imag, value.under.imag)
        var places = above.places - 2 * value.under.places
        if not real:
            real = _quotient(
                above.real, under, places, precision, rounding_mode
            )
        if not imag:
            imag = _quotient(
                above.imag, under, places, precision, rounding_mode
            )
        if Bool(real) and Bool(imag):
            return BigComplex(real.take(), imag.take())
        # What the series leave out does not depend on the width.
        var lacks = Int128(_FLOOR)
        if not real:
            lacks = Int128(above.real.missing) + places
        if not imag:
            lacks = max(lacks, Int128(above.imag.missing) + places)
        if under.missing != _COMPLETE:
            var size = max(above.real.size(), above.imag.size())
            lacks = max(lacks, Int128(under.missing) + Int128(size) + places)
        if width >= widest or lost - lacks < 10:
            raise _undecided("BigComplex.beta()")
        lost = lacks
        width = min(2 * width, widest)


def _fraction(
    z: BigComplex, w: BigComplex, width: Int
) raises BaseError -> _Fraction:
    """Returns `beta(z, w)` by the case that fits.

    Args:
        z: One argument.
        w: The other. Neither is a pole, and one of them is not real.
        width: The digits to keep.

    Returns:
        The value.

    Raises:
        OverflowError: If a part is too large or too small to hold.
        BaseError: If no case fits.
    """
    var first = _Near(z)
    var second = _Near(w)
    var m = first.steps()
    var n = second.steps()
    if m != Int.max or n != Int.max:
        # An exact integer goes first, as `gamma` can have a pole next to it.
        var takes_first = m != Int.max and (
            first.is_exact()
            or n == Int.max
            or (not second.is_exact() and abs(m) <= abs(n))
        )
        if takes_first:
            return _next_to_an_integer(m, first.rest, w, width)
        return _next_to_an_integer(n, second.rest, z, width)

    var is_huge = _extent(z) > _HUGE
    if is_huge and _extent(w) > _HUGE:
        var real = _Sparse(z.real)
        real.put(w.real)
        var imag = _Sparse(z.imag)
        imag.put(w.imag)
        if max(real.bound(), imag.bound()) > _HUGE:
            raise _with_a_huge_sum(z, w)
        if z.real.sign and not z.real.is_zero():
            return _with_a_moderate_sum(w, z, real, imag, width)
        return _with_a_moderate_sum(z, w, real, imag, width)
    if is_huge:
        return _with_a_huge_one(w, z, width)
    if _extent(w) > _HUGE:
        return _with_a_huge_one(z, w, width)
    return _with_tiny_parts(z, w, width)
