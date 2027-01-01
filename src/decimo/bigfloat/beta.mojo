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


"""The beta function.

    beta(a, b) = gamma(a) gamma(b) / gamma(a + b)

For two positive arguments the kernel takes the three gammas, or, once an
argument is large, Stirling's series for all of them at once, where the large
parts cancel on paper. A negative argument is reflected first, so that no
gamma is ever taken left of zero.

Many results are rational: `beta(n, b)` is `(n - 1)! / (b (b + 1) ... (b + n -
1))` for a positive integer `n`. Others are extremely close to a rational,
because an argument is close to an integer or very large. The loop that
decides a rounding cannot settle on either, so both kinds are recognized
first. They are described by an exact fraction and the side the value is on.

Everything here takes the arguments as an integer times a power of a radix, two
for `BigFloat` and ten for `BigDecimal`, so that both share it.
"""

from std.bit import bit_width

import decimo.bigfloat.arithmetics as bigfloat_arithmetics
from decimo.bigfloat.bigfloat import BigFloat
from decimo.bigfloat.constants import pi
from decimo.bigfloat.conversion import from_decimal_parts
from decimo.bigfloat.exponential import (
    atanh_at_width,
    exp_at_width,
    ln_at_width,
    round_by_deciding_at_two,
    sqrt,
)
from decimo.bigfloat.gamma import (
    _is_odd,
    _pi_over_sine,
    _stirling_sum,
    digamma_at_width,
    gamma_at_width,
)
from decimo.bigfloat.rounding import (
    checked_precision,
    guard_bits,
    leading_bit_position,
    rounded_beside,
    tightened,
)
from decimo.bigint.bigint import BigInt
from decimo.bigint.special import product_range
from decimo.errors import BaseError, OverflowError
from decimo.rounding_mode import RoundingMode


comptime BETA_SLACK = 4
"""Units in the last place the kernel may be off by.

It works with enough extra bits that its own steps cost less than one unit,
and rounds once at the end.
"""

comptime _LARGE_LEADING_BIT = 40
"""The leading bit from which Stirling's series is used for all gammas at once.

Below it, no gamma is too large for the exponent range. Above it, an argument is
large enough for the series at any width that can be asked for.
"""

comptime _LARGEST_PRODUCT = 1 << 22
"""The bits an exact fraction may take before it is not worth building.
"""


# ===----------------------------------------------------------------------=== #
# An argument, exactly
# ===----------------------------------------------------------------------=== #


struct Scaled[radix: Int](Copyable, Movable):
    """The number `value * radix^exponent`, exactly.

    Parameters:
        radix: Two or ten.
    """

    var value: BigInt
    """The digits, with the sign."""
    var exponent: Int
    """The power of the radix. Never negative for an integer that is tight."""

    def __init__(out self, var value: BigInt, exponent: Int):
        """Keeps the two parts.

        Args:
            value: The digits, with the sign.
            exponent: The power of the radix.
        """
        self.value = value^
        self.exponent = exponent

    def is_zero(self) -> Bool:
        """Whether this is zero.

        Returns:
            True when it is.
        """
        return self.value.is_zero()

    def to_float(self, bits: Int) raises BaseError -> BigFloat:
        """The nearest float.

        Args:
            bits: The bits it keeps.

        Returns:
            The float.

        Raises:
            BaseError: Propagated from the conversion.
        """
        if self.value.is_zero():
            return BigFloat.zero(bits)
        comptime if Self.radix == 2:
            return BigFloat.from_rounded_parts(
                abs(self.value), self.exponent, bits, self.value.is_negative()
            )
        else:
            var parts = from_decimal_parts(
                abs(self.value),
                self.exponent,
                bits,
                self.value.is_negative(),
                RoundingMode.ROUND_HALF_EVEN,
            )
            return BigFloat(
                significand=parts[0],
                exponent=parts[1],
                precision=bits,
                sign=self.value.is_negative(),
            )

    def plus(self, other: Self) raises BaseError -> Optional[Self]:
        """The exact sum, if it is not too long to build.

        Args:
            other: What to add.

        Returns:
            The sum, or nothing when the exponents are too far apart.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        if self.is_zero():
            return other.copy()
        if other.is_zero():
            return self.copy()
        var low = min(self.exponent, other.exponent)
        var spread = BigInt(max(self.exponent, other.exponent)) - BigInt(low)
        var bits = self.value.bit_length() + other.value.bit_length()
        if spread > BigInt(_LARGEST_PRODUCT // 16 + bits):
            return None
        return Self(
            self.value * _power(Self.radix, self.exponent - low)
            + other.value * _power(Self.radix, other.exponent - low),
            low,
        )


def _power(radix: Int, exponent: Int) raises BaseError -> BigInt:
    """`radix^exponent`.

    Args:
        radix: Two or ten.
        exponent: The exponent, not negative.

    Returns:
        The power.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if radix == 2:
        return BigInt.one() << exponent
    return BigInt(radix).power(exponent)


struct _Nearest[radix: Int](Copyable, Movable):
    """The integer nearest to an argument, and what is left over.

    Parameters:
        radix: The radix of the argument.
    """

    var whole: Optional[BigInt]
    """The integer, unless it is an argument with a long exponent; see
    `integer()`."""
    var is_odd: Bool
    """Whether the integer is odd."""
    var rest: Scaled[Self.radix]
    """The argument less the integer, exactly."""

    def __init__(out self, x: Scaled[Self.radix]) raises BaseError:
        """Splits an argument.

        Args:
            x: The argument.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        self.rest = Scaled[Self.radix](BigInt.zero(), 0)
        self.is_odd = False
        if x.exponent >= 0:
            self.whole = None
            if x.exponent <= 64:
                self.whole = x.value * _power(Self.radix, x.exponent)
            if x.exponent == 0:
                self.is_odd = _is_odd(x.value)
            return
        # Below a half, since `radix^k` is at least `2^k`. The exponent can be
        # `Int.min`, which has no negative.
        if x.exponent < -(x.value.bit_length() + 2):
            self.whole = BigInt.zero()
            self.rest = x.copy()
            return
        var unit = _power(Self.radix, -x.exponent)
        var whole = ((x.value << 1) + unit) // (unit << 1)
        self.is_odd = _is_odd(whole)
        self.rest = Scaled[Self.radix](x.value - whole * unit, x.exponent)
        self.whole = whole^

    def integer(
        self, x: Scaled[Self.radix], bits: Int
    ) raises BaseError -> Optional[BigInt]:
        """The integer, written out if it is not too long.

        Args:
            x: The argument this was made from.
            bits: The most bits worth writing out, about.

        Returns:
            The integer, or nothing when it is longer.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        if self.whole:
            return self.whole.copy()
        if x.exponent > bits // _bits_of_a_place(Self.radix):
            return None
        return x.value * _power(Self.radix, x.exponent)

    def is_a_pole(self, x: Scaled[Self.radix]) -> Bool:
        """Whether `gamma` has a pole at the argument.

        Args:
            x: The argument this was made from.

        Returns:
            True when `x` is zero or a negative integer.
        """
        return self.rest.is_zero() and (x.is_zero() or x.value.is_negative())


