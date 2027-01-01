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

"""Implements sums of decimals that are too far apart to add up."""

from decimo.bigcomplex.bigcomplex import (
    _boundary_within,
    _power_of_ten,
    _rounded,
)
from decimo.bigcomplex.exponential import _START
from decimo.bigcomplex.gamma import (
    _FLOOR,
    _leading_sum,
    _out_of_range,
    _without_exponent,
)
from decimo.bigdecimal.arithmetics import checked_scale, true_divide_general
from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.bigdecimal.special import _tightened
from decimo.errors import BaseError
from decimo.rounding_mode import RoundingMode


comptime _GAP = 1000
"""Digits two terms of a sum may lie apart and still be added."""

comptime _MOST_TERMS = 24
"""The most terms that `trimmed()` keeps."""

comptime _COMPLETE = Int.min
"""Says that a `_Sparse` sum lacks nothing."""


struct _Sparse(Copyable, Movable):
    """An exact sum of decimals that may be too far apart to add up."""

    var terms: List[BigDecimal]
    """The terms, from the smallest. None is zero, and no two are close to each
    other."""

    var missing: Int
    """A power of ten above everything that was too small to hold and left out,
    or `_COMPLETE`."""

    def __init__(out self):
        """Creates an empty sum."""
        self.terms = List[BigDecimal]()
        self.missing = _COMPLETE

    def __init__(out self, term: BigDecimal) raises BaseError:
        """Creates a sum of one term.

        Args:
            term: The term.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        self.terms = List[BigDecimal]()
        self.missing = _COMPLETE
        self.put(term)

    def put(mut self, term: BigDecimal) raises BaseError:
        """Adds a term.

        Args:
            term: The term.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        var more = term.copy()
        while not more.is_zero():
            # The first held term that is not far below the new one.
            var low = 0
            var high = len(self.terms)
            while low < high:
                var middle = (low + high) // 2
                if self.terms[middle].adjusted() + _GAP < -more.scale:
                    low = middle + 1
                else:
                    high = middle
            if (
                low == len(self.terms)
                or more.adjusted() + _GAP < -self.terms[low].scale
            ):
                self.terms.insert(low, more^)
                return
            more = more.add(self.terms.pop(low))

    def put_times(
        mut self, x: BigDecimal, y: BigDecimal, places: Int = 0
    ) raises BaseError:
        """Adds `x * y * 10^places`, or leaves it out if it is below
        `10^_FLOOR`.

        Args:
            x: One factor.
            y: The other.
            places: A power of ten.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        if x.is_zero() or y.is_zero():
            return
        # The sum of three exponents may not fit in an `Int`.
        var exponent = (
            Int128(x.adjusted()) + Int128(y.adjusted()) + Int128(places)
        )
        if exponent < Int128(_FLOOR):
            self.missing = max(self.missing, _FLOOR + 8)
            return
        self.put(
            BigDecimal(
                x.coefficient * y.coefficient,
                x.scale + y.scale - places,
                x.sign != y.sign,
            )
        )

    def size(self) -> Int:
        """Returns a power of ten that the held terms add up to less than.

        Returns:
            The power, or `_FLOOR` without any terms.
        """
        if len(self.terms) == 0:
            return _FLOOR
        return self.terms[len(self.terms) - 1].adjusted() + 2

    def miss(mut self, size: Int, missing: Int):
        """Notes that a sum with something missing was multiplied and added.

        Args:
            size: A power of ten above what it was multiplied by.
            missing: A power of ten above what it lacks, or `_COMPLETE`.
        """
        if missing == _COMPLETE:
            return
        var product = max(Int128(missing) + Int128(size), Int128(_FLOOR))
        self.missing = max(self.missing, Int(product) + 2)

    def put_product(
        mut self, x: Self, y: Self, negate: Bool = False
    ) raises BaseError:
        """Adds a product of two sums.

        Args:
            x: One sum.
            y: The other.
            negate: Whether to subtract it instead.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        for term in x.terms:
            var first = term.copy_negate() if negate else term.copy()
            for second in y.terms:
                self.put_times(first, second)
        self.miss(x.size(), y.missing)
        self.miss(y.size(), x.missing)
        if x.missing != _COMPLETE:
            self.miss(x.missing, y.missing)

    def put_all(mut self, other: Self) raises BaseError:
        """Adds another sum.

        Args:
            other: The sum.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        for term in other.terms:
            self.put(term)
        self.missing = max(self.missing, other.missing)
        if self.missing != _COMPLETE:
            self.missing += 1

    def negated(self) raises BaseError -> Self:
        """Returns the sum with the other sign.

        Returns:
            The sum.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        var out = self.copy()
        for i in range(len(out.terms)):
            out.terms[i] = out.terms[i].copy_negate()
        return out^

    def is_zero(self) -> Bool:
        """Returns whether the sum is exactly zero.

        Returns:
            Whether it is.
        """
        return len(self.terms) == 0 and self.missing == _COMPLETE

    def leads_negative(self) -> Bool:
        """Returns the sign of the largest term.

        Returns:
            Whether there is one and it is negative.
        """
        return len(self.terms) > 0 and self.terms[len(self.terms) - 1].sign

    def bound(self) -> Int:
        """Returns a power of ten that the sum is below, with what it lacks.

        Returns:
            The power, or `_FLOOR` if that is larger.
        """
        return max(self.size(), self.missing)

    def shifted(self, places: Int) raises BaseError -> Self:
        """Returns the sum times a power of ten.

        Args:
            places: The power.

        Returns:
            The product, without the terms that would be below `10^_FLOOR`.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        var out = Self()
        for term in self.terms:
            out.put_times(term, BigDecimal.one(), places)
        if self.missing != _COMPLETE:
            var missing = Int128(self.missing) + Int128(places)
            out.missing = max(out.missing, Int(max(missing, Int128(_FLOOR))))
        return out^

    def trimmed(self, width: Int) raises BaseError -> Self:
        """Returns the sum without the digits that are not worth keeping.

        A term of up to `width` digits stays as it is, however far it is from
        the next. A longer one is rounded, and everything below it goes.

        Args:
            width: The digits.

        Returns:
            The sum, which says what it lacks.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        var out = Self()
        out.missing = self.missing
        for i in reversed(range(len(self.terms))):
            ref term = self.terms[i]
            if len(out.terms) == _MOST_TERMS or term.adjusted() < out.missing:
                out.missing = max(out.missing, term.adjusted() + 2)
                break
            var digits = width
            if out.missing != _COMPLETE:
                digits = min(digits, term.adjusted() - out.missing + 3)
            if term.number_of_digits() > digits:
                out.missing = max(out.missing, term.adjusted() - digits + 2)
                # The exponent may be out of range for the rounding itself.
                var bare = _without_exponent(term)
                var short = _rounded(bare, digits, RoundingMode.ROUND_HALF_EVEN)
                short.scale += term.scale - bare.scale
                out.terms.insert(0, short^)
                break
            out.terms.insert(0, term.copy())
        return out^

    def is_known(self, digits: Int) -> Bool:
        """Returns whether what is missing cannot change the leading digits.

        Args:
            digits: The number of digits.

        Returns:
            Whether it cannot.
        """
        if self.missing == _COMPLETE:
            return True
        return (
            len(self.terms) > 0
            and self.terms[len(self.terms) - 1].adjusted() - digits - 2
            >= self.missing
        )


