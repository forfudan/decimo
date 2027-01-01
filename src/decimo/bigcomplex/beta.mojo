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

"""Implements the beta function of two `BigComplex` values.

    beta(z, w) = gamma(z) gamma(w) / gamma(z + w)

comes from the logarithms of the three gammas. Each part is correctly rounded
on its own, by working it out wider until the rounding is decided.

No width does that for a part that is exactly a short number, so those are
recognized first:

- For a positive integer `n`, `beta(n, w)` is
  `(n - 1)! / (w (w + 1) ... (w + n - 1))`, and both parts are rational.
- If `w` is `conj(z) + k` for a whole `k`, then `beta(z, w)` is a real number
  times `conj(z) (conj(z) + 1) ... (conj(z) + k - 1)`, which can have a part
  that is zero. So can the product above for an `n` too large to multiply out.
- If only `z + w` is zero or a negative integer, the value is zero.

Arguments with extremely large or small parts go to `far_beta.mojo`, unless one
of them is an integer small enough for the first of these.
"""

from decimo.bigcomplex.bigcomplex import BigComplex
from decimo.bigcomplex.exponential import (
    _START,
    _check_precision,
    _signed_zero,
    _undecided,
    _widest,
)
from decimo.bigcomplex.far_beta import _far_beta
from decimo.bigcomplex.gamma import (
    _LARGEST_EXPONENT,
    _ROOM,
    _leading,
    _Log,
    _log_gamma,
    _lost,
    _more_bits,
    _out_of_range,
    _size,
    _to_decimal,
)
from decimo.bigcomplex.sparse import _quotient, _Sparse
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigdecimal.exponential import _bits_for_digits, _settled_answer
from decimo.bigdecimal.special import GAMMA_SLACK, product_range
import decimo.bigfloat.arithmetics as bigfloat_arithmetics
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.comparison import compare_absolute
from decimo.bigfloat.exponential import exp_at_width
from decimo.bigfloat.trigonometric import _cos_kernel, _sin_kernel
from decimo.errors import BaseError, ValueError
from decimo.rounding_mode import RoundingMode


comptime _MOST_FACTORS = 64
"""The largest integer argument for which the result is worked out exactly."""

comptime _MOST_DIGITS = 100_000
"""The most digits a product that is worked out exactly may have."""

comptime _FARTHEST_EXPONENT = 1000
"""The largest exponent, up or down, of a part of an argument that goes through
the logarithms. Their width grows with it."""

comptime _PRIME = (1 << 61) - 1
"""A prime. A product that is not zero modulo it is not zero."""

comptime _LARGEST_SIZE = 2_400_000_000_000_000_000
"""A power of ten that is out of range for a `BigDecimal`."""


# ===----------------------------------------------------------------------=== #
# The function
# ===----------------------------------------------------------------------=== #


