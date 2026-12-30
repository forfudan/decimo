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
  that is zero.
- If only `z + w` is zero or a negative integer, the value is zero.

Arguments with extremely large or small parts raise an error, unless one of
these gives the answer.
"""

from decimo.bigcomplex.bigcomplex import (
    BigComplex,
    _boundary_within,
    _power_of_ten,
    _rounded,
)
from decimo.bigcomplex.exponential import (
    _START,
    _check_precision,
    _signed_zero,
    _undecided,
    _widest,
)
from decimo.bigcomplex.gamma import (
    _FLOOR,
    _LARGEST_EXPONENT,
    _ROOM,
    _leading,
    _leading_sum,
    _Log,
    _log_gamma,
    _lost,
    _more_bits,
    _out_of_range,
    _size,
    _times,
    _to_decimal,
    _without_exponent,
)
from decimo.bigdecimal.arithmetics import checked_scale, true_divide_general
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigdecimal.exponential import _bits_for_digits, _settled_answer
from decimo.bigdecimal.special import GAMMA_SLACK, _tightened, product_range
import decimo.bigfloat.arithmetics as bigfloat_arithmetics
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.comparison import compare_absolute
from decimo.bigfloat.exponential import exp_at_width
from decimo.bigfloat.trigonometric import _cos_kernel, _sin_kernel
from decimo.errors import ValueError
from decimo.rounding_mode import RoundingMode


comptime _MOST_FACTORS = 64
"""The largest integer argument for which the result is worked out exactly."""

comptime _MOST_DIGITS = 100_000
"""The most digits a product that is worked out exactly may have."""

comptime _FARTHEST_EXPONENT = 1000
"""The largest exponent, up or down, of a part of an argument that goes through
the logarithms. Their width grows with it."""

comptime _GAP = 1000
"""Digits two terms of a sum may lie apart and still be added."""

comptime _SMALLEST_TERM = _FLOOR + 1_000_000_000
"""The power of ten below which a term may be a stand-in of `_times()`."""

comptime _LARGEST_SIZE = 2_400_000_000_000_000_000
"""A power of ten that is out of range for a `BigDecimal`."""


# ===----------------------------------------------------------------------=== #
# The function
# ===----------------------------------------------------------------------=== #


def beta(
    z: BigComplex, w: BigComplex, precision: Int, rounding_mode: RoundingMode
) raises -> BigComplex:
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
        Error: If an argument has an extremely large or small part, or the
            rounding of a part could not be decided.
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

    for part in [z.real.copy(), z.imag.copy(), w.real.copy(), w.imag.copy()]:
        if not part.is_zero() and abs(part.adjusted()) > _FARTHEST_EXPONENT:
            raise Error(
                "BigComplex.beta(): a part of an argument is too large or too"
                " small; exponents up to "
                + String(_FARTHEST_EXPONENT)
                + " are supported"
            )

    var sum = BigComplex(z.real.add(w.real), z.imag.add(w.imag))
    if _is_a_pole(sum):
        return BigComplex()
    var zeros = _zero_parts(z, w, sum)
    var real: Optional[BigDecimal] = None
    var imag: Optional[BigDecimal] = None
    if zeros[0]:
        real = BigDecimal()
    if zeros[1]:
        imag = BigDecimal()

    var width = precision + _START
    var widest = max(_widest(z, precision), _widest(w, precision))
    while not (Bool(real) and Bool(imag)):
        if width > widest:
            raise _undecided("BigComplex.beta()")
        var wide = _wide_beta(z, w, sum, width, 2 * widest, not real, not imag)
        if not real:
            real = _settled_answer(
                wide.real, width, GAMMA_SLACK, precision, rounding_mode
            )
        if not imag:
            imag = _settled_answer(
                wide.imag, width, GAMMA_SLACK, precision, rounding_mode
            )
        width += width - precision
    return BigComplex(real.take(), imag.take())


def _is_a_pole(z: BigComplex) raises -> Bool:
    """Returns whether `gamma(z)` is infinite.

    Args:
        z: The argument.

    Returns:
        Whether it is zero or a negative integer.

    Raises:
        Error: Propagated from the arithmetic.
    """
    if not z.imag.is_zero():
        return False
    return z.real.is_zero() or (z.real.sign and z.real.is_integer())


# ===----------------------------------------------------------------------=== #
# The logarithms
# ===----------------------------------------------------------------------=== #


def _signed_log_gamma(z: BigComplex, working: Int) raises -> _Log:
    """Returns `ln gamma(z)` on either side of the real axis or on it.

    Args:
        z: The argument, not a pole.
        working: The bits to work in.

    Returns:
        The logarithm, up to whole turns on the negative real axis.

    Raises:
        Error: Propagated from the arithmetic.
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
) raises -> BigComplex:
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
        Error: If a part is too close to zero for `most`.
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