def _bits_of_a_place(radix: Int) -> Int:
    """The bits one power of the radix takes, rounded up.

    Args:
        radix: Two or ten.

    Returns:
        One or four.
    """
    return 1 if radix == 2 else 4


struct BetaArguments[radix: Int](Copyable, Movable):
    """Two arguments of `beta`, their sum, and where the nearest integers are.

    Parameters:
        radix: The radix of the arguments.
    """

    var a: Scaled[Self.radix]
    """The first argument."""
    var b: Scaled[Self.radix]
    """The second argument."""
    var near_a: _Nearest[Self.radix]
    """The integer next to the first argument."""
    var near_b: _Nearest[Self.radix]
    """The integer next to the second argument."""
    var sum: Optional[Scaled[Self.radix]]
    """`a + b`, unless one is so much smaller that it is too long."""
    var rest: Optional[Scaled[Self.radix]]
    """`a + b` less the nearest integer, unless that is too long."""
    var sum_is_odd: Bool
    """Whether the integer next to `a + b` is odd."""
    var is_negated: Bool
    """Whether these stand for the negative of what was asked for."""

    def __init__(
        out self, var a: Scaled[Self.radix], var b: Scaled[Self.radix]
    ) raises BaseError:
        """Prepares two arguments.

        Args:
            a: The first argument, not zero, without trailing zeros.
            b: The second argument, not zero, without trailing zeros.

        Raises:
            BaseError: Propagated from the arithmetic.

        Notes:

        For a positive integer `n` and an integer `b` of `-n` or below,
        `beta(n, b)` is `(-1)^n beta(n, 1 - n - b)`. The two positive integers
        take the place of those, unless the sum is too long.
        """
        self.is_negated = False
        self.near_a = _Nearest(a)
        self.near_b = _Nearest(b)
        self.sum = a.plus(b)
        if (
            self.sum
            and self.near_a.rest.is_zero()
            and self.near_b.rest.is_zero()
            and a.value.is_negative() != b.value.is_negative()
            and not self.sum.value().value > BigInt.zero()
        ):
            ref sum = self.sum.value()
            var other = Scaled[Self.radix](-sum.value, sum.exponent).plus(
                Scaled[Self.radix](BigInt.one(), 0)
            )
            if other:
                if a.value.is_negative():
                    a = b.copy()
                    self.near_a = self.near_b.copy()
                self.is_negated = self.near_a.is_odd
                b = other.take()
                self.near_b = _Nearest(b)
                self.sum = a.plus(b)
        self.sum_is_odd = self.near_a.is_odd != self.near_b.is_odd
        self.rest = self.near_a.rest.plus(self.near_b.rest)
        if self.rest:
            var again = _Nearest(self.rest.value())
            self.sum_is_odd = self.sum_is_odd != again.is_odd
            self.rest = again.rest.copy()
        self.a = a^
        self.b = b^

    def sum_is_a_pole(self) raises BaseError -> Bool:
        """Whether `a + b` is zero or a negative integer.

        Returns:
            True when it is.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        if not self.rest or not self.rest.value().is_zero():
            return False
        if self.sum:
            ref sum = self.sum.value()
            return sum.is_zero() or sum.value.is_negative()
        return self.sum_to_float(64).sign

    def is_at_a_pole(self) raises BaseError -> Bool:
        """Whether `beta` is infinite here, or has no limit.

        Returns:
            True when an argument is a negative integer, unless the other one
            is a positive integer and the sum is zero or negative.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        var a = self.near_a.is_a_pole(self.a)
        var b = self.near_b.is_a_pole(self.b)
        if not a and not b:
            return False
        ref other = self.near_b if a else self.near_a
        return (a and b) or not other.rest.is_zero() or not self.sum_is_a_pole()

    def is_a_zero(self) raises BaseError -> Bool:
        """Whether `beta` is zero here.

        Returns:
            True when only the sum is zero or a negative integer.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        return (
            self.sum_is_a_pole()
            and not self.near_a.is_a_pole(self.a)
            and not self.near_b.is_a_pole(self.b)
        )

    def sum_to_float(self, bits: Int) raises BaseError -> BigFloat:
        """`a + b`, rounded once.

        Args:
            bits: The bits to keep.

        Returns:
            The sum. When it is not exact, the two are so far apart that
            nothing cancels.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        if self.sum:
            return self.sum.value().to_float(bits)
        return bigfloat_arithmetics.add(
            self.a.to_float(bits + 2), self.b.to_float(bits + 2), bits
        )

    def rest_to_float(self, bits: Int) raises BaseError -> BigFloat:
        """What `a + b` is away from the nearest integer, rounded once.

        Args:
            bits: The bits to keep.

        Returns:
            The distance, up to an integer the sine does not see.

        Raises:
            BaseError: Propagated from the arithmetic.
        """
        if self.rest:
            return self.rest.value().to_float(bits)
        return bigfloat_arithmetics.add(
            self.near_a.rest.to_float(bits + 2),
            self.near_b.rest.to_float(bits + 2),
            bits,
        )


# ===----------------------------------------------------------------------=== #
# The kernel
# ===----------------------------------------------------------------------=== #


def _log_of_one_plus_ratio(
    y: BigFloat, x: BigFloat, working: Int
) raises BaseError -> BigFloat:
    """`ln(1 + y/x)` for `y` at most `x`, both positive.

    Args:
        y: The numerator.
        x: The denominator.
        working: The bits to work in.

    Returns:
        The logarithm, within a few units however small it is.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    `ln(1 + r)` is `2 atanh(r / (2 + r))`.
    """
    var twice = bigfloat_arithmetics.add(
        bigfloat_arithmetics.add(x, x, working), y, working
    )
    var half = atanh_at_width(
        bigfloat_arithmetics.divide(y, twice, working), working
    )
    return bigfloat_arithmetics.add(half, half, working)