def _quotient(
    above: _Sparse,
    under: _Sparse,
    places: Int128,
    precision: Int,
    rounding_mode: RoundingMode,
) raises BaseError -> Optional[BigDecimal]:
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
        The quotient, or `None` if it depends on what one of the two lacks.

    Raises:
        OverflowError: If the quotient is too large or too small to hold.
        BaseError: Propagated from the arithmetic.
    """
    if len(above.terms) == 0 and above.missing == _COMPLETE:
        return BigDecimal()
    if not above.is_known(precision + _START + 6) or not under.is_known(
        precision + _START + 6
    ):
        return None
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
        var rest = _difference(above, under, edge, power)
        if not rest.is_known(1):
            return None
        var side = _leading_sum(rest.terms, 1)
        if not side.is_zero():
            var hair = _power_of_ten(edge.adjusted() - width - 5)
            edge = edge.subtract(hair) if side.sign else edge.add(hair)
        answer = _rounded(edge, precision, rounding_mode)
    var short = _tightened(answer)
    if (
        short.number_of_digits() < precision
        and wide.subtract(short).compare_absolute(reach) <= 0
    ):
        var rest = _difference(above, under, short, power)
        if len(rest.terms) == 0 and rest.missing == _COMPLETE:
            # No trailing zeros in an exact result, like that of a division.
            answer = short^
    # The sum of the three may not fit in an `Int`.
    var scale = Int128(answer.scale) - Int128(power) - places
    if abs(scale) > Int128(1 << 62):
        raise _out_of_range(scale > 0, "BigComplex.beta()")
    answer.scale = checked_scale(Int(scale), "BigComplex.beta()")
    return answer^


def _difference(
    above: _Sparse, under: _Sparse, value: BigDecimal, power: Int
) raises BaseError -> _Sparse:
    """Returns `above / 10^power - value * under`.

    Args:
        above: The numerator.
        under: The denominator, positive.
        value: What to compare the quotient with.
        power: A power of ten that the numerator is divided by.

    Returns:
        The difference.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var rest = _Sparse()
    for term in above.terms:
        rest.put_times(term, BigDecimal.one(), -power)
    rest.miss(-power, above.missing)
    rest.put_product(_Sparse(value), under, negate=True)
    return rest^