struct _Sparse(Copyable, Movable):
    """An exact sum of decimals that may be too far apart to add up."""

    var terms: List[BigDecimal]
    """The terms. None is zero, and no two are close to each other."""

    def __init__(out self):
        """Creates an empty sum."""
        self.terms = List[BigDecimal]()

    def __init__(out self, term: BigDecimal) raises:
        """Creates a sum of one term.

        Args:
            term: The term.

        Raises:
            Error: Propagated from the arithmetic.
        """
        self.terms = List[BigDecimal]()
        self.put(term)

    def put(mut self, term: BigDecimal) raises:
        """Adds a term.

        Args:
            term: The term.

        Raises:
            Error: Propagated from the arithmetic.
        """
        var more = term.copy()
        var i = 0
        while i < len(self.terms) and not more.is_zero():
            ref held = self.terms[i]
            if (
                held.adjusted() + _GAP < -more.scale
                or more.adjusted() + _GAP < -held.scale
            ):
                i += 1
                continue
            more = more.add(self.terms.pop(i))
            i = 0
        if not more.is_zero():
            self.terms.append(more^)

    def put_product(mut self, x: Self, y: Self, negate: Bool = False) raises:
        """Adds a product of two sums.

        Args:
            x: One sum.
            y: The other.
            negate: Whether to subtract it instead.

        Raises:
            Error: Propagated from the arithmetic.
        """
        for first in x.terms:
            for second in y.terms:
                var term = _times(first, second)
                if negate:
                    term = term.copy_negate()
                self.put(term)


def _factors(z: BigComplex, w: BigComplex) raises -> Int:
    """Returns `z` if it is a positive integer small enough for the product.

    Args:
        z: One argument.
        w: The other, whose length counts too.

    Returns:
        The integer, or zero.

    Raises:
        Error: Propagated from the arithmetic.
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
) raises -> Tuple[_Sparse, _Sparse]:
    """Returns `z (z + 1) ... (z + count - 1) / 10^places` exactly.

    Args:
        z: The first factor.
        count: The number of factors, which may be zero.
        places: The power of ten, taken out of the first factor.

    Returns:
        The real and the imaginary part.

    Raises:
        Error: Propagated from the arithmetic.
    """
    var real = _Sparse(BigDecimal.one())
    var imag = _Sparse()
    var up = _Sparse(z.imag)
    if count > 0:
        real = _Sparse(_times(z.real, BigDecimal.one(), -places))
        imag = _Sparse(_times(z.imag, BigDecimal.one(), -places))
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
) raises -> BigComplex:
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
        Error: Propagated from the arithmetic.
    """
    var size = max(_size(w.real), _size(w.imag))
    if size - 1 > _LARGEST_SIZE // count:
        raise _out_of_range(True, "BigComplex.beta()")
    # For a tiny `w` its size is taken out first. The fourth power of it could
    # not be held.
    var places = min(size, 0)
    var product = _rising(w, count, places)
    var norm = _Sparse()
    norm.put_product(product[0], product[0])
    norm.put_product(product[1], product[1])
    var factorial = _Sparse(product_range(2, count - 1))
    var real = _Sparse()
    real.put_product(product[0], factorial)
    var imag = _Sparse()
    imag.put_product(product[1], factorial, negate=True)
    return BigComplex(
        _quotient(real, norm, -places, precision, rounding_mode),
        _quotient(imag, norm, -places, precision, rounding_mode),
    )