def _beta_of_positive(
    first: BigFloat, second: BigFloat, width: Int
) raises BaseError -> BigFloat:
    """`beta(x, y)` for two positive arguments.

    Args:
        first: One argument.
        second: The other one.
        width: The bits wanted.

    Returns:
        The value, within a few units of `width` bits.

    Raises:
        OverflowError: If the value is too small to represent.
        BaseError: Propagated from the arithmetic.

    Notes:

    With `c = x + y` and `S` the sum in Stirling's series, both gammas large
    give

        sqrt(2 pi c / (x y)) exp(-x ln(c/x) - y ln(c/y) + S(x) + S(y) - S(c))

    and a small `y` next to a large `x` gives

        gamma(y) exp(-(x - 1/2) ln(c/x) - y ln c + y + S(x) - S(c))
    """
    var x = first.copy()
    var y = second.copy()
    if x < y:
        swap(x, y)
    var top = leading_bit_position(x)
    var low = leading_bit_position(y)
    if top < BigInt(_LARGE_LEADING_BIT):
        # `gamma(c)` changes by `c psi(c)` times as much as `c`.
        var working = width + 8
        var c = bigfloat_arithmetics.add(
            x, y, working + 8 + max(top.to_int(), 0) * 2
        )
        # `gamma(x) gamma(y)` can be out of range for two tiny arguments.
        return bigfloat_arithmetics.multiply(
            gamma_at_width(x, working),
            bigfloat_arithmetics.divide(
                gamma_at_width(y, working), gamma_at_width(c, working), working
            ),
            working,
        )

    if low >= BigInt(64):
        # Below `2^(-2^64)`.
        _raise_out_of_range()
    # The bits of the whole part of the exponent, which is below `y ln c + y`.
    var working = width + 16 + max(low.to_int(), 0) + top.bit_length()
    var c = bigfloat_arithmetics.add(x, y, working)
    var series = _stirling_float(x, working)
    series = bigfloat_arithmetics.subtract(
        series, _stirling_float(c, working), working
    )
    if low >= BigInt(_LARGE_LEADING_BIT):
        series = bigfloat_arithmetics.add(
            series, _stirling_float(y, working), working
        )
        # `x ln(c/x) + y ln(c/y)`. The second part is the larger one, and it is
        # looked at first, because the first takes as many bits as `x` and `y`
        # are apart. It is `y (1 - y / (2 x) + ...)`.
        var power = bigfloat_arithmetics.multiply(
            y,
            ln_at_width(bigfloat_arithmetics.divide(c, y, working), working),
            working,
        )
        if leading_bit_position(power) >= BigInt(63):
            _raise_out_of_range()
        var near = y.copy()
        if top - low < BigInt(working):
            near = bigfloat_arithmetics.multiply(
                x, _log_of_one_plus_ratio(y, x, working), working
            )
        power = bigfloat_arithmetics.add(power, near, working)
        # `sqrt(2 pi c / (x y))`.
        var turn = pi(working)
        var root = sqrt(
            bigfloat_arithmetics.divide(
                bigfloat_arithmetics.divide(
                    bigfloat_arithmetics.multiply(
                        bigfloat_arithmetics.add(turn, turn, working),
                        c,
                        working,
                    ),
                    x,
                    working,
                ),
                y,
                working,
            ),
            working,
        )
        return bigfloat_arithmetics.multiply(
            root,
            exp_at_width(
                bigfloat_arithmetics.subtract(series, power, working), working
            ),
            working,
        )

    # `(x - 1/2) ln(c/x) - y`, which is about `-y (y + 1) / (2 x)`.
    var power = bigfloat_arithmetics.multiply(
        y, ln_at_width(c, working), working
    )
    if top - low < BigInt(working):
        var near = bigfloat_arithmetics.multiply(
            bigfloat_arithmetics.subtract(
                x, BigFloat.power_of_two(-1), working
            ),
            _log_of_one_plus_ratio(y, x, working),
            working,
        )
        power = bigfloat_arithmetics.add(
            power, bigfloat_arithmetics.subtract(near, y, working), working
        )
    if leading_bit_position(power) >= BigInt(63):
        _raise_out_of_range()
    # The exponential alone can be out of range, so it is taken in two halves.
    var half = exp_at_width(
        bigfloat_arithmetics.subtract(series, power, working).scaleb(-1),
        working,
    )
    return bigfloat_arithmetics.multiply(
        bigfloat_arithmetics.multiply(
            half, gamma_at_width(y, width + 8), width + 8
        ),
        half,
        width + 8,
    )


def _raise_out_of_range() raises BaseError:
    """Raises for a result that no exponent can hold.

    Raises:
        OverflowError: Always.
    """
    raise OverflowError(
        message="The result is too large or too small to represent.",
        function="beta()",
    )