def beta(
    z: BigComplex, w: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns the beta function, each part correctly rounded.

    A part that is exactly zero is `0`. Only for two real arguments whose
    imaginary parts are both `-0` it is `-0`.

    Args:
        z: One argument.
        w: The other.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The value.

    Raises:
        ValueError: If an argument is zero or a negative integer and the value
            is not finite, or the precision is not positive.
        OverflowError: If a part is too large or too small to hold.
        BaseError: If an argument has an extremely large or small part and the
            digits of the value could not be found, or the rounding of a part
            could not be decided.
    """
    _check_precision(precision, "BigComplex.beta()")
    if z.imag.is_zero() and w.imag.is_zero():
        return BigComplex(
            z.real.beta(
                other=w.real, precision=precision, rounding_mode=rounding_mode
            ),
            _signed_zero(z.imag.sign and w.imag.sign),
        )
    # The other argument is not real, so nothing cancels the pole.
    if _is_a_pole(z) or _is_a_pole(w):
        raise ValueError(
            message=(
                "BigComplex.beta() is not defined for zero or a negative"
                " integer and a value that is not real."
            ),
            function="BigComplex.beta()",
        )

    var count = _factors(z, w)
    if count > 0:
        return _over_a_product(w, count, precision, rounding_mode)
    count = _factors(w, z)
    if count > 0:
        return _over_a_product(z, count, precision, rounding_mode)

    if _sum_is_a_pole(z, w):
        return BigComplex()
    var farthest = 0
    for part in [z.real.copy(), z.imag.copy(), w.real.copy(), w.imag.copy()]:
        if not part.is_zero():
            farthest = max(farthest, abs(part.adjusted()))
    if farthest > _FARTHEST_EXPONENT:
        return _far_beta(z, w, _far_zero_parts(z, w), precision, rounding_mode)

    var sum = BigComplex(z.real.add(w.real), z.imag.add(w.imag))
    var zeros = _zero_parts(z, w, sum)
    var real: Optional[BigDecimal] = None
    var imag: Optional[BigDecimal] = None
    if zeros[0]:
        real = BigDecimal()
    if zeros[1]:
        imag = BigDecimal()

    var width = precision + _START
    # Next to a pole or far out, a part can lie a few times as many digits from
    # a boundary as the largest exponent.
    var widest = (
        max(_widest(z, precision), _widest(w, precision)) + 5 * farthest
    )
    while not (Bool(real) and Bool(imag)):
        var wide = _wide_beta(z, w, sum, width, 2 * widest, not real, not imag)
        if not real:
            real = _settled_answer(
                wide.real, width, GAMMA_SLACK, precision, rounding_mode
            )
        if not imag:
            imag = _settled_answer(
                wide.imag, width, GAMMA_SLACK, precision, rounding_mode
            )
        if width >= widest and not (Bool(real) and Bool(imag)):
            raise _undecided("BigComplex.beta()")
        width = min(2 * width - precision, widest)
    return BigComplex(real.take(), imag.take())


def _is_a_pole(z: BigComplex) raises BaseError -> Bool:
    """Returns whether `gamma(z)` is infinite.

    Args:
        z: The argument.

    Returns:
        Whether it is zero or a negative integer.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if not z.imag.is_zero():
        return False
    return z.real.is_zero() or (z.real.sign and z.real.is_integer())


def _sum_is_a_pole(z: BigComplex, w: BigComplex) raises BaseError -> Bool:
    """Returns whether `gamma(z + w)` is infinite.

    Args:
        z: One argument.
        w: The other.

    Returns:
        Whether the sum is zero or a negative integer.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if z.imag != -w.imag:
        return False
    var real = _Sparse(z.real)
    real.put(w.real)
    for term in real.terms:
        if not term.is_integer():
            return False
    return len(real.terms) == 0 or real.leads_negative()


def _far_zero_parts(
    z: BigComplex, w: BigComplex
) raises BaseError -> Tuple[Bool, Bool]:
    """Returns which parts are known to be zero for extreme arguments.

    Args:
        z: One argument.
        w: The other.

    Returns:
        Whether the real and whether the imaginary part is zero.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if not z.imag.is_zero() and not w.imag.is_zero() and z.imag != -w.imag:
        return (False, False)
    for part in [z.real.copy(), w.real.copy()]:
        if part.is_zero() or abs(part.adjusted()) <= _MOST_DIGITS:
            continue
        # The numbers are too long to write out for the general rule.
        if z.imag.is_zero() or w.imag.is_zero():
            return (False, False)
        if z.real.scale == w.real.scale and z.real == w.real:
            return (False, True)
        # For a sum of one, an odd number of factors is symmetric around zero.
        return (_add_up_to_one(z.real, w.real), False)
    var sum = BigComplex(z.real.add(w.real))
    if z.imag.is_zero() or w.imag.is_zero():
        sum.imag = BigDecimal.one()
    return _zero_parts(z, w, sum)


def _add_up_to_one(x: BigDecimal, y: BigDecimal) raises BaseError -> Bool:
    """Returns whether two extreme numbers are integers with a sum of one.

    Args:
        x: One number.
        y: The other.

    Returns:
        Whether they are. Also `False` if they are too long to add up.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if x.is_zero() or y.is_zero() or x.sign == y.sign:
        return False
    # An integer next to a larger one of the other sign has all its digits.
    if x.adjusted() < 0 or x.scale > 0 or y.scale > 0:
        return False
    if max(x.adjusted(), y.adjusted()) > 10 * _MOST_DIGITS:
        return False
    return x.add(y) == BigDecimal.one()


# ===----------------------------------------------------------------------=== #
# The logarithms
# ===----------------------------------------------------------------------=== #


def _signed_log_gamma(z: BigComplex, working: Int) raises BaseError -> _Log:
    """Returns `ln gamma(z)` on either side of the real axis or on it.

    Args:
        z: The argument, not a pole.
        working: The bits to work in.

    Returns:
        The logarithm, up to whole turns on the negative real axis.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var log = _log_gamma(z.real, abs(z.imag), working)
    if z.imag.sign:
        log.imag = -log.imag
    return log^


def _wide_beta(
    z: BigComplex,
    w: BigComplex,
    sum: BigComplex,
    width: Int,
    most: Int,
    want_real: Bool,
    want_imag: Bool,
) raises BaseError -> BigComplex:
    """Returns `beta(z, w)` with each part within `GAMMA_SLACK` units.

    The parts are `e^x cos(y)` and `e^x sin(y)`, as in `_wide_gamma()` of
    `gamma`. Bits lost in the sum of the logarithms, or to a small sine or
    cosine, show only afterwards. All of it is then done again with as many
    more.

    Args:
        z: One argument.
        w: The other.
        sum: Their exact sum. None of the three is a pole.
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
    var target = _bits_for_digits(width)
    var extra = 0
    while True:
        var working = target + extra
        var first = _signed_log_gamma(z, working)
        var second = _signed_log_gamma(w, working)
        var under = _signed_log_gamma(sum, working)
        var x = bigfloat_arithmetics.subtract(
            bigfloat_arithmetics.add(first.real, second.real, working),
            under.real,
            working,
        )
        var y = bigfloat_arithmetics.subtract(
            bigfloat_arithmetics.add(first.imag, second.imag, working),
            under.imag,
            working,
        )
        var top = max(first.top, second.top, under.top) + 2
        if (
            _leading(x) >= 62
            and _leading(x) > top - working + 8
            and compare_absolute(x, BigFloat.from_int(_LARGEST_EXPONENT, 64))
            > 0
        ):
            raise _out_of_range(x.sign, "BigComplex.beta()")
        var needed = top
        var cosine = BigFloat.zero(1)
        var sine = BigFloat.zero(1)
        if top <= extra + _ROOM:
            if want_real:
                cosine = _cos_kernel(y, target)
                needed = max(needed, _lost(top, cosine, working))
            if want_imag:
                sine = _sin_kernel(y, target)
                needed = max(needed, _lost(top, sine, working))
        if needed > extra + _ROOM:
            extra = _more_bits(
                needed,
                extra,
                target,
                _bits_for_digits(most) + top,
                "BigComplex.beta()",
            )
            continue
        var size = exp_at_width(x, target)
        return BigComplex(
            _to_decimal(
                bigfloat_arithmetics.multiply(size, cosine, target), width
            ),
            _to_decimal(
                bigfloat_arithmetics.multiply(size, sine, target), width
            ),
        )


# ===----------------------------------------------------------------------=== #
# The exact results
# ===----------------------------------------------------------------------=== #


def _factors(z: BigComplex, w: BigComplex) raises BaseError -> Int:
    """Returns `z` if it is a positive integer small enough for the product.

    Args:
        z: One argument.
        w: The other, whose length counts too.

    Returns:
        The integer, or zero.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if (
        not z.imag.is_zero()
        or z.real.sign
        or z.real.is_zero()
        or z.real.adjusted() > 1
        or not z.real.is_integer()
    ):
        return 0
    var count = Int(z.real)
    return count if count <= _MOST_FACTORS and _is_short(w, count) else 0


def _is_short(z: BigComplex, count: Int) -> Bool:
    """Returns whether a product of `count` factors is worth working out.

    Args:
        z: The first factor.
        count: The number of factors.

    Returns:
        Whether it is.
    """
    var digits = z.real.number_of_digits() + z.imag.number_of_digits()
    return digits * count <= _MOST_DIGITS


def _rising(
    z: BigComplex, count: Int, places: Int = 0
) raises BaseError -> Tuple[_Sparse, _Sparse]:
    """Returns `z (z + 1) ... (z + count - 1) / 10^places` exactly.

    Args:
        z: The first factor.
        count: The number of factors, which may be zero.
        places: The power of ten, taken out of the first factor.

    Returns:
        The real and the imaginary part.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var real = _Sparse(BigDecimal.one())
    var imag = _Sparse()
    var up = _Sparse(z.imag)
    if count > 0:
        real = _Sparse()
        real.put_times(z.real, BigDecimal.one(), -places)
        imag = _Sparse()
        imag.put_times(z.imag, BigDecimal.one(), -places)
    for k in range(1, count):
        var across = _Sparse(z.real)
        across.put(BigDecimal(k))
        var next_real = _Sparse()
        next_real.put_product(real, across)
        next_real.put_product(imag, up, negate=True)
        var next_imag = _Sparse()
        next_imag.put_product(real, up)
        next_imag.put_product(imag, across)
        real = next_real^
        imag = next_imag^
    return (real^, imag^)


def _over_a_product(
    w: BigComplex, count: Int, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigComplex:
    """Returns `beta(n, w)` for a positive integer `n`.

    Args:
        w: The other argument, not real.
        count: The integer.
        precision: The significant digits of each part.
        rounding_mode: How to round.

    Returns:
        The value.

    Raises:
        OverflowError: If a part is too large or too small to hold.
        BaseError: Propagated from the arithmetic.
    """
    var size = max(_size(w.real), _size(w.imag))
    if size - 1 > _LARGEST_SIZE // count:
        raise _out_of_range(True, "BigComplex.beta()")
    # For a tiny `w` its size is taken out first. The fourth power of it could
    # not be held.
    var places = min(size, 0)
    var product = _rising(w, count, places)
    # The square of the product, one factor at a time. That takes fewer steps
    # than squaring both parts if they have many terms.
    var norm = _Sparse(BigDecimal.one())
    for k in range(count):
        var across = _Sparse(w.real)
        across.put(BigDecimal(k))
        var out = -places if k == 0 else 0
        var scaled = _Sparse()
        for term in across.terms:
            scaled.put_times(term, BigDecimal.one(), out)
        var up = _Sparse()
        up.put_times(w.imag, BigDecimal.one(), out)
        var factor = _Sparse()
        factor.put_product(scaled, scaled)
        factor.put_product(up, up)
        var next = _Sparse()
        next.put_product(norm, factor)
        norm = next^
    var factorial = _Sparse(product_range(2, count - 1))
    var real = _Sparse()
    real.put_product(product[0], factorial)
    var imag = _Sparse()
    imag.put_product(product[1], factorial, negate=True)
    # What was left out can hide that a part is zero, but not this case of it.
    if w.real == BigDecimal(1 - count).multiply(BigDecimal("0.5")):
        if count % 2 == 1:
            real = _Sparse()
        else:
            imag = _Sparse()
    var out = -Int128(places)
    var x = _quotient(real, norm, out, precision, rounding_mode)
    var y = _quotient(imag, norm, out, precision, rounding_mode)
    if not x or not y:
        raise _undecided("BigComplex.beta()")
    return BigComplex(x.take(), y.take())


def _zero_parts(
    z: BigComplex, w: BigComplex, sum: BigComplex
) raises BaseError -> Tuple[Bool, Bool]:
    """Returns which parts of `beta(z, w)` are exactly zero.

    With `w = conj(z) + k`, the value is `|gamma(z)|^2 / gamma(z + w)`, which is
    real, times the rising product of `k` factors from `conj(z)`. With a
    positive integer `z` it is a real number over the product of `z` factors
    from `w`, so it has the parts of the conjugate of that.

    Args:
        z: One argument.
        w: The other.
        sum: Their exact sum.

    Returns:
        Whether the real and whether the imaginary part is zero.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if z.imag.is_zero():
        return _zeros_of_rising(w, z.real)
    if w.imag.is_zero():
        return _zeros_of_rising(z, w.real)
    if not sum.imag.is_zero():
        return (False, False)
    var apart = w.real.subtract(z.real)
    if apart.sign:
        return _zeros_of_rising(w, -apart)
    return _zeros_of_rising(z, apart)


def _zeros_of_rising(
    z: BigComplex, factors: BigDecimal
) raises BaseError -> Tuple[Bool, Bool]:
    """Returns which parts of `z (z + 1) ... (z + factors - 1)` are zero.

    Args:
        z: The first factor, not real.
        factors: The number of factors. If it is negative or not whole, nothing
            is zero.

    Returns:
        Whether the real and whether the imaginary part is zero.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if not factors.is_integer() or (factors.sign and not factors.is_zero()):
        return (False, False)
    if z.real.add(z.real).add(factors) == BigDecimal.one():
        # The real parts of the factors are symmetric around zero, so two at a
        # time have a real product. One factor is left over if there is an odd
        # number of them.
        var is_odd = not factors.multiply(BigDecimal("0.5")).is_integer()
        return (is_odd, not is_odd)
    if factors > BigDecimal(_MOST_DIGITS):
        return (False, False)
    var count = Int(factors)
    # The product modulo a prime is quick, and settles nearly all of them.
    var a = _modulo_prime(z.real)
    var b = _modulo_prime(z.imag)
    var real = UInt64(1)
    var imag = UInt64(0)
    for _ in range(count):
        var next_real = _add_modulo(
            _multiply_modulo(real, a),
            UInt64(_PRIME) - _multiply_modulo(imag, b),
        )
        imag = _add_modulo(_multiply_modulo(real, b), _multiply_modulo(imag, a))
        real = next_real
        a = _add_modulo(a, 1)
    if (real != 0 and imag != 0) or not _is_short(z, count):
        return (False, False)
    var product = _rising(z, count)
    return (len(product[0].terms) == 0, len(product[1].terms) == 0)


def _add_modulo(x: UInt64, y: UInt64) -> UInt64:
    """Returns `x + y` modulo `_PRIME`.

    Args:
        x: One term, no more than the prime.
        y: The other, no more than the prime.

    Returns:
        The sum, below the prime.
    """
    return (x + y) % UInt64(_PRIME)


def _multiply_modulo(x: UInt64, y: UInt64) -> UInt64:
    """Returns `x * y` modulo `_PRIME`.

    Args:
        x: One factor, below the prime.
        y: The other, below the prime.

    Returns:
        The product, below the prime.
    """
    var product = UInt128(x) * UInt128(y)
    # `2^61` is one modulo the prime.
    return _add_modulo(UInt64(product & UInt128(_PRIME)), UInt64(product >> 61))


def _modulo_prime(x: BigDecimal) -> UInt64:
    """Returns a decimal modulo `_PRIME`, with `1/10` as the inverse of ten.

    Args:
        x: The value.

    Returns:
        The residue.
    """
    var residue = UInt64(0)
    for i in reversed(range(len(x.coefficient.words))):
        residue = _add_modulo(
            _multiply_modulo(residue, 1_000_000_000),
            UInt64(x.coefficient.words[i]),
        )
    # The powers of ten repeat after `_PRIME - 1` of them.
    var power = (-(x.scale % (_PRIME - 1))) % (_PRIME - 1)
    var square = UInt64(10)
    while power > 0:
        if power & 1 == 1:
            residue = _multiply_modulo(residue, square)
        square = _multiply_modulo(square, square)
        power >>= 1
    if x.sign and residue != 0:
        residue = UInt64(_PRIME) - residue
    return residue