def _quotient(
    above: _Sparse,
    under: _Sparse,
    places: Int,
    precision: Int,
    rounding_mode: RoundingMode,
) raises -> BigDecimal:
    """Returns `above / under * 10^places`, correctly rounded.

    As in `_decided_sum()` of `gamma`, the side of a rounding boundary `B` that
    the quotient is on is the sign of `above - B under`. Here that is exact.

    Args:
        above: The numerator.
        under: The denominator, positive.
        places: A power of ten to multiply by.
        precision: The significant digits.
        rounding_mode: How to round.

    Returns:
        The quotient.

    Raises:
        OverflowError: If the quotient is too large or too small to hold.
        Error: If the side depends on a term too small to hold.
    """
    if len(above.terms) == 0:
        return BigDecimal()
    var width = precision + _START
    var top = _leading_sum(above.terms, width + 3)
    var bottom = _leading_sum(under.terms, width + 3)
    # The power of ten is left out until the end, as it can be out of range.
    var power = top.adjusted() - bottom.adjusted()
    var wide = true_divide_general(
        _without_exponent(top), _without_exponent(bottom), width + 3
    )
    var reach = _power_of_ten(wide.adjusted() - width + 2)
    var low = wide.subtract(reach)
    var boundary = _boundary_within(
        low, wide.add(reach), precision, rounding_mode
    )
    var answer: BigDecimal
    if not boundary:
        answer = _rounded(low, precision, rounding_mode)
    else:
        var edge = boundary.take()
        var side = _side(above, under, edge, power)
        if not side.is_zero():
            if side.adjusted() < _SMALLEST_TERM:
                raise _undecided("BigComplex.beta()")
            var hair = _power_of_ten(edge.adjusted() - width - 5)
            edge = edge.subtract(hair) if side.sign else edge.add(hair)
        answer = _rounded(edge, precision, rounding_mode)
    var short = _tightened(answer)
    if (
        short.number_of_digits() < precision
        and _side(above, under, short, power).is_zero()
    ):
        # No trailing zeros in an exact result, like that of a division.
        answer = short^
    answer.scale = checked_scale(
        answer.scale - power - places, "BigComplex.beta()"
    )
    return answer^


def _side(
    above: _Sparse, under: _Sparse, value: BigDecimal, power: Int
) raises -> BigDecimal:
    """Returns `above / 10^power - value * under` to one digit.

    Args:
        above: The numerator.
        under: The denominator, positive.
        value: What to compare the quotient with.
        power: A power of ten that the numerator is divided by.

    Returns:
        The difference, which has the right sign, and is zero only if it is
        exactly that.

    Raises:
        Error: Propagated from the arithmetic.
    """
    var rest = _Sparse()
    for term in above.terms:
        rest.put(_times(term, BigDecimal.one(), -power))
    for term in under.terms:
        rest.put(_times(value, term).copy_negate())
    return _leading_sum(rest.terms, 1)


def _zero_parts(
    z: BigComplex, w: BigComplex, sum: BigComplex
) raises -> Tuple[Bool, Bool]:
    """Returns which parts of `beta(z, w)` are exactly zero.

    With `w = conj(z) + k`, the value is `|gamma(z)|^2 / gamma(z + w)`, which is
    real, times the rising product of `k` factors from `conj(z)`.

    Args:
        z: One argument.
        w: The other.
        sum: Their exact sum.

    Returns:
        Whether the real and whether the imaginary part is zero.

    Raises:
        Error: Propagated from the arithmetic.
    """
    if not sum.imag.is_zero():
        return (False, False)
    var apart = w.real.subtract(z.real)
    if apart.sign and not apart.is_zero():
        return _zero_parts(w, z, sum)
    if not apart.is_integer():
        return (False, False)
    if sum.real == BigDecimal.one():
        # The real parts of the factors are symmetric around zero, so two at a
        # time have a real product. One factor is left over if `k` is odd.
        var is_odd = not apart.multiply(BigDecimal("0.5")).is_integer()
        return (is_odd, not is_odd)
    if apart > BigDecimal(_MOST_DIGITS):
        return (False, False)
    var count = Int(apart)
    if not _is_short(z, count):
        return (False, False)
    var product = _rising(z.conjugate(), count)
    return (len(product[0].terms) == 0, len(product[1].terms) == 0)