def _stirling_float(z: BigFloat, working: Int) raises BaseError -> BigFloat:
    """The sum in Stirling's series.

    Args:
        z: The argument, at least `2^_LARGE_LEADING_BIT`.
        working: The bits after the point.

    Returns:
        The sum, to an absolute error of a few units.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var total = _stirling_sum(z, working)
    if total.is_zero():
        return BigFloat.zero(working)
    return BigFloat.from_rounded_parts(total, -working, working, False)


def beta_at_width[
    radix: Int
](arguments: BetaArguments[radix], width: Int) raises BaseError -> BigFloat:
    """`beta(a, b)` to `width` bits.

    Parameters:
        radix: The radix of the arguments.

    Args:
        arguments: The two arguments. None of `a`, `b` and `a + b` is zero or a
            negative integer, except that `b` and `a + b` may be when `a` is a
            positive integer, and the other way round.
        width: The bits wanted.

    Returns:
        The value, within `BETA_SLACK` units of the last place.

    Raises:
        OverflowError: If the value is too large or too small to represent.
        BaseError: Propagated from the arithmetic.

    Notes:

    With `c = a + b` and `s(x) = pi / sin(pi x)`:

        a < 0, b < 0:         s(a) s(b) / (s(c) (1 - c) beta(1 - a, 1 - b))
        a > 0, b < 0, c > 0:  s(b) / (-b beta(c, -b))
        a > 0, b < 0, c < 0:  s(b) / s(c) beta(a, 1 - c)

    The right-hand sides take only positive arguments.
    """
    var a_is_negative = arguments.a.value.is_negative()
    var b_is_negative = arguments.b.value.is_negative()
    # The value changes by up to `y ln x` times as much as an argument, for
    # the smaller `y` and the larger `x` of the two the kernel is given.
    var leading_a = leading_bit_position(arguments.a.to_float(4))
    var leading_b = leading_bit_position(arguments.b.to_float(4))
    var smaller = min(leading_a, leading_b)
    var larger = max(abs(leading_a), abs(leading_b))
    var working = width + Int(bit_width(UInt(width))) + 16
    var bits = working + 8 + larger.bit_length()
    if smaller > BigInt.zero():
        bits += min(smaller, BigInt(64)).to_int()

    var a = arguments.a.to_float(bits)
    var b = arguments.b.to_float(bits)
    var result: BigFloat
    if not a_is_negative and not b_is_negative:
        result = _beta_of_positive(a, b, working)
    else:
        var one = BigFloat.from_int(1, 1)
        var c = arguments.sum_to_float(bits)
        if a_is_negative and b_is_negative:
            var ratio = bigfloat_arithmetics.divide(
                _pi_over_sine(arguments.near_a.rest.to_float(bits), bits),
                _pi_over_sine(arguments.rest_to_float(bits), bits),
                bits,
            )
            ratio = bigfloat_arithmetics.multiply(
                ratio,
                _pi_over_sine(arguments.near_b.rest.to_float(bits), bits),
                bits,
            )
            result = bigfloat_arithmetics.divide(
                bigfloat_arithmetics.divide(
                    ratio, bigfloat_arithmetics.subtract(one, c, bits), bits
                ),
                _beta_of_positive(
                    bigfloat_arithmetics.subtract(one, a, bits),
                    bigfloat_arithmetics.subtract(one, b, bits),
                    working,
                ),
                working,
            )
            if (
                arguments.near_a.is_odd != arguments.near_b.is_odd
            ) != arguments.sum_is_odd:
                result = -result
        else:
            if a_is_negative:
                swap(a, b)
            ref near = arguments.near_a if a_is_negative else arguments.near_b
            var negate = near.is_odd
            if c.is_zero() or c.sign:
                result = _beta_of_positive(
                    a, bigfloat_arithmetics.subtract(one, c, bits), working
                )
                negate = negate != arguments.sum_is_odd
                if not near.rest.is_zero():
                    result = bigfloat_arithmetics.multiply(
                        result,
                        bigfloat_arithmetics.divide(
                            _pi_over_sine(near.rest.to_float(bits), bits),
                            _pi_over_sine(arguments.rest_to_float(bits), bits),
                            bits,
                        ),
                        working,
                    )
            else:
                result = bigfloat_arithmetics.divide(
                    _pi_over_sine(near.rest.to_float(bits), bits),
                    bigfloat_arithmetics.multiply(
                        -b, _beta_of_positive(c, -b, working), working
                    ),
                    working,
                )
            if negate:
                result = -result
    return BigFloat.from_rounded_parts(
        result.significand,
        result.exponent,
        width,
        result.sign != arguments.is_negated,
    )


# ===----------------------------------------------------------------------=== #
# The rational results, and the ones next to them
# ===----------------------------------------------------------------------=== #


struct NearFraction(Copyable, Movable):
    """An exact fraction, and where `beta` is with respect to it."""

    var numerator: BigInt
    """The numerator, with the sign."""
    var denominator: BigInt
    """The denominator, positive."""
    var power: BigInt
    """The power of the radix that the fraction is multiplied by."""
    var side: Int
    """Zero if the value is the fraction, and otherwise one if it is larger in
    magnitude and minus one if it is smaller."""
    var room: BigInt
    """The value is within `2^-room` of the fraction, relatively."""

    def __init__(
        out self,
        var numerator: BigInt,
        var denominator: BigInt,
        var power: BigInt,
        negate: Bool,
        side: Int = 0,
        var room: BigInt = BigInt.zero(),
    ):
        """Keeps the parts, with the sign in the numerator.

        Args:
            numerator: The numerator.
            denominator: The denominator, not zero.
            power: The power of the radix.
            negate: Whether the value is the negative of this.
            side: The side the value is on.
            room: How close the value is.
        """
        if denominator.is_negative() != negate:
            numerator = -numerator
        denominator = abs(denominator)
        self.numerator = numerator^
        self.denominator = denominator^
        self.power = power^
        self.side = side
        self.room = room^


def _index(whole: BigInt) raises BaseError -> BigInt:
    """The `h` with `gamma(n) = h!`, or `1/gamma` next to a pole at `-h`.

    Args:
        whole: The integer `n`.

    Returns:
        `n - 1` for a positive integer and `-n` for any other.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if whole > BigInt.zero():
        return whole - BigInt.one()
    return -whole


