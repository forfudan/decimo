# ===----------------------------------------------------------------------=== #
# Copyright 2026 Yuhao Zhu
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

"""Implements the Rational type: an arbitrary-precision exact rational number.

A Rational represents any value p/q where p and q are BigInt integers and
q != 0. The fraction is always stored in lowest terms with a positive
denominator (the sign is carried by the numerator).

Invariants maintained by all constructors and operations:
    1. gcd(abs(numerator), denominator) == 1  (lowest terms)
    2. denominator > 0                        (sign in numerator)
    3. If value is zero: numerator == 0, denominator == 1
"""

from std.hash.hasher import Hasher
from std.math import Ceilable, Floorable, Truncable
from std.memory import bitcast
from std.os import abort

from decimo.bigdecimal.bigdecimal import PRECISION, BigDecimal
from decimo.bigfloat.bigfloat import PRECISION as BIGFLOAT_PRECISION, BigFloat
from decimo.bigint.bigint import BigInt
from decimo.bigint.bitwise import test_bit
from decimo.bigint.number_theory import gcd
from decimo.errors import BaseError, ValueError, ZeroDivisionError
from decimo.rounding_mode import RoundingMode
from decimo.str import plain_number
from decimo.traits import Numeric, Parsable


struct Rational(
    Absable,
    Ceilable,
    Comparable,
    Copyable,
    FloatableRaising,
    Floorable,
    Hashable,
    IntableRaising,
    Movable,
    Numeric,
    Parsable,
    Roundable,
    Truncable,
    Writable,
):
    """An arbitrary-precision exact rational number p/q.

    The fraction is always stored in lowest terms with a positive denominator.
    """

    comptime Failure = BaseError
    """What an operation raises."""

    var numerator: BigInt
    """The numerator of the rational number."""
    var denominator: BigInt
    """The denominator of the rational number. Always positive."""

    comptime _SIGNIFICAND_BITS = 53
    """Bits in the significand of a Float64, the implicit leading one
    included."""
    comptime _MIN_FLOAT_EXPONENT = -1074
    """The exponent every Float64 subnormal is written at: the smallest
    positive Float64 is 1 * 2^-1074."""
    comptime _MAX_FLOAT_EXPONENT = 971
    """The largest exponent a 53-bit significand can carry before the value
    leaves the range of a Float64."""
    comptime _FLOAT_INFINITY_BITS = UInt64(0x7FF0_0000_0000_0000)
    """The bit pattern of a positive Float64 infinity."""

    # ===------------------------------------------------------------------=== #
    # Constants
    # ===------------------------------------------------------------------=== #

    @staticmethod
    def zero() -> Self:
        """Returns the value 0/1.

        Returns:
            A Rational representing zero.
        """
        return Self(BigInt.zero(), BigInt.one(), raw=True)

    @staticmethod
    def one() -> Self:
        """Returns the value 1/1.

        Returns:
            A Rational representing one.
        """
        return Self(BigInt.one(), BigInt.one(), raw=True)

    @staticmethod
    def two() -> Self:
        """Returns the value 2/1.

        Returns:
            A Rational representing two.
        """
        return Self(BigInt(UInt32(2)), BigInt.one(), raw=True)

    @staticmethod
    def minus_one() -> Self:
        """Returns the value -1/1.

        Returns:
            A Rational representing minus one.
        """
        return Self(BigInt.negative_one(), BigInt.one(), raw=True)

    @staticmethod
    def one_half() -> Self:
        """Returns the value 1/2.

        Returns:
            A Rational representing one half.
        """
        return Self(BigInt.one(), BigInt(UInt32(2)), raw=True)

    @staticmethod
    def one_third() -> Self:
        """Returns the value 1/3.

        Returns:
            A Rational representing one third.
        """
        return Self(BigInt.one(), BigInt(UInt32(3)), raw=True)

    # ===------------------------------------------------------------------=== #
    # Constructors
    # ===------------------------------------------------------------------=== #

    def __init__(
        out self, numerator: BigInt, denominator: BigInt
    ) raises BaseError:
        """Initializes a rational number from a numerator and denominator.

        The result is automatically normalized to lowest terms with a
        positive denominator.

        Args:
            numerator: The numerator.
            denominator: The denominator (must not be zero).

        Raises:
            ZeroDivisionError: If the denominator is zero.
        """
        if denominator.is_zero():
            raise ZeroDivisionError(
                message="Rational denominator cannot be zero",
                function="Rational.__init__()",
            )

        if numerator.is_zero():
            self.numerator = BigInt()
            self.denominator = BigInt(UInt32(1))
            return

        self.numerator = numerator.copy()
        self.denominator = denominator.copy()
        self._normalize()

    @implicit
    def __init__(out self, value: BigInt):
        """Initializes a rational number from an integer (denominator = 1).

        Args:
            value: The integer value.

        Notes:
            The conversion is implicit, since it loses nothing: a `BigInt` can
            be used wherever a `Rational` is expected, so `x + n` and `n + x`
            work for a `BigInt` `n` as they do for an `Int`.
        """
        self.numerator = value.copy()
        self.denominator = BigInt(UInt32(1))

    @implicit
    def __init__[
        v: __mlir_type.`!pop.int_literal`
    ](out self, value: IntLiteral[v]):
        """Initializes a rational number from an integer literal of any size
        (denominator = 1).

        Without it a literal wider than `Int` would go through the `Scalar`
        constructor and lose its high bits.

        Parameters:
            v: The literal's compile-time value.

        Args:
            value: The integer literal.
        """
        self.numerator = BigInt(value)
        self.denominator = BigInt(UInt32(1))

    @implicit
    def __init__(out self, value: Scalar) where value.dtype.is_integral():
        """Initializes a rational number from an integral scalar
        (denominator = 1). This includes all SIMD integral types, such as
        Int8, Int16, UInt32, etc.

        Constraints:
            The dtype of the scalar must be integral. A floating-point value
            is not accepted here, because whether `Rational(0.1)` should mean
            1/10 or the binary float that literal denotes is a question the
            caller has to answer: use `from_float_scalar()` for the latter and
            `Rational("0.1")` for the former.

        Args:
            value: The integral scalar value to convert.
        """
        self = Self.from_integral_scalar(value)

    def __init__(
        out self, var numerator: BigInt, var denominator: BigInt, *, raw: Bool
    ):
        """Initializes a Rational without normalization.
        Caller must ensure the invariants hold.

        Args:
            numerator: The numerator (already in lowest terms).
            denominator: The denominator (already positive, coprime with numerator).
            raw: This is a raw constructor without normalization.
                Caller must ensure invariants.

        Returns:
            A new Rational.
        """
        self.numerator = numerator^
        self.denominator = denominator^

    def __init__(out self, value: String) raises BaseError:
        """Initializes a rational number from a string representation.
        See `from_string()` for the accepted formats.

        Args:
            value: The string representation, e.g. "3/7", "1.5", "-42",
                "7e-3".

        Raises:
            ValueError: If the string cannot be parsed as a rational.
            ZeroDivisionError: If the parsed denominator is zero.
            OverflowError: If the exponent is too large.
        """
        self = Self.from_string(value)

    def __init__(
        out self,
        value: String,
        *,
        separator: String,
        decimal_point: String = ".",
    ) raises BaseError:
        """Reads a rational number with a declared separator.

        `Rational("1,234/5", separator=",")` is `1234/5`.

        Args:
            value: The text.
            separator: The character that groups the digits, such as `","`. A
                comma or a point can only group the whole part. Empty if there
                is none; `1_000` needs no separator.
            decimal_point: The character before the fraction.

        Raises:
            ValueError: If the text is not a number written that way, or the two
                characters cannot be used.
            OverflowError: If the exponent is too large.
        """
        var slash = value.find("/")
        if not slash:
            self = Self.from_string(
                plain_number(value, separator, decimal_point)
            )
            return
        # Each side on its own, as there may be spaces around the "/".
        self = Self.from_string(
            String(
                plain_number(
                    value[byte = : slash.value()], separator, decimal_point
                ),
                "/",
                plain_number(
                    value[byte = slash.value() + 1 :], separator, decimal_point
                ),
            )
        )

    def __init__(
        out self,
        value: String,
        *,
        decimal_point: String,
    ) raises BaseError:
        """Reads a rational number with a declared decimal point and no separator.

        Args:
            value: The text.
            decimal_point: The character before the fraction, such as `","`.

        Raises:
            ValueError: If the text is not a number written that way, or the
                character cannot be used.
            OverflowError: If the exponent is too large.
        """
        self = Self(value, separator="", decimal_point=decimal_point)

    def __init__(out self, value: BigDecimal) raises BaseError:
        """Initializes a rational number from a decimal, losslessly.

        Args:
            value: The decimal value to convert.

        Raises:
            BaseError: If the conversion fails.
        """
        self = Self.from_bigdecimal(value)

    # ===------------------------------------------------------------------=== #
    # Constructing methods that are not dunders
    # ===------------------------------------------------------------------=== #

    @staticmethod
    def from_integral_scalar[
        dtype: DType, //
    ](value: Scalar[dtype]) -> Self where dtype.is_integral():
        """Creates a Rational from an integral scalar, with denominator 1.
        This includes all SIMD integral types:
        Int8, Int16, Int32, Int64, Int128, Int256,
        UInt8, UInt16, UInt32, UInt64, UInt128, UInt256,
        and the platform-sized Int (DType.int) and UInt (DType.uint).

        Constraints:
            The dtype must be integral.

        Args:
            value: The Scalar value to be converted to Rational.

        Returns:
            The value as a Rational, already in lowest terms.

        Parameters:
            dtype: The data type of the scalar value.
        """
        return Self(BigInt.from_integral_scalar(value))

    @staticmethod
    def from_string(value: StringSpan) raises BaseError -> Self:
        """Creates a Rational from a string representation.

        Two forms are accepted:

        - A single decimal literal, e.g. "42", "-1.5", "7e-3". It is read
          exactly, so "1.5" is 3/2 and "7e-3" is 7/1000.
        - Two decimal literals separated by "/", e.g. "3/7". Each side is
          read exactly and the first is divided by the second, so "3/7" is
          3/7 and "1.5/2.5" is 3/5.

        Each side accepts everything `BigDecimal` accepts, including signs,
        underscores, scientific notation and whitespace around it.

        Args:
            value: The string to parse, e.g. "3/7", "1.5", "-42", "7e-3".

        Returns:
            The parsed value, in lowest terms.

        Raises:
            ValueError: If the string is not one of the two forms above.
            ZeroDivisionError: If the denominator is zero.
            OverflowError: If the exponent is too large.
        """
        var found = value.find("/")

        if not found:
            return Self._from_decimal_literal(value)

        var separator = found.value()
        if value.find("/", separator + 1):
            raise ValueError(
                function="Rational.from_string(value: String)",
                message=(
                    'The input value "'
                    + value
                    + '" cannot be parsed as a rational.\n'
                    + 'It contains more than one "/".'
                ),
            )

        if separator == 0 or separator == value.byte_length() - 1:
            raise ValueError(
                function="Rational.from_string(value: String)",
                message='"' + value + '" has nothing on one side of the "/".',
            )

        var numerator = Self._from_decimal_literal(
            String(value[byte=:separator])
        )
        var denominator = Self._from_decimal_literal(
            String(value[byte = separator + 1 :])
        )

        if denominator.is_zero():
            raise ZeroDivisionError(
                function="Rational.from_string(value: String)",
                message=(
                    'The input value "' + value + '" has a zero denominator.'
                ),
            )

        return numerator / denominator

    @staticmethod
    def _from_decimal_literal(value: StringSpan) raises BaseError -> Self:
        """Reads one decimal literal exactly, as a Rational.

        Args:
            value: The decimal literal, i.e. one side of a "p/q" string, or
                the whole string when there is no "/".

        Returns:
            The exact value of the literal.

        Raises:
            ValueError: If `value` is not a decimal literal.
        """
        return Self.from_bigdecimal(BigDecimal(value))

    @staticmethod
    def from_bigdecimal(value: BigDecimal) raises BaseError -> Self:
        """Creates a Rational from a BigDecimal, losslessly.

        A decimal is `coefficient * 10^(-scale)`, which is already a
        fraction, so the conversion is exact for every input.

        Args:
            value: The decimal value to convert.

        Returns:
            The same value as a Rational in lowest terms.

        Raises:
            BaseError: If the underlying integer arithmetic fails.
        """
        var numerator = BigInt.from_biguint(value.coefficient, value.sign)

        if value.scale > 0:
            return Self(numerator, BigInt(10) ** value.scale)

        if value.scale < 0:
            # A negative scale means trailing zeros: 4.2E+4 is 42 * 10^3.
            numerator = numerator * (BigInt(10) ** (-value.scale))

        return Self(numerator)

    @staticmethod
    def from_float_scalar[
        dtype: DType, //
    ](
        value: Scalar[dtype]
    ) raises BaseError -> Self where dtype.is_floating_point():
        """Creates a Rational from a floating-point scalar, losslessly.
        This includes all SIMD floating-point types, such as Float16,
        BFloat16, Float32, Float64, and the 8-bit formats.

        Every finite binary float is a fraction whose denominator is a power
        of two, so the result is the exact value of `value`, not the decimal
        literal that was written to produce it: `from_float_scalar(0.1)` is
        3602879701896397/36028797018963968, not 1/10.

        Constraints:
            The dtype must be floating-point.

        Args:
            value: The floating-point value to convert.

        Returns:
            The exact value of `value` as a Rational in lowest terms.

        Raises:
            ValueError: If `value` is infinite or NaN, neither of which
                is a rational number.

        Parameters:
            dtype: The data type of the scalar value.

        Notes:

        Every narrower binary format is a subset of Float64 - fewer
        significand bits and a narrower exponent range - so widening first is
        exact, and one decoder then serves them all.
        """
        var widened = value.cast[DType.float64]()
        var bits = widened.to_bits()
        var exponent_field = Int((bits >> 52) & 0x7FF)
        var mantissa_field = bits & 0x000F_FFFF_FFFF_FFFF
        var negative = Bool((bits >> 63) != 0)

        if exponent_field == 0x7FF:
            raise ValueError(
                function="Rational.from_float_scalar(value: Scalar[dtype])",
                message=(
                    "The input value "
                    + String(value)
                    + " is not a rational number."
                ),
            )

        var mantissa = UInt64(mantissa_field)
        var exponent: Int
        if exponent_field == 0:
            # Subnormal: no implicit leading bit, fixed exponent.
            exponent = -1074
        else:
            # Normal: restore the implicit leading bit. The bias is 1023 and
            # the mantissa is read as a 53-bit integer, hence 1023 + 52.
            mantissa |= UInt64(1) << 52
            exponent = exponent_field - 1075

        if mantissa == 0:
            return Self.zero()

        var numerator = BigInt(mantissa)
        if negative:
            numerator = -numerator

        if exponent >= 0:
            return Self(numerator << exponent)

        return Self(numerator, BigInt(1) << (-exponent))

    # ===------------------------------------------------------------------=== #
    # Normalization
    # ===------------------------------------------------------------------=== #

    def _normalize(mut self) raises BaseError:
        """Normalizes the fraction to lowest terms with positive denominator.

        Ensures:
            1. gcd(|numerator|, denominator) == 1
            2. denominator > 0
            3. Zero is represented as 0/1
        """
        # Ensure denominator is positive
        if self.denominator.is_negative():
            self.numerator = -self.numerator
            self.denominator = -self.denominator

        # Reduce to lowest terms
        # TODO: This can be optimized by several methods. I can figure out some
        #   methods, but need to do some research to figure out which is the best.
        # 1. Prime factorization of numerator and denominator, cancel common factors.
        # 2. Combine gcd with division.
        # 3. Since we know that the division will be exact, we can add a method
        #   to BigInt, e.g., `exact_divide`. The user must ensure the exactness.
        var g = gcd(self.numerator, self.denominator)
        if g > BigInt(1):
            self.numerator = self.numerator // g
            self.denominator = self.denominator // g

    # ===------------------------------------------------------------------=== #
    # Lifecycle: copy
    # ===------------------------------------------------------------------=== #

    def copy(self) -> Self:
        """Returns a deep copy.

        Returns:
            A copy of this Rational.
        """
        return Self(self.numerator.copy(), self.denominator.copy(), raw=True)

    # ===------------------------------------------------------------------=== #
    # String / display
    # ===------------------------------------------------------------------=== #

    @no_inline
    def __str__(self) -> String:
        """Returns the string representation in the form "p/q" or "p" if integer.

        Returns:
            The string representation.
        """
        return String(self)

    @no_inline
    def __repr__(self) -> String:
        """Returns the repr string in the form "Rational(p, q)".

        Returns:
            The repr string.
        """
        return (
            "Rational("
            + self.numerator.to_string()
            + ", "
            + self.denominator.to_string()
            + ")"
        )

    def write_to[W: Writer](self, mut writer: W):
        """Writes the string representation to a writer.

        If the denominator is 1, writes just the numerator.
        Otherwise writes "numerator/denominator".

        Parameters:
            W: A type conforming to the `Writer` interface.

        Args:
            writer: The writer instance.
        """
        writer.write(self.numerator.to_string())
        if not self.denominator.is_one():
            writer.write("/", self.denominator.to_string())

    # ===------------------------------------------------------------------=== #
    # Type-transfer dunders and other type-transfer methods
    # ===------------------------------------------------------------------=== #

    def __float__(self) raises -> Float64:
        """Converts the Rational to a floating-point number.
        See `to_float()` for more information.

        Returns:
            The nearest Float64 to this value.

        Raises:
            Error: If the underlying arithmetic fails.
        """
        return self.to_float()

    def __int__(self) raises -> Int:
        """Returns the value truncated toward zero, as an Int.
        See `to_int()` for more information.

        Returns:
            The truncated value.

        Raises:
            OverflowError: If the truncated value exceeds the size of Int.
        """
        return self.to_int()

    def to_float(self) raises BaseError -> Float64:
        """Returns the nearest Float64 to this value.

        The result is correctly rounded. The division is carried out on the
        exact integers and the 53-bit significand is rounded once, ties to
        even, so no intermediate is rounded twice. A value too large for a
        Float64 becomes `inf`, matching `BigInt.__float__()`; one too small
        becomes zero.

        Returns:
            The nearest Float64, ties to even.

        Raises:
            BaseError: If the underlying arithmetic fails.
        """
        if self.numerator.is_zero():
            return Float64(0)

        var negative = self.numerator.is_negative()
        var dividend = abs(self.numerator)
        var divisor = self.denominator.copy()

        # |numerator| / denominator lies in (2^(b - 1), 2^(b + 1)) for
        # b = bits(numerator) - bits(denominator), so scaling by this shift
        # leaves a quotient of 53 or 54 bits.
        var shift = Self._SIGNIFICAND_BITS - (
            dividend.bit_length() - divisor.bit_length()
        )
        var division = Self._shifted_divmod(dividend, divisor, shift)
        if division[0].bit_length() > Self._SIGNIFICAND_BITS:
            # One bit too many: take one binary place back and redo it.
            shift -= 1
            division = Self._shifted_divmod(dividend, divisor, shift)

        # The value is now `significand * 2^exponent`.
        var exponent = -shift
        if exponent < Self._MIN_FLOAT_EXPONENT:
            # Below the smallest normal Float64. Such a value is held with
            # fewer than 53 bits, so the significand has to be rounded at the
            # fixed exponent of the subnormal range instead.
            exponent = Self._MIN_FLOAT_EXPONENT
            division = Self._shifted_divmod(dividend, divisor, -exponent)

        var significand = division[0].copy()
        var remainder = division[1].copy()

        if not remainder.is_zero():
            # `2 * remainder` against the divisor is the exact comparison of
            # the dropped tail against one half of the last kept bit.
            var half = (remainder * BigInt(2)).compare(division[2])
            if (half > 0) or (
                half == 0 and not (significand % BigInt(2)).is_zero()
            ):
                significand = significand + BigInt(1)
                if significand.bit_length() > Self._SIGNIFICAND_BITS:
                    # The significand reached 2^53: carry it to the exponent.
                    significand = significand >> 1
                    exponent += 1

        var bits: UInt64
        if exponent > Self._MAX_FLOAT_EXPONENT:
            bits = Self._FLOAT_INFINITY_BITS
        else:
            # A 53-bit significand at `exponent` is written with its leading
            # bit implicit and `exponent + 1075` in the exponent field; a
            # shorter one, which only happens at the subnormal exponent,
            # keeps every bit and leaves that field zero. Adding the fields
            # rather than packing them gets both cases right, because the
            # leading bit of a 53-bit significand carries into the field
            # exactly where the implicit bit would have been dropped.
            bits = UInt64(significand.to_int()) + (
                UInt64(exponent - Self._MIN_FLOAT_EXPONENT) << 52
            )

        if negative:
            bits |= UInt64(1) << 63

        return bitcast[DType.float64](bits)

    @staticmethod
    def _shifted_divmod(
        dividend: BigInt, divisor: BigInt, shift: Int
    ) raises BaseError -> Tuple[BigInt, BigInt, BigInt]:
        """Divides `dividend * 2^shift` by `divisor`, exactly.

        A negative `shift` scales the divisor instead, which is the same
        quotient without the fractional shift.

        Args:
            dividend: The dividend, before scaling.
            divisor: The divisor, before scaling.
            shift: The power of two to scale the dividend by.

        Returns:
            The quotient, the remainder, and the scaled divisor, which the
            caller needs in order to weigh the remainder against it.

        Raises:
            BaseError: If the underlying division fails.
        """
        var scaled_dividend = dividend.copy()
        var scaled_divisor = divisor.copy()
        if shift >= 0:
            scaled_dividend = dividend << shift
        else:
            scaled_divisor = divisor << (-shift)

        var division = scaled_dividend.__divmod__(scaled_divisor)
        return (division[0].copy(), division[1].copy(), scaled_divisor^)

    def to_integer(self) raises BaseError -> BigInt:
        """Returns the value truncated toward zero, as a BigInt.

        Truncation, not flooring: `(-7/2).to_integer()` is -3, as
        `math.trunc()` gives in Python.

        Returns:
            The integer part of this value.

        Raises:
            BaseError: If the underlying division fails.
        """
        return self.numerator.truncate_divide(self.denominator)

    def to_int(self) raises BaseError -> Int:
        """Returns the value truncated toward zero, as an Int.

        Returns:
            The integer part of this value.

        Raises:
            OverflowError: If the truncated value exceeds the size of Int.
        """
        return self.to_integer().to_int()

    def to_bigdecimal(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> BigDecimal:
        """Returns this value as a BigDecimal of at most `precision` digits.

        The division is carried out on the exact integers and rounded once,
        by `rounding_mode`, so there is no intermediate result to round
        twice. Where the value has an exact decimal form within `precision`
        significant digits, that form is returned with no trailing padding:
        `Rational(1, 2).to_bigdecimal()` is `0.5`, not `0.500...0`.

        Args:
            precision: The maximum number of significant digits. Must be
                positive.
            rounding_mode: How to round a value that needs more digits than
                `precision`.

        Returns:
            The value as a BigDecimal.

        Raises:
            ValueError: If `precision` is not positive.
            BaseError: If the underlying integer arithmetic fails.
        """
        return BigDecimal.from_fraction(
            self.numerator, self.denominator, precision, rounding_mode
        )

    def to_bigfloat(
        self,
        precision: Int = BIGFLOAT_PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> BigFloat:
        """Returns the nearest BigFloat of `precision` bits to this value.

        The quotient is rounded once, from the exact integers. See
        `BigFloat.from_fraction()`.

        Args:
            precision: How many bits the result keeps. Must be positive.
            rounding_mode: Which way to round.

        Returns:
            The value as a BigFloat.

        Raises:
            ValueError: If `precision` is not positive.
            BaseError: If the underlying arithmetic fails.
        """
        return BigFloat.from_fraction(
            self.numerator, self.denominator, precision, rounding_mode
        )

    # ===------------------------------------------------------------------=== #
    # Comparison operators
    # ===------------------------------------------------------------------=== #

    def __eq__(self, other: Self) -> Bool:
        """Returns True if two rationals are equal.

        Since both are in lowest terms, we can compare directly.

        Args:
            other: The other rational.

        Returns:
            True if equal.
        """
        return (
            self.numerator == other.numerator
            and self.denominator == other.denominator
        )

    def __ne__(self, other: Self) -> Bool:
        """Returns True if two rationals are not equal.

        Args:
            other: The other rational.

        Returns:
            True if not equal.
        """
        return not self.__eq__(other)

    def __hash__[H: Hasher](self, mut hasher: H):
        """Hashes this number, so that it can be the key of a dictionary.

        A fraction is held in lowest terms with a positive denominator, so
        two equal fractions hold the same pair and the pair is all that is
        needed. Zero is `0/1`.

        Parameters:
            H: The hasher to use.

        Args:
            hasher: The hasher to feed.
        """
        self.numerator.__hash__(hasher)
        self.denominator.__hash__(hasher)

    def __lt__(self, other: Self) -> Bool:
        """Returns True if self < other.

        Compares by cross-multiplication: a/b < c/d iff a*d < c*b
        (since both denominators are positive).

        Args:
            other: The other rational.

        Returns:
            True if self is less than other.
        """
        return (
            self.numerator * other.denominator
            < other.numerator * self.denominator
        )

    def __le__(self, other: Self) -> Bool:
        """Returns True if self <= other.

        Args:
            other: The other rational.

        Returns:
            True if self is less than or equal to other.
        """
        return not other.__lt__(self)

    def __gt__(self, other: Self) -> Bool:
        """Returns True if self > other.

        Args:
            other: The other rational.

        Returns:
            True if self is greater than other.
        """
        return other.__lt__(self)

    def __ge__(self, other: Self) -> Bool:
        """Returns True if self >= other.

        Args:
            other: The other rational.

        Returns:
            True if self is greater than or equal to other.
        """
        return not self.__lt__(other)

    # ===------------------------------------------------------------------=== #
    # Unary operators
    # ===------------------------------------------------------------------=== #

    def __neg__(self) -> Self:
        """Returns the negation of this rational.

        Returns:
            The negated value.
        """
        if self.numerator.is_zero():
            return Self(BigInt(0), BigInt(1), raw=True)
        return Self(-self.numerator, self.denominator.copy(), raw=True)

    def __abs__(self) -> Self:
        """Returns the absolute value.

        Returns:
            The absolute value.
        """
        return Self(abs(self.numerator), self.denominator.copy(), raw=True)

    # ===------------------------------------------------------------------=== #
    # Arithmetic operators
    # ===------------------------------------------------------------------=== #

    def __add__(self, other: Self) raises BaseError -> Self:
        """Returns self + other.

        Args:
            other: The other rational.

        Returns:
            The sum.

        Raises:
            BaseError: Propagated from underlying BigInt arithmetic.
        """
        return Self._add_or_subtract(self, other, subtract=False)

    def __sub__(self, other: Self) raises BaseError -> Self:
        """Returns self - other.

        Args:
            other: The other rational.

        Returns:
            The difference.

        Raises:
            BaseError: Propagated from underlying BigInt arithmetic.
        """
        return Self._add_or_subtract(self, other, subtract=True)

    @staticmethod
    def _add_or_subtract(
        a: Self, b: Self, *, subtract: Bool
    ) raises BaseError -> Self:
        """Returns `a + b` or `a - b`, already in lowest terms.

        The obvious route - `(a.n*b.d +- b.n*a.d) / (a.d*b.d)` followed by
        `_normalize()` - forms a denominator as large as the product of the two
        and then pays a gcd over both full-width operands to throw most of it
        away again. Algorithm A of Knuth 4.5.1 gcds the *denominators* first,
        which is the same cancellation `__mul__` and `__truediv__` already do
        on the cross terms:

            g1 = gcd(a.d, b.d)
            g1 == 1  ->  (a.n*b.d +- b.n*a.d) / (a.d*b.d), already reduced
            else     ->  t = a.n*(b.d/g1) +- b.n*(a.d/g1)
                         g2 = gcd(t, g1)
                         t/g2  /  (a.d/g1)*(b.d/g2)

        Both branches return a fraction that is already in lowest terms, so
        neither pays a second gcd. When the denominators are coprime - the
        common case for unrelated values - the only gcd is the one on the
        denominators, and it is on operands no larger than the inputs.

        Args:
            a: The left operand.
            b: The right operand.
            subtract: If True, compute `a - b`; otherwise `a + b`.

        Returns:
            The sum or difference, in lowest terms with a positive denominator.

        Raises:
            BaseError: Propagated from underlying BigInt arithmetic.
        """
        var common = gcd(a.denominator, b.denominator)

        if common.is_one():
            var scaled_a = a.numerator * b.denominator
            var scaled_b = b.numerator * a.denominator
            var num = scaled_a - scaled_b if subtract else scaled_a + scaled_b
            var den = a.denominator * b.denominator
            return Self(num^, den^, raw=True)

        var a_den_reduced = a.denominator // common
        var b_den_reduced = b.denominator // common
        var scaled_a = a.numerator * b_den_reduced
        var scaled_b = b.numerator * a_den_reduced
        var t = scaled_a - scaled_b if subtract else scaled_a + scaled_b

        # Zero has a canonical representation of 0/1, which the general
        # expression below would not produce.
        if t.is_zero():
            return Self.zero()

        var residual = gcd(t, common)
        if residual.is_one():
            return Self(t^, a_den_reduced * b.denominator, raw=True)
        return Self(
            t // residual,
            a_den_reduced * (b.denominator // residual),
            raw=True,
        )

    def __mul__(self, other: Self) raises BaseError -> Self:
        """Returns self * other.

        Uses cross-GCD pre-reduction to keep intermediates small:
        gcd_ad = gcd(a, d), gcd_bc = gcd(b, c), then
        (a/gcd_ad * c/gcd_bc) / (d/gcd_ad * b/gcd_bc).

        Args:
            other: The other rational.

        Returns:
            The product.

        Raises:
            BaseError: Propagated from underlying BigInt arithmetic.
        """
        # (a/b) * (c/d) = (a*c) / (b*d) = (a/gcd_ad * c/gcd_bc) / (b/gcd_bc * d/gcd_ad)
        var gcd_ad = gcd(self.numerator, other.denominator)
        var gcd_bc = gcd(self.denominator, other.numerator)
        var num = (self.numerator // gcd_ad) * (other.numerator // gcd_bc)
        var den = (self.denominator // gcd_bc) * (other.denominator // gcd_ad)
        # Both inputs are in lowest terms, so after the two cancellations no
        # prime divides both parts: the result needs no further gcd. Both
        # denominators are positive and so is the gcd of anything with one, so
        # the sign is already in the numerator; and a zero factor leaves 0/1,
        # because the gcd of zero with the other denominator is that
        # denominator.
        return Self(num^, den^, raw=True)

    def __truediv__(self, other: Self) raises BaseError -> Self:
        """Returns self / other.

        Uses cross-GCD pre-reduction: reduce self.numerator with
        other.numerator, and self.denominator with other.denominator,
        then cross-multiply to keep intermediates small.

        Args:
            other: The other rational.

        Returns:
            The quotient.

        Raises:
            ZeroDivisionError: If other is zero.
        """
        if other.numerator.is_zero():
            raise ZeroDivisionError(
                message="Division by zero",
                function="Rational.__truediv__()",
            )
        # (a/b) / (c/d) = (a*d) / (b*c) = (a/gcd_ac * d/gcd_bd) / (b/gcd_bd * c/gcd_ac)
        var gcd_ac = gcd(self.numerator, other.numerator)
        var gcd_bd = gcd(self.denominator, other.denominator)
        var num = (self.numerator // gcd_ac) * (other.denominator // gcd_bd)
        var den = (self.denominator // gcd_bd) * (other.numerator // gcd_ac)
        # Already in lowest terms, as in `__mul__()`; only the sign of the
        # divisor's numerator may have landed in the denominator.
        if den.is_negative():
            return Self(-num, -den, raw=True)
        return Self(num^, den^, raw=True)

    def __floordiv__(self, other: Self) raises BaseError -> Self:
        """Returns the largest whole value at most `self / other`.

        Equivalent to `//` on Python's `Fraction`, except that the result is
        a `Rational` with a denominator of one rather than an integer, so
        that `//=` keeps the type. `to_integer()` gives the `BigInt`.

        Args:
            other: The divisor.

        Returns:
            The quotient, rounded toward negative infinity.

        Raises:
            ZeroDivisionError: If `other` is zero.
        """
        var division = self._floor_divmod(other)
        return Self(division[0].copy())

    def __mod__(self, other: Self) raises BaseError -> Self:
        """Returns `self - other * (self // other)`.

        Equivalent to `%` on Python's `Fraction`: the remainder is zero or has
        the sign of `other`, so `Frac(-7, 2) % 1` is `1/2`.

        Args:
            other: The divisor.

        Returns:
            The remainder, exact.

        Raises:
            ZeroDivisionError: If `other` is zero.
        """
        var division = self._floor_divmod(other)
        return Self(division[1].copy(), self.denominator * other.denominator)

    def __divmod__(self, other: Self) raises BaseError -> Tuple[Self, Self]:
        """Returns `(self // other, self % other)`, from one division.

        Args:
            other: The divisor.

        Returns:
            The quotient and the remainder.

        Raises:
            ZeroDivisionError: If `other` is zero.
        """
        var division = self._floor_divmod(other)
        return (
            Self(division[0].copy()),
            Self(division[1].copy(), self.denominator * other.denominator),
        )

    def _floor_divmod(
        self, other: Self
    ) raises BaseError -> Tuple[BigInt, BigInt]:
        """Divides `a/b` by `c/d` as the integers `a*d` and `c*b`.

        `a/b = (a*d) / (b*d)` and `c/d = (c*b) / (b*d)` share a denominator,
        so the flooring quotient of the two numerators is the quotient of the
        values, and their remainder is the numerator of the remainder over
        `b*d`. That is how Python's `Fraction` does it.

        Args:
            other: The divisor.

        Returns:
            The quotient and the numerator of the remainder over `b*d`.

        Raises:
            ZeroDivisionError: If `other` is zero.
        """
        if other.numerator.is_zero():
            raise ZeroDivisionError(
                message="Division by zero",
                function="Rational.__floordiv__() or __mod__()",
            )
        var division = (self.numerator * other.denominator).__divmod__(
            other.numerator * self.denominator
        )
        return (division[0].copy(), division[1].copy())

    # ===------------------------------------------------------------------=== #
    # Right-side arithmetic operators
    #
    # These make `1 + x` work as `x + 1` does. The left operand is an `Int`,
    # an integer literal or a `BigInt`, converted implicitly.
    # ===------------------------------------------------------------------=== #

    def __radd__(self, other: Self) raises BaseError -> Self:
        """Returns other + self.

        Args:
            other: The left operand.

        Returns:
            The sum.

        Raises:
            BaseError: Propagated from underlying BigInt arithmetic.
        """
        return Self._add_or_subtract(other, self, subtract=False)

    def __rsub__(self, other: Self) raises BaseError -> Self:
        """Returns other - self.

        Args:
            other: The left operand.

        Returns:
            The difference.

        Raises:
            BaseError: Propagated from underlying BigInt arithmetic.
        """
        return Self._add_or_subtract(other, self, subtract=True)

    def __rmul__(self, other: Self) raises BaseError -> Self:
        """Returns other * self.

        Args:
            other: The left operand.

        Returns:
            The product.

        Raises:
            BaseError: Propagated from underlying BigInt arithmetic.
        """
        return other.__mul__(self)

    def __rtruediv__(self, other: Self) raises BaseError -> Self:
        """Returns other / self.

        Args:
            other: The left operand.

        Returns:
            The quotient.

        Raises:
            ZeroDivisionError: If self is zero.
        """
        return other.__truediv__(self)

    def __rfloordiv__(self, other: Self) raises BaseError -> Self:
        """Returns other // self.

        Args:
            other: The left operand.

        Returns:
            The quotient, rounded toward negative infinity.

        Raises:
            ZeroDivisionError: If self is zero.
        """
        return other.__floordiv__(self)

    def __rmod__(self, other: Self) raises BaseError -> Self:
        """Returns other % self.

        Args:
            other: The left operand.

        Returns:
            The remainder, with the sign of self.

        Raises:
            ZeroDivisionError: If self is zero.
        """
        return other.__mod__(self)

    def __rdivmod__(self, other: Self) raises BaseError -> Tuple[Self, Self]:
        """Returns divmod(other, self).

        Args:
            other: The left operand.

        Returns:
            The quotient and the remainder.

        Raises:
            ZeroDivisionError: If self is zero.
        """
        return other.__divmod__(self)

    # ===------------------------------------------------------------------=== #
    # Query methods
    # ===------------------------------------------------------------------=== #

    def is_zero(self) -> Bool:
        """Returns True if the value is zero.

        Returns:
            True if numerator is zero.
        """
        return self.numerator.is_zero()

    def is_integer(self) -> Bool:
        """Returns True if the value is an integer (denominator == 1).

        Returns:
            True if the denominator is 1.
        """
        return self.denominator.is_one()

    def is_positive(self) -> Bool:
        """Returns True if the value is positive (> 0).

        Returns:
            True if positive.
        """
        return self.numerator.is_positive()

    def is_negative(self) -> Bool:
        """Returns True if the value is negative (< 0).

        Returns:
            True if negative.
        """
        return self.numerator.is_negative()

    def sign(self) -> Int:
        """Returns the sign of the rational: -1, 0, or 1.

        Returns:
            -1 if negative, 0 if zero, 1 if positive.
        """
        if self.numerator.is_zero():
            return 0
        if self.numerator.is_negative():
            return -1
        return 1

    def reciprocal(self) raises BaseError -> Self:
        """Returns the reciprocal (1/self).

        Returns:
            The reciprocal.

        Raises:
            ZeroDivisionError: If self is zero.
        """
        if self.numerator.is_zero():
            raise ZeroDivisionError(
                message="Cannot take reciprocal of zero",
                function="Rational.reciprocal()",
            )
        # No need to go through __init__ normalization since self is already
        # in lowest terms. Just need to handle sign convention.
        if self.numerator.is_negative():
            return Self(-self.denominator, -self.numerator, raw=True)
        return Self(self.denominator.copy(), self.numerator.copy(), raw=True)

    # ===------------------------------------------------------------------=== #
    # Powers
    # ===------------------------------------------------------------------=== #

    def __pow__(self, exponent: Int) raises BaseError -> Self:
        """Returns self raised to an integer power, exactly.

        A negative exponent inverts: `(a/b) ** -n` is `(b/a) ** n`, which is
        why only zero cannot take one.

        Args:
            exponent: The power to raise this value to.

        Returns:
            The power, in lowest terms.

        Raises:
            ZeroDivisionError: If self is zero and the exponent is negative.
            BaseError: Propagated from underlying BigInt arithmetic.
        """
        if exponent == 0:
            return Self.one()
        if self.numerator.is_zero():
            if exponent < 0:
                raise ZeroDivisionError(
                    message="Cannot raise zero to a negative power",
                    function="Rational.__pow__()",
                )
            return Self.zero()

        # A fraction in lowest terms stays in lowest terms when both parts
        # are raised to the same power, since the primes dividing each are
        # the ones that divided it before. So no gcd is needed here.
        if exponent > 0:
            return Self(
                self.numerator.power(exponent),
                self.denominator.power(exponent),
                raw=True,
            )

        var magnitude = -exponent
        var num = self.denominator.power(magnitude)
        var den = self.numerator.power(magnitude)
        if den.is_negative():
            return Self(-num, -den, raw=True)
        return Self(num^, den^, raw=True)

    def __pow__(self, exponent: BigInt) raises BaseError -> Self:
        """Returns self raised to an integer power, exactly.

        Args:
            exponent: The power to raise this value to.

        Returns:
            The power, in lowest terms.

        Raises:
            ZeroDivisionError: If self is zero and the exponent is negative.
            OverflowError: If the exponent does not fit in an `Int` and the
                answer is not one of the three the value settles by itself.
            BaseError: Propagated from underlying BigInt arithmetic.

        Notes:

        Only nought, one and minus one have a power for every exponent a
        `BigInt` can hold. Anything else raised to such an exponent has more
        digits than there is memory, so the exponent is taken as an `Int` and
        refused when it does not fit -- which is the honest answer, rather
        than an allocation that cannot succeed.
        """
        if exponent.is_zero():
            return Self.one()
        if self.denominator.is_one():
            if self.numerator.is_zero():
                if exponent.is_negative():
                    raise ZeroDivisionError(
                        message="Cannot raise zero to a negative power",
                        function="Rational.__pow__()",
                    )
                return Self.zero()
            if self.numerator.is_one():
                return Self.one()
            if self.numerator == BigInt(-1):
                if test_bit(exponent, 0):
                    return Self.minus_one()
                return Self.one()
        return self.__pow__(exponent.to_int())

    def __ipow__(mut self, exponent: Int) raises BaseError:
        """Raises this value to an integer power in place.

        Args:
            exponent: The power to raise this value to.

        Raises:
            ZeroDivisionError: If self is zero and the exponent is negative.
            BaseError: Propagated from underlying BigInt arithmetic.
        """
        self = self.__pow__(exponent)

    # ===------------------------------------------------------------------=== #
    # Rounding to a whole number
    #
    # None of the four raises, so `floor()`, `ceil()`, `trunc()` and
    # `round()` take a `Rational` as they take a `Float64`. Each divides by
    # the denominator, which this type keeps positive, so the division
    # cannot fail; where the arithmetic underneath says otherwise, these
    # abort with that message rather than return a value they did not round.
    # ===------------------------------------------------------------------=== #

    def __floor__(self) -> Self:
        """Returns the largest whole value at most this one.

        Equivalent to `math.floor()` in Python.

        Returns:
            The value, with a denominator of one.
        """
        try:
            return Self(self.numerator // self.denominator)
        except error:
            abort(String("Rational.__floor__(): ") + String(error))

    def __ceil__(self) -> Self:
        """Returns the smallest whole value at least this one.

        Equivalent to `math.ceil()` in Python.

        Returns:
            The value, with a denominator of one.
        """
        try:
            return Self(self.numerator.ceil_divide(self.denominator))
        except error:
            abort(String("Rational.__ceil__(): ") + String(error))

    def __trunc__(self) -> Self:
        """Returns this value with its fractional part dropped.

        Equivalent to `math.trunc()` in Python: the rounding is toward zero,
        so `(-7/2).__trunc__()` is -3 where `__floor__()` is -4.

        Returns:
            The value, with a denominator of one.
        """
        try:
            return Self(self.to_integer())
        except error:
            abort(String("Rational.__trunc__(): ") + String(error))

    def _rounded_half_even(self) raises BaseError -> BigInt:
        """Returns the nearest whole value, halves going to the even one.

        Returns:
            The nearest integer, as a BigInt.

        Raises:
            BaseError: Propagated from underlying BigInt arithmetic.

        Notes:

        The remainder of a flooring division is never negative, so the same
        comparison decides the rounding above and below zero: twice it
        against the denominator, and the halves by whether the quotient is
        already even.
        """
        var whole = self.numerator // self.denominator
        var rest = self.numerator - whole * self.denominator
        var twice = rest + rest
        if twice < self.denominator:
            return whole^
        if twice > self.denominator:
            return whole + BigInt.one()
        if test_bit(whole, 0):
            return whole + BigInt.one()
        return whole^

    def __round__(self) -> Self:
        """Returns the nearest whole value, halves going to the even one.

        Equivalent to `round()` in Python, which rounds `1/2` to nought and
        `5/2` to two rather than away from zero.

        Returns:
            The value, with a denominator of one.
        """
        try:
            return Self(self._rounded_half_even())
        except error:
            abort(String("Rational.__round__(): ") + String(error))

    def __round__(self, ndigits: Int) -> Self:
        """Returns this value rounded to `ndigits` decimal places.

        Equivalent to `round(x, n)` in Python, halves going to the even
        digit. A negative `ndigits` rounds above the decimal point, so
        `round(1350, -2)` is 1400.

        Args:
            ndigits: The decimal places to keep.

        Returns:
            The rounded value, in lowest terms.
        """
        try:
            var ten = BigInt(10)
            if ndigits >= 0:
                var scale = ten.power(ndigits)
                var scaled = Self(
                    self.numerator * scale, self.denominator.copy(), raw=False
                )
                return Self(scaled._rounded_half_even(), scale)
            var scale = ten.power(-ndigits)
            var scaled = Self(
                self.numerator.copy(), self.denominator * scale, raw=False
            )
            return Self(scaled._rounded_half_even() * scale)
        except error:
            abort(String("Rational.__round__(): ") + String(error))

    # ===------------------------------------------------------------------=== #
    # In-place operators
    # ===------------------------------------------------------------------=== #

    def __iadd__(mut self, other: Self) raises BaseError:
        """Adds `other` to this value in place.

        Args:
            other: The value to add.

        Raises:
            BaseError: Propagated from underlying BigInt arithmetic.
        """
        self = self + other

    def __isub__(mut self, other: Self) raises BaseError:
        """Subtracts `other` from this value in place.

        Args:
            other: The value to subtract.

        Raises:
            BaseError: Propagated from underlying BigInt arithmetic.
        """
        self = self - other

    def __imul__(mut self, other: Self) raises BaseError:
        """Multiplies this value by `other` in place.

        Args:
            other: The value to multiply by.

        Raises:
            BaseError: Propagated from underlying BigInt arithmetic.
        """
        self = self * other

    def __itruediv__(mut self, other: Self) raises BaseError:
        """Divides this value by `other` in place.

        Args:
            other: The value to divide by.

        Raises:
            ZeroDivisionError: If `other` is zero.
            BaseError: Propagated from underlying BigInt arithmetic.
        """
        self = self / other

    def __ifloordiv__(mut self, other: Self) raises BaseError:
        """Floor-divides this value by `other` in place.

        Args:
            other: The value to divide by.

        Raises:
            ZeroDivisionError: If `other` is zero.
        """
        self = self // other

    def __imod__(mut self, other: Self) raises BaseError:
        """Replaces this value by its remainder modulo `other`.

        Args:
            other: The divisor.

        Raises:
            ZeroDivisionError: If `other` is zero.
        """
        self = self % other

    # ===------------------------------------------------------------------=== #
    # Approximation
    # ===------------------------------------------------------------------=== #

    def limit_denominator(
        self, max_denominator: BigInt
    ) raises BaseError -> Self:
        """Returns the closest value whose denominator is at most the limit.

        Args:
            max_denominator: The largest denominator allowed, at least one.

        Returns:
            The closest rational with a denominator no larger than the limit.
            Where two are equally close, the one with the larger denominator
            is returned, which is what Python's `Fraction` does.

        Raises:
            ValueError: If `max_denominator` is below one.
            BaseError: Propagated from underlying BigInt arithmetic.

        Notes:

        This walks the continued fraction of the value, keeping the last two
        convergents. The denominators grow at least as fast as the
        Fibonacci numbers, so the walk is short even for a value whose own
        denominator is enormous, and every convergent is the closest
        approximation for any denominator up to its own -- which is what
        makes the two candidates at the end the only ones worth comparing.
        """
        if max_denominator < BigInt.one():
            raise ValueError(
                message="The largest denominator allowed must be at least one",
                function="Rational.limit_denominator()",
            )
        if self.denominator <= max_denominator:
            return self.copy()

        var p0 = BigInt.zero()
        var q0 = BigInt.one()
        var p1 = BigInt.one()
        var q1 = BigInt.zero()
        var n = self.numerator.copy()
        var d = self.denominator.copy()
        while True:
            var a = n // d
            var q2 = q0 + a * q1
            if q2 > max_denominator:
                break
            var p0_next = p1.copy()
            var q0_next = q1.copy()
            p1 = p0 + a * p1
            q1 = q2^
            p0 = p0_next^
            q0 = q0_next^
            var d_next = n - a * d
            n = d^
            d = d_next^

        # The two candidates: the last convergent, and the best value the
        # remaining room allows between it and the one before.
        var k = (max_denominator - q0) // q1
        var bound1 = Self(p0 + k * p1, q0 + k * q1)
        var bound2 = Self(p1, q1)
        if abs(bound2 - self) <= abs(bound1 - self):
            return bound2^
        return bound1^


comptime Frac = Rational
"""A short name for `Rational`, as `BInt` is for `BigInt`.

There is deliberately no `Fraction`: the name belongs to Python's module and
reads as the module rather than the type.
"""