def _run(start: BigInt, step: BigInt, count: Int) raises BaseError -> BigInt:
    """`start (start + step) ... `, with `count` factors.

    Args:
        start: The first factor.
        step: The difference of two factors.
        count: How many factors there are.

    Returns:
        The product, one when there are none.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var product = BigInt.one()
    var factor = start.copy()
    for _ in range(count):
        product = product * factor
        factor += step
    return product^


def _fraction_of_integers(
    a: BigInt, b: BigInt, limit: Int
) raises BaseError -> Optional[Tuple[BigInt, BigInt]]:
    """The factorials in `beta` next to two integers.

    Args:
        a: The first integer.
        b: The second integer.
        limit: The most factors worth multiplying.

    Returns:
        A numerator and a denominator, with the sign in the first. With `m!`
        for a gamma at a positive integer `m + 1`, and `(-1)^m / m!` for one next
        to the pole at `-m`, they are the two over the third. Nothing when
        that takes too many factors.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    The factorials cancel down to a binomial coefficient, or to
    `s! t! / (s + t + 1)!`, whose length follows the smaller of two numbers.
    """
    var zero = BigInt.zero()
    var c = a + b
    var h_a = _index(a)
    var h_b = _index(b)
    var h_c = _index(c)
    var negate = False
    if a <= zero:
        negate = negate != _is_odd(h_a)
    if b <= zero:
        negate = negate != _is_odd(h_b)
    if c <= zero:
        negate = negate != _is_odd(h_c)

    var small: BigInt
    var large: BigInt
    var is_binomial: Bool
    if a > zero and b > zero:
        small = h_a.copy()
        large = h_b.copy()
        is_binomial = False
    elif a <= zero and b <= zero:
        small = h_a.copy()
        large = h_b.copy()
        is_binomial = True
    else:
        small = h_c.copy()
        large = h_a.copy() if a <= zero else h_b.copy()
        is_binomial = True
        if c <= zero:
            large = h_b.copy() if a <= zero else h_a.copy()
            is_binomial = False
    if small > large:
        swap(small, large)
    if (
        small > BigInt(limit)
        or (small.to_int() + 1) * large.bit_length() > _LARGEST_PRODUCT
    ):
        return None
    var count = small.to_int()
    var factorial = product_range(2, count)
    var run = _run(
        large + BigInt.one(), BigInt.one(), count if is_binomial else count + 1
    )
    var numerator = run.copy() if is_binomial else factorial.copy()
    if negate:
        numerator = -numerator
    return (numerator^, factorial^ if is_binomial else run^)


def rational_beta[
    radix: Int
](arguments: BetaArguments[radix], bits: Int) raises BaseError -> Optional[
    NearFraction
]:
    """`beta(a, b)` when an argument is a small positive integer.

    Parameters:
        radix: The radix of the arguments.

    Args:
        arguments: The two arguments, as `beta_at_width()` takes them.
        bits: About how many bits the result keeps.

    Returns:
        The value as a fraction, or nothing when it is irrational or when
        the fraction is too long to be worth building.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    The value is `(n - 1)! / (b (b + 1) ... (b + n - 1))`. For a large `n` that
    has a prime in its denominator that the radix does not have, so it is
    never on a rounding boundary and can be left to the kernel.
    """
    for swapped in [False, True]:
        ref near = arguments.near_b if swapped else arguments.near_a
        ref other = arguments.a if swapped else arguments.b
        if not near.rest.is_zero() or not near.whole:
            continue
        ref n = near.whole.value()
        if n <= BigInt.zero() or n > BigInt(64):
            continue
        var count = n.to_int()
        if count == 1:
            return NearFraction(
                BigInt.one(),
                other.value.copy(),
                -BigInt(other.exponent),
                arguments.is_negated,
            )
        var most = _LARGEST_PRODUCT // count
        var places = most // _bits_of_a_place(radix)
        if other.exponent > places or other.exponent < -places:
            continue
        places = abs(other.exponent)
        var length = other.value.bit_length() + _bits_of_a_place(radix) * places
        # `_far_out()` takes a very large integer without writing it out.
        if length > most or (other.exponent > 0 and length > bits + 64):
            continue
        var unit = _power(radix, places)
        var factorial = product_range(2, count - 1)
        if other.exponent >= 0:
            return NearFraction(
                factorial^,
                _run(other.value * unit, BigInt.one(), count),
                BigInt.zero(),
                arguments.is_negated,
            )
        return NearFraction(
            factorial^,
            _run(other.value, unit, count),
            BigInt(places) * BigInt(count),
            arguments.is_negated,
        )
    return None


def _side_and_room(
    total: BigFloat, doubt: BigInt
) raises BaseError -> Optional[Tuple[Int, BigInt]]:
    """Reads a relative correction whose size is only known roughly.

    Args:
        total: The correction to the fraction.
        doubt: The leading bit of what `total` may be off by, or more.

    Returns:
        The side the correction is on and the bits it is below one, or
        nothing when the doubt is larger.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if total.is_zero():
        return None
    var leading = leading_bit_position(total)
    if leading <= doubt + BigInt(2):
        return None
    return (-1 if total.sign else 1, -leading - BigInt(2))


def _harmonic_difference(
    low: BigInt, high: BigInt, working: Int
) raises BaseError -> BigFloat:
    """`H(low) - H(high)` for the harmonic numbers.

    Args:
        low: The first index, not negative.
        high: The second one.
        working: The bits after the point.

    Returns:
        The difference, and exactly zero when the two are the same.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    if low == high:
        return BigFloat.zero(working)
    var one = BigInt.one()
    return bigfloat_arithmetics.subtract(
        digamma_at_width(BigFloat.from_bigint_exactly(low + one), working),
        digamma_at_width(BigFloat.from_bigint_exactly(high + one), working),
        working,
    )


def _next_to_two_integers[
    radix: Int
](arguments: BetaArguments[radix], bits: Int) raises BaseError -> Optional[
    NearFraction
]:
    """`beta(a, b)` when both arguments are integers or extremely close to one.

    Parameters:
        radix: The radix of the arguments.

    Args:
        arguments: The two arguments, not both of them integers.
        bits: How many bits a correction has to be below one to be of use.

    Returns:
        The fraction next to the value, or nothing.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    With `u` and `v` the distances to the integers `A` and `B`, and `h!` and
    `(-1)^h / (h! u)` for a gamma next to an integer and next to a pole,

        beta = fraction * (1 + u (H(a) - H(c)) + v (H(b) - H(c)) + ...)

    for the harmonic numbers of the three indices; Euler's constant cancels.
    The indices are all zero in `beta(u, v)` and `beta(1 + u, v)`, and the
    first term is then `-z u v` with `z = pi^2 / 6`. If `u + v` is too long to
    be a part of the fraction, `u` takes its place and `v / u` comes first.
    """
    ref alpha = arguments.near_a.rest
    ref beta = arguments.near_b.rest
    var whole_a = arguments.near_a.integer(arguments.a, 4 * bits)
    var whole_b = arguments.near_b.integer(arguments.b, 4 * bits)
    if not whole_a or not whole_b:
        return None
    ref a = whole_a.value()
    ref b = whole_b.value()
    var zero = BigInt.zero()
    var c = a + b
    var h_a = _index(a)
    var h_b = _index(b)
    var h_c = _index(c)
    var no_harmonics = h_a.is_zero() and h_b.is_zero() and h_c.is_zero()

    var far = BigInt(-bits - 1)
    var u = alpha.to_float(64)
    var v = beta.to_float(64)
    if no_harmonics:
        # The correction is of the size of `u v`.
        if u.is_zero() or v.is_zero():
            return None
        var leading_u = leading_bit_position(u)
        var leading_v = leading_bit_position(v)
        if max(leading_u, leading_v) > BigInt(-8) or (
            leading_u + leading_v > far
        ):
            return None
    elif (not u.is_zero() and leading_bit_position(u) > far) or (
        not v.is_zero() and leading_bit_position(v) > far
    ):
        return None

    var parts = _fraction_of_integers(a, b, 2 * bits)
    if not parts:
        return None
    var numerator = parts.value()[0].copy()
    var denominator = parts.value()[1].copy()
    var power = BigInt.zero()

    # The distances themselves, next to a pole. A distance is zero there only
    # if both arguments are integers.
    var ratio = BigFloat.zero(64)
    if a <= zero:
        denominator = denominator * alpha.value
        power -= BigInt(alpha.exponent)
    if b <= zero:
        denominator = denominator * beta.value
        power -= BigInt(beta.exponent)
    if c <= zero:
        var sum = alpha.plus(beta)
        if sum and (
            sum.value().value.bit_length()
            < alpha.value.bit_length() + beta.value.bit_length() + bits
        ):
            numerator = numerator * sum.value().value
            power += BigInt(sum.value().exponent)
        else:
            # `u + v` is `u` times a correction that is far below one.
            var u_is_larger = leading_bit_position(u) > leading_bit_position(v)
            var most = alpha.copy() if u_is_larger else beta.copy()
            numerator = numerator * most.value
            power += BigInt(most.exponent)
            ratio = bigfloat_arithmetics.divide(
                v if u_is_larger else u, u if u_is_larger else v, 64
            )
    if numerator.bit_length() + denominator.bit_length() > _LARGEST_PRODUCT:
        return None

    if no_harmonics:
        # `z u v` comes first.
        if ratio.is_zero():
            return NearFraction(
                numerator^,
                denominator^,
                power^,
                arguments.is_negated,
                1 if u.sign != v.sign else -1,
                -leading_bit_position(u) - leading_bit_position(v) - BigInt(4),
            )
        return NearFraction(
            numerator^,
            denominator^,
            power^,
            arguments.is_negated,
            -1 if ratio.sign else 1,
            -leading_bit_position(ratio) - BigInt(2),
        )

    if not ratio.is_zero():
        # `_next_to_one_integer()` takes these.
        return None

    # Work with the distances over a power of two, so that their products stay
    # in the exponent range.
    var most = leading_bit_position(v) if u.is_zero() else (
        leading_bit_position(u)
    )
    if not v.is_zero():
        most = max(most, leading_bit_position(v))
    var unit = most.to_int()
    var top = max(h_a, h_b, h_c).bit_length()
    var width = 2 * bits + 256 + 4 * top
    var total = bigfloat_arithmetics.add(
        bigfloat_arithmetics.multiply(
            alpha.to_float(width).scaleb(-unit),
            _harmonic_difference(h_a, h_c, width),
            width,
        ),
        bigfloat_arithmetics.multiply(
            beta.to_float(width).scaleb(-unit),
            _harmonic_difference(h_b, h_c, width),
            width,
        ),
        width,
    )
    # What the products of two of these may be, and the rounding errors that
    # are left when the parts cancel. If the correction is not larger, the
    # arguments are long, and the deciding loop goes far enough to see it.
    var doubt = max(
        most + BigInt(12 + 3 * Int(bit_width(UInt(top)))), BigInt(24 - width)
    )
    var result = _side_and_room(total, doubt)
    if not result:
        return None
    ref found = result.value()
    return NearFraction(
        numerator^,
        denominator^,
        power^,
        arguments.is_negated,
        found[0],
        found[1] - most,
    )


def _next_to_one_integer[
    radix: Int
](
    arguments: BetaArguments[radix], bits: Int, swapped: Bool
) raises BaseError -> Optional[NearFraction]:
    """`beta(a, b)` when `a` is extremely close to an integer and `b` is not.

    Parameters:
        radix: The radix of the arguments.

    Args:
        arguments: The two arguments.
        bits: How many bits a correction has to be below one to be of use.
        swapped: Whether to exchange the two.

    Returns:
        The fraction next to the value, or nothing.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    With `u` the distance from `a` to the integer `A`,

        beta(A + u, b) = (A - 1)! / (b (b + 1) ... (b + A - 1)) (1 + e)
        beta(-m + u, b) = (-1)^m (b - 1) ... (b - m) / (m! u) (1 + e)

    where `e` is `u (psi(A) - psi(A + b))`, and `u (psi(m + 1) - psi(b - m))`.
    """
    ref near = arguments.near_b if swapped else arguments.near_a
    ref other = arguments.a if swapped else arguments.b
    ref away = arguments.near_a.rest if swapped else arguments.near_b.rest
    if not near.whole or near.rest.is_zero() or away.is_zero():
        return None
    var u = near.rest.to_float(64)
    var v = away.to_float(64)
    var small = leading_bit_position(u)
    if small - leading_bit_position(v) > BigInt(-bits - 1):
        return None
    ref whole = near.whole.value()
    var count = _index(whole)
    if count > BigInt(2 * bits):
        return None
    var is_a_pole = whole <= BigInt.zero()
    var steps = count.to_int() + (0 if is_a_pole else 1)
    if other.exponent < -_LARGEST_PRODUCT:
        return None
    var places = -other.exponent
    if (
        other.value.bit_length() + _bits_of_a_place(radix) * places
    ) * steps > _LARGEST_PRODUCT:
        return None

    var unit = _power(radix, places)
    var factorial = product_range(2, count.to_int())
    var numerator: BigInt
    var denominator: BigInt
    var power: BigInt
    if is_a_pole:
        numerator = _run(other.value - unit, -unit, steps)
        if _is_odd(count):
            numerator = -numerator
        denominator = factorial * near.rest.value
        power = -BigInt(places) * BigInt(steps) - BigInt(near.rest.exponent)
    else:
        numerator = factorial^
        denominator = _run(other.value, unit, steps)
        power = BigInt(places) * BigInt(steps)

    var width = 2 * bits + 256 + 2 * other.value.bit_length()
    var moved = Scaled[radix](other.value + whole * unit, other.exponent)
    var slope = bigfloat_arithmetics.subtract(
        digamma_at_width(
            BigFloat.from_bigint_exactly(count + BigInt.one()), width
        ),
        digamma_at_width(moved.to_float(width), width),
        width,
    )
    # The next term is about the square of `u` over the distance from `b` to an
    # integer.
    var doubt = small - leading_bit_position(v)
    doubt = (
        doubt
        + doubt
        + BigInt(12 + 2 * Int(bit_width(UInt(moved.value.bit_length()))))
    )
    # The two values of `psi` can cancel down to their rounding errors.
    var result = _side_and_room(
        slope, max(doubt - small, BigInt(24 - width) - leading_bit_position(v))
    )
    if not result:
        return None
    ref found = result.value()
    return NearFraction(
        numerator^,
        denominator^,
        power^,
        arguments.is_negated,
        found[0] * (-1 if u.sign else 1),
        found[1] - small - BigInt.one(),
    )


def _far_out[
    radix: Int
](
    arguments: BetaArguments[radix], bits: Int, swapped: Bool
) raises BaseError -> Optional[NearFraction]:
    """`beta(a, b)` when `b` is a very large integer and `a` is close to one.

    Parameters:
        radix: The radix of the arguments.

    Args:
        arguments: The two arguments.
        bits: How many bits a correction has to be below one to be of use.
        swapped: Whether to exchange the two.

    Returns:
        The fraction next to the value, or nothing.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    With `u` the distance from `a` to the integer `A`,

        beta(a, b) = gamma(a) b^(-a) (1 - a (a - 1) / (2 b) + ...)

    and `gamma(a) b^(-a)` is `(A - 1)! / b^A` or `(-1)^m b^m / (m! u)`, times
    `1 + u (psi - ln b)`, with `psi` as in `_next_to_one_integer()`. For a
    negative `b` it holds only if `a` is a positive integer.
    """
    ref near = arguments.near_b if swapped else arguments.near_a
    ref far = arguments.near_a if swapped else arguments.near_b
    ref large = arguments.a if swapped else arguments.b
    if not near.whole or not far.rest.is_zero():
        return None
    var b = large.to_float(64)
    var leading = leading_bit_position(b)
    if leading <= BigInt(bits):
        return None
    ref whole = near.whole.value()
    var count = _index(whole)
    if count > BigInt(2 * bits):
        return None
    var is_a_pole = whole <= BigInt.zero()
    var steps = count.to_int() + (0 if is_a_pole else 1)
    if large.value.bit_length() * steps > _LARGEST_PRODUCT:
        return None

    # A long distance can make the two parts cancel by as many bits.
    var width = 2 * (bits + near.rest.value.bit_length()) + 256
    # `-a (a - 1) / (2 b)`. The same for `-m` as for `m + 1`.
    var total = BigFloat.zero(width)
    var by_size = BigInt(2 * count.bit_length() + 2) - leading
    var corner = whole * (BigInt.one() - whole)
    if not corner.is_zero():
        total = bigfloat_arithmetics.divide(
            BigFloat.from_bigint_exactly(corner),
            large.to_float(width),
            width,
        ).scaleb(-1)
    # The terms after these are products of two of them. A distance of zero, and
    # an `A` of zero or one, leaves out its own.
    var doubt = by_size + by_size
    var largest = by_size.copy()
    if not near.rest.is_zero():
        var u = near.rest.to_float(width)
        var part = bigfloat_arithmetics.multiply(
            u,
            bigfloat_arithmetics.subtract(
                digamma_at_width(
                    BigFloat.from_bigint_exactly(count + BigInt.one()), width
                ),
                ln_at_width(large.to_float(width), width),
                width,
            ),
            width,
        )
        if leading_bit_position(part) > BigInt(-bits - 1):
            return None
        var by_distance = leading_bit_position(part) + BigInt(2)
        doubt = by_distance + max(by_distance, by_size)
        largest = by_distance.copy()
        total = bigfloat_arithmetics.add(total, part, width)
    if not corner.is_zero():
        doubt = max(doubt, by_size + by_size)
        largest = max(largest, by_size)
    # The parts can cancel down to their rounding errors.
    var result = _side_and_room(
        total, max(doubt + BigInt(6), largest + BigInt(24 - width))
    )
    if not result:
        return None

    var factorial = product_range(2, count.to_int())
    var run = large.value.power(steps)
    var power = BigInt(large.exponent) * BigInt(steps)
    if is_a_pole:
        if _is_odd(count):
            run = -run
        return NearFraction(
            run^,
            factorial * near.rest.value,
            power - BigInt(near.rest.exponent),
            arguments.is_negated,
            result.value()[0],
            result.value()[1].copy(),
        )
    return NearFraction(
        factorial^,
        run^,
        -power,
        arguments.is_negated,
        result.value()[0],
        result.value()[1].copy(),
    )


def fraction_beside_beta[
    radix: Int
](arguments: BetaArguments[radix], bits: Int) raises BaseError -> Optional[
    NearFraction
]:
    """A fraction that `beta(a, b)` is extremely close to, if there is one.

    Parameters:
        radix: The radix of the arguments.

    Args:
        arguments: The two arguments, as `beta_at_width()` takes them.
        bits: About how many bits the result keeps.

    Returns:
        The fraction, the side the value is on and how close it is. Nothing
        when no argument is close to an integer or very large.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var needed = bits + 64
    for swapped in [False, True]:
        var found = _far_out(arguments, needed, swapped)
        if found:
            return found^
    if not arguments.near_a.rest.is_zero() or (
        not arguments.near_b.rest.is_zero()
    ):
        var found = _next_to_two_integers(arguments, needed)
        if found:
            return found^
    for swapped in [False, True]:
        var found = _next_to_one_integer(arguments, needed, swapped)
        if found:
            return found^
    return None


# ===----------------------------------------------------------------------=== #
# The function
# ===----------------------------------------------------------------------=== #


def _rounded_fraction(
    fraction: NearFraction, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> BigFloat:
    """An exact fraction, rounded once.

    Args:
        fraction: The fraction, not zero.
        precision: The bits the result keeps.
        rounding_mode: How to round.

    Returns:
        The float.

    Raises:
        OverflowError: If the value is too large or too small to represent.
        BaseError: Propagated from the arithmetic.
    """
    var magnitude = abs(fraction.numerator)
    var shift = max(
        fraction.denominator.bit_length()
        - magnitude.bit_length()
        + precision
        + 2,
        0,
    )
    var parts = (magnitude << shift).__divmod__(fraction.denominator)
    var is_exact = parts[1].is_zero()
    var exponent = fraction.power - BigInt(shift)
    var zeros = 0
    if is_exact and exponent < BigInt(Int.min):
        # Next to the smallest exponent the zeros may not fit.
        zeros = parts[0].trailing_zeros()
    return BigFloat.from_rounded_parts(
        parts[0] >> zeros,
        _exponent_in_range(exponent + BigInt(zeros)),
        precision,
        fraction.numerator.is_negative(),
        rounding_mode,
        not is_exact,
    )


def _exponent_in_range(exponent: BigInt) raises BaseError -> Int:
    """An exponent as an `Int`.

    Args:
        exponent: The exponent.

    Returns:
        The same as an `Int`.

    Raises:
        OverflowError: If it does not fit.
        BaseError: Propagated from the conversion.
    """
    if exponent > BigInt(Int.max) or exponent < BigInt(Int.min):
        _raise_out_of_range()
    return exponent.to_int()


def _rounded_beside_fraction(
    fraction: NearFraction, precision: Int, rounding_mode: RoundingMode
) raises BaseError -> Optional[BigFloat]:
    """The value next to a fraction, if the fraction is a float.

    Args:
        fraction: The fraction, with a side.
        precision: The bits the result keeps.
        rounding_mode: How to round.

    Returns:
        The rounded value. Nothing when the fraction is not a float, and the
        deciding loop can settle, or when the value is not close enough.

    Raises:
        OverflowError: If the value is too large or too small to represent.
        BaseError: Propagated from the arithmetic.
    """
    var twos = fraction.denominator.trailing_zeros()
    var parts = abs(fraction.numerator).__divmod__(fraction.denominator >> twos)
    if not parts[1].is_zero():
        return None
    var zeros = parts[0].trailing_zeros()
    var significand = parts[0] >> zeros
    var exact = BigFloat(
        significand=significand,
        exponent=_exponent_in_range(
            fraction.power + BigInt(zeros) - BigInt(twos)
        ),
        precision=significand.bit_length(),
        sign=fraction.numerator.is_negative(),
    )
    if fraction.room <= BigInt(
        exact.precision + guard_bits(exact, precision) + 1
    ):
        return None
    return rounded_beside(exact, precision, rounding_mode, fraction.side < 0)


def _as_scaled(x: BigFloat) raises BaseError -> Scaled[2]:
    """A float as an integer and a power of two.

    Args:
        x: The float, finite and not zero.

    Returns:
        The same value, without trailing zeros.

    Raises:
        BaseError: Propagated from the arithmetic.
    """
    var tight = tightened(x)
    return Scaled[2](
        -tight.significand if tight.sign else tight.significand.copy(),
        tight.exponent,
    )


def beta(
    a: BigFloat,
    b: BigFloat,
    precision: Int,
    rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
) raises BaseError -> BigFloat:
    """The beta function of two values, correctly rounded.

    Args:
        a: The first argument.
        b: The second argument.
        precision: How many bits the result keeps. Must be positive.
        rounding_mode: Which way to round.

    Returns:
        The float of `precision` bits nearest `gamma(a) gamma(b) / gamma(a + b)`.

    Raises:
        ValueError: If `precision` is not positive.
        OverflowError: If the result is too large or too small to represent, or
            an argument is too close to the smallest exponent to work with.
        BaseError: Propagated from the arithmetic.

    Notes:

    The order of the arguments does not matter. If `a + b` is zero or a
    negative integer and neither argument is, the result is zero.

    If an argument is a zero, the result is an infinity of the same sign, or a
    NaN if the other one is a negative integer or a zero of the other sign.

    If an argument is a negative integer, the result is a NaN, with one
    exception. Next to a positive integer `n`, a negative integer `b` of `-n` or
    below gives the finite value `(n - 1)! / (b (b + 1) ... (b + n - 1))`.

    An infinity gives the limit where there is one, and a NaN otherwise.
    """
    _ = checked_precision(precision, "beta()")
    if a.is_nan() or b.is_nan():
        return BigFloat.nan(precision)
    if a.is_infinite() or b.is_infinite():
        return _beta_at_infinity(a, b, precision)
    if a.is_zero() or b.is_zero():
        ref zero = a if a.is_zero() else b
        ref other = b if a.is_zero() else a
        if other.is_zero():
            if a.sign != b.sign:
                return BigFloat.nan(precision)
        elif other.sign and tightened(other).exponent >= 0:
            return BigFloat.nan(precision)
        return BigFloat.infinity(precision, zero.sign)

    var arguments = BetaArguments[2](_as_scaled(a), _as_scaled(b))
    if arguments.is_at_a_pole():
        return BigFloat.nan(precision)
    if arguments.is_a_zero():
        return BigFloat.zero(precision)

    var exact = rational_beta(arguments, precision)
    if exact:
        return _rounded_fraction(exact.value(), precision, rounding_mode)
    var beside = fraction_beside_beta(arguments, precision)
    if beside:
        var rounded = _rounded_beside_fraction(
            beside.value(), precision, rounding_mode
        )
        if rounded:
            return rounded.take()

    return round_by_deciding_at_two[_beta_kernel, BETA_SLACK](
        a, b, precision, rounding_mode
    )


def _beta_kernel(
    a: BigFloat, b: BigFloat, width: Int
) raises BaseError -> BigFloat:
    """`beta(a, b)` to `width` bits, as the deciding loop calls it.

    Args:
        a: The first argument.
        b: The second argument.
        width: The bits wanted.

    Returns:
        The value, within `BETA_SLACK` units of the last place.

    Raises:
        OverflowError: If the value is too large or too small to represent.
        BaseError: Propagated from the arithmetic.
    """
    return beta_at_width(BetaArguments[2](_as_scaled(a), _as_scaled(b)), width)


def _beta_at_infinity(
    a: BigFloat, b: BigFloat, precision: Int
) raises BaseError -> BigFloat:
    """The limit of `beta` when an argument is an infinity.

    Args:
        a: The first argument.
        b: The second argument.
        precision: The bits the result keeps.

    Returns:
        The limit, or a NaN when there is none.

    Raises:
        BaseError: Propagated from the arithmetic.

    Notes:

    `beta(x, y)` goes like `gamma(x) y^(-x)`. For a `y` that goes to minus
    infinity there is a limit only if `x` is a positive integer.
    """
    if a.is_infinite() and b.is_infinite():
        if a.sign or b.sign:
            return BigFloat.nan(precision)
        return BigFloat.zero(precision)
    ref infinity = a if a.is_infinite() else b
    ref x = b if a.is_infinite() else a
    if x.is_zero():
        return BigFloat.nan(precision)
    var tight = tightened(x)
    var is_whole = tight.exponent >= 0
    if infinity.sign:
        if x.sign or not is_whole:
            return BigFloat.nan(precision)
        return BigFloat.zero(precision, tight.exponent == 0)
    if not x.sign:
        return BigFloat.zero(precision)
    if is_whole:
        return BigFloat.nan(precision)
    # The sign of `gamma(x)`: negative between -1 and 0, and so on in turn.
    var near = _Nearest(_as_scaled(x))
    return BigFloat.infinity(
        precision, near.is_odd != near.rest.value.is_negative()
    )
