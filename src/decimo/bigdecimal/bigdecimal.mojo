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

"""Implements basic object methods for the BigDecimal type.

These methods include constructors, life time methods, output dunders,
type-transfer dunders, basic arithmetic operation dunders, comparison
operation dunders, and other dunders that implement traits, as well as
mathematical methods that do not implement a trait.
"""

from std import math, testing
from std.hash.hasher import Hasher
from std.memory import Pointer, unsafe_memcpy
from std.python import PythonObject

import decimo.bigdecimal.arithmetics as bigdecimal_arithmetics
import decimo.bigdecimal.cache as bigdecimal_cache
import decimo.bigdecimal.comparison as bigdecimal_comparison
import decimo.bigdecimal.constants as bigdecimal_constants
from decimo.bigdecimal.exponential import MathCache
import decimo.bigdecimal.exponential as bigdecimal_exponential
import decimo.bigdecimal.hyperbolic as bigdecimal_hyperbolic
import decimo.bigdecimal.rounding as bigdecimal_rounding
import decimo.bigdecimal.special as bigdecimal_special
import decimo.bigdecimal.trigonometric as bigdecimal_trigonometric
from decimo.bigint.bigint import BigInt
from decimo.bigint.number_theory import gcd
import decimo.biguint.arithmetics as biguint_arithmetics
from decimo.biguint.biguint import BigUInt
from decimo.errors import (
    BaseError,
    OverflowError,
    ValueError,
    ZeroDivisionError,
)
import decimo.ieee754 as ieee754
from decimo.numerals.chinese import ChineseNumeralStyle
import decimo.numerals.chinese as decimo_chinese
from decimo.rounding_mode import RoundingMode
from decimo.str import MAX_SCALE
import decimo.str as decimo_str
from decimo.traits import Numeric, Parsable, Rootable

# Type aliases for the arbitrary-precision decimal type.
# The names BigDecimal, Decimal, and BDec can be used interchangeably.
# The preferred name that is exposed to users is Decimal.
comptime Decimal = BigDecimal
"""An arbitrary-precision decimal, similar to Python's `decimal.Decimal`.

Examples:

```mojo
from decimo.prelude import *
print(Decimal("123.456"))  # Normal string representation
print(Decimal("1.23E+5"))  # Scientific notation
print(Decimal("-0.00100e-2"))  # Negative number with exponent
print(Decimal("12_345.678_9"))  # Underscores for readability
```

"""
comptime BDec = BigDecimal
"""An arbitrary-precision decimal, similar to Python's `decimal.Decimal`.

Examples:

```mojo
from decimo.prelude import *
print(Decimal("123.456"))  # Normal string representation
print(Decimal("1.23E+5"))  # Scientific notation
print(Decimal("-0.00100e-2"))  # Negative number with exponent
print(Decimal("12_345.678_9"))  # Underscores for readability
```

"""

comptime PRECISION = 28  # Same as Python's decimal module: 28 significant digits.
"""Default precision for BigDecimal operations.
This will be configurable in future when Mojo supports global variables.
"""


# [Mojo Miji]
# The name BigDecimal, Decimal, and BDec can be used interchangeably.
# They are just aliases for the same struct.
#
# Initially, I chose BigDecimal as the canonical name because it is the most
# descriptive and unambiguous.
#
# However, now I prefer to use Decimal as the canonical name for two reasons:
# First, it is more familiar to Python users (`decimal.Decimal`).
# Second, BigDecimal is a bit long to type, and in most cases, users just use
# the Decimal alias. Nevertheless, Mojo does not provide a complete docstring
# when users hover over the alias, so it is important to name the struct itself
# with a more popular name to provide better discoverability and documentation.
#
# Nevertheless, there is a Mojo compiler issue (still in v0.26.2) that, when
# I change the struct name to Decimal and make BigDecimal an alias, the compile
# fails at setting `--debug-level=full`. I could not tell why this happens,
# but it seems that the compiler gets confused about the alias and the struct
# name when other modules import BigDecimal instead of Decimal.
#
# Thus, for now I will keep the struct name as BigDecimal and make Decimal an
# alias, and wait for the Mojo compiler to fix this issue in the future.
struct BigDecimal(
    Absable,
    Comparable,
    Copyable,
    FloatableRaising,
    Hashable,
    IntableRaising,
    Movable,
    Numeric,
    Parsable,
    Rootable,
    Roundable,
    Writable,
):
    """An arbitrary-precision decimal, similar to Python's `decimal.Decimal`.

    Examples:

    ```mojo
    from decimo.prelude import *
    print(Decimal("123.456"))  # Normal string representation
    print(Decimal("1.23E+5"))  # Scientific notation
    print(Decimal("-0.00100e-2"))  # Negative number with exponent
    print(Decimal("12_345.678_9"))  # Underscores for readability
    ```

    """

    comptime Failure = BaseError
    """What an operation raises."""

    # NOTE:
    # Internal Representation:
    # - A base-10 unsigned integer (BigUInt) for coefficient.
    # - A Int value for the scale
    # - A Bool value for the sign.
    # Final value:
    # (-1)**sign * coefficient * 10^(-scale)

    # ===------------------------------------------------------------------=== #
    # Organization of fields and methods:
    # - Internal representation fields
    # - Constants (aliases)
    # - Special values (methods)
    # - Constructors and life time methods
    # - Constructing methods that are not dunders
    # - Output dunders, type-transfer dunders, and other type-transfer methods
    # - Basic unary arithmetic operation dunders
    # - Basic binary arithmetic operation dunders
    # - Basic binary arithmetic operation dunders with reflected operands
    # - Basic binary augmented arithmetic operation dunders
    # - Basic comparison operation dunders
    # - Other dunders that implements traits
    # - Mathematical methods that do not implement a trait (not a dunder)
    # - Other methods
    # - Internal methods
    # ===------------------------------------------------------------------=== #

    # Internal representation fields
    var coefficient: BigUInt
    """The coefficient of the BigDecimal."""
    var scale: Int
    """The scale of the BigDecimal."""
    var sign: Bool
    """Sign information."""

    # ===------------------------------------------------------------------=== #
    # Constructors and life time dunder methods
    # ===------------------------------------------------------------------=== #

    @always_inline
    @staticmethod
    def zero() -> Self:
        """Returns a BigDecimal with value 0.

        Returns:
            A `BigDecimal` with value 0.
        """
        return Self()

    @always_inline
    @staticmethod
    def one() -> Self:
        """Returns a BigDecimal with value 1.

        Returns:
            A `BigDecimal` with value 1.
        """
        return Self(BigUInt.one(), scale=0, sign=False)

    def __init__(out self):
        """Initializes to zero by default."""
        self.coefficient = BigUInt()
        self.scale = 0
        self.sign = False

    @implicit
    def __init__(out self, var coefficient: BigUInt):
        """Constructs a BigDecimal from a BigUInt object.

        Args:
            coefficient: The unsigned integer coefficient.
        """
        self.coefficient = coefficient^
        self.scale = 0
        self.sign = False

    def __init__(out self, var coefficient: BigUInt, scale: Int, sign: Bool):
        """Constructs a BigDecimal from its components.

        Args:
            coefficient: The unsigned integer coefficient.
            scale: The number of decimal places (power of 10 divisor).
            sign: Whether the value is negative.
        """
        self.coefficient = coefficient^
        self.scale = scale
        self.sign = sign

    @implicit
    def __init__(out self, value: BigInt):
        """Constructs a BigDecimal from an arbitrary-precision integer.

        Args:
            value: The `BigInt` to convert.
        """
        self.coefficient = value.to_biguint()
        self.scale = 0
        self.sign = value.sign

    @implicit
    def __init__[
        v: __mlir_type.`!pop.int_literal`
    ](out self, value: IntLiteral[v]):
        """Constructs a BigDecimal from an integer literal of any size.

        This is what lets a literal wider than `Int` be written directly:

        ```mojo
        var a: BigDecimal = 123456789012345678901234567890
        ```

        The literal's words are worked out at compile time, so there is no
        string parsing at run time and nothing can fail.

        Parameters:
            v: The literal's compile-time value.

        Args:
            value: The integer literal.
        """
        comptime L = IntLiteral[v]()
        comptime if L < 0:
            self = Self(BigUInt(-L), scale=0, sign=True)
        else:
            self = Self(BigUInt(L), scale=0, sign=False)

    def __init__(out self, value: StringSpan) raises BaseError:
        """Constructs a BigDecimal from a string representation.

        Args:
            value: The string to parse (e.g. "123.456" or "1.23E+5").

        Raises:
            ValueError: If the string does not represent a valid number.
            OverflowError: If the exponent is too large.
        """
        # The string is normalized with `decimo.str.parse_numeric_string()`.
        self = Self.from_string(value)

    @implicit
    def __init__[dtype: DType, //](out self, value: SIMD[dtype, 1]):
        """Constructs a BigDecimal from an integral scalar.
        This includes all SIMD integral types, such as Int8, Int16, UInt32, etc.

        Constraints:
            The dtype of the scalar must be integral.

        Parameters:
            dtype: The data type of the scalar.

        Args:
            value: The integral scalar to convert.
        """
        comptime assert dtype.is_integral(), (
            "\n***********************************************************\n"
            "BigDecimal does not allow floating-point numbers as input to\n"
            " avoid unintentional loss of precision. If you want to create\n"
            " a BigDecimal from a floating-point number, please consider\n"
            " wrapping it with quotation marks or using the\n"
            " `BigDecimal.from_float_scalar()` method instead.\n"
            "***********************************************************"
        )

        self = Self.from_integral_scalar(value)

    def __init__(out self, *, py: PythonObject) raises BaseError:
        """Constructs a BigDecimal from a Python Decimal object.

        Args:
            py: A Python `decimal.Decimal` object.

        Raises:
            ValueError: If the conversion from Python Decimal fails.
        """
        self = Self.from_python_decimal(py)

    # ===------------------------------------------------------------------=== #
    # Constructing methods that are not dunders
    # from_integral_scalar[dtype: DType](value: Scalar[dtype]) -> Self
    # from_float_scalar[dtype: DType](value: Scalar[dtype]) -> Self
    # from_string(value: String) -> Self
    # ===------------------------------------------------------------------=== #

    @staticmethod
    def from_raw_components(
        var words: List[BigUInt.Word], scale: Int = 0, sign: Bool = False
    ) -> Self:
        """**UNSAFE** Creates a BigDecimal from its raw components.
        The raw components are words, scale, and sign.

        Args:
            words: The raw words of the coefficient.
            scale: The scale of the BigDecimal.
            sign: The sign of the BigDecimal.

        Returns:
            A BigDecimal object constructed from the raw components.

        Notes:

        This method is unsafe because it does not check the validity of the
        words. It is the caller's responsibility to ensure that the words
        represent a valid BigUInt.
        """
        var coefficient = BigUInt(raw_words=words^)
        return Self(coefficient=coefficient^, scale=scale, sign=sign)

    @staticmethod
    def from_raw_components(
        word: BigUInt.Word, scale: Int = 0, sign: Bool = False
    ) -> Self:
        """**UNSAFE** Creates a BigDecimal from its raw components.
        The raw components are a single word, scale, and sign.

        Args:
            word: The single raw word for the coefficient.
            scale: The number of decimal places.
            sign: Whether the value is negative.

        Returns:
            A `BigDecimal` constructed from the raw components.
        """
        return Self(BigUInt(raw_words=[word]), scale, sign)

    @staticmethod
    def from_integral_scalar[
        dtype: DType, //
    ](value: Scalar[dtype]) -> Self where dtype.is_integral():
        """Initializes a BigDecimal from an integral scalar.
        This includes all SIMD integral types, such as Int8, Int16, UInt32, etc.

        Args:
            value: The Scalar value to be converted to BigDecimal.

        Returns:
            The BigDecimal representation of the Scalar value.

        Parameters:
            dtype: The data type of the scalar.
        """

        if value == 0:
            return Self(coefficient=BigUInt.zero(), scale=0, sign=False)

        return Self(
            coefficient=BigUInt.from_absolute_integral_scalar(value),
            scale=0,
            sign=True if value < 0 else False,
        )

    @staticmethod
    def from_float[
        dtype: DType, //
    ](
        value: Scalar[dtype]
    ) raises BaseError -> Self where dtype.is_floating_point():
        """Initializes a BigDecimal from a floating-point scalar.

        Deprecated: use `from_float_scalar()`, which is the name that lines up
        with `from_integral_scalar()`. This forwards to it unchanged.

        Args:
            value: The Scalar value to be converted to BigDecimal.

        Returns:
            The BigDecimal representation of the Scalar value.

        Raises:
            ValueError: If the value is NaN or infinite.

        Parameters:
            dtype: The data type of the scalar.
        """
        return Self.from_float_scalar(value)

    @staticmethod
    def from_float_scalar[
        dtype: DType, //
    ](
        value: Scalar[dtype]
    ) raises BaseError -> Self where dtype.is_floating_point():
        """Initializes a BigDecimal from a floating-point scalar, exactly.

        Args:
            value: The Scalar value to be converted to BigDecimal.

        Returns:
            The exact value of `value` as a BigDecimal.

        Raises:
            ValueError: If the value is NaN or infinite, neither of which is a
                decimal number.

        Parameters:
            dtype: The data type of the scalar.

        Notes:

        The result is the value the float actually holds, not the literal
        somebody wrote to produce it: `from_float_scalar(0.1)` is
        0.1000000000000000055511151231257827021181583404541015625, not 0.1.
        That is what `decimal.Decimal(0.1)` gives, and what `Rational`
        already gave, so all three now agree.

        Every finite binary float is `mantissa * 2^exponent`. When the
        exponent is not negative that is already an integer. When it is,
        `mantissa / 2^k` is `mantissa * 5^k / 10^k`, which is a coefficient of
        `mantissa * 5^k` read at scale `k` -- exact, and no division.

        Every narrower binary format is a subset of Float64 -- fewer
        significand bits and a narrower exponent range -- so widening first is
        exact, and one decoder serves them all.
        """
        var widened = value.cast[DType.float64]()
        var bits = widened.to_bits()
        var exponent_field = Int((bits >> 52) & 0x7FF)
        var mantissa_field = bits & 0x000F_FFFF_FFFF_FFFF
        var negative = Bool((bits >> 63) != 0)

        if exponent_field == 0x7FF:
            raise ValueError(
                message=(
                    "The value " + String(value) + " is not a decimal number."
                ),
                function="BigDecimal.from_float_scalar()",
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
            # Negative zero keeps its sign, which is both what
            # `decimal.Decimal(-0.0)` gives and what `from_string("-0.0")`
            # already gave here.
            return Self(coefficient=BigUInt.zero(), scale=0, sign=negative)

        # Reduce the fraction, the way `float.as_integer_ratio()` reports it:
        # a trailing zero bit in the mantissa is a factor of two that cancels
        # against the denominator. Without this, 0.5 would come back as
        # 5 * 10^52 at scale 53 instead of 5 at scale 1 -- the same value, but
        # padded with trailing zeros that `decimal.Decimal` does not produce.
        # It also keeps the coefficient small, so there is far less to
        # multiply.
        while exponent < 0 and (mantissa & 1) == 0:
            mantissa >>= 1
            exponent += 1

        var coefficient = BigUInt.from_unsigned_integral_scalar(mantissa)

        if exponent >= 0:
            _multiply_by_power_of_two(coefficient, exponent)
            return Self(coefficient=coefficient^, scale=0, sign=negative)

        _multiply_by_power_of_five(coefficient, -exponent)
        return Self(coefficient=coefficient^, scale=-exponent, sign=negative)

    @staticmethod
    def from_fraction(
        numerator: BigInt,
        denominator: BigInt,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns `numerator / denominator` to at most `precision` digits.

        The division is carried out on the exact integers and rounded once,
        by `rounding_mode`, so there is no intermediate result to round
        twice. Where the quotient has an exact decimal form within `precision`
        significant digits, that form is returned with no trailing padding:
        `from_fraction(1, 2)` is `0.5`, not `0.500...0`, as `Decimal(1) /
        Decimal(2)` is in Python.

        The fraction need not be in lowest terms, and the denominator may be
        negative. `Rational.to_bigdecimal()` is this method on the two parts
        of a rational.

        Args:
            numerator: The integer divided.
            denominator: The integer divided by. Must not be zero.
            precision: The maximum number of significant digits. Must be
                positive.
            rounding_mode: How to round a quotient that needs more digits than
                `precision`.

        Returns:
            The quotient as a BigDecimal.

        Raises:
            ZeroDivisionError: If `denominator` is zero.
            ValueError: If `precision` is not positive.
            BaseError: If the underlying integer arithmetic fails.
        """
        comptime function = (
            "BigDecimal.from_fraction(numerator: BigInt, denominator: BigInt,"
            " precision: Int, rounding_mode: RoundingMode)"
        )
        if denominator.is_zero():
            raise ZeroDivisionError(
                function=function, message="The denominator is zero."
            )
        if precision <= 0:
            raise ValueError(
                function=function,
                message=(
                    "The precision must be positive, got "
                    + String(precision)
                    + "."
                ),
            )

        if numerator.is_zero():
            return Self.zero()

        var sign = numerator.is_negative() != denominator.is_negative()
        var dividend = abs(numerator)
        var divisor = abs(denominator)

        # |numerator| / |denominator| lies in (10^(d - 1), 10^(d + 1)) for
        # d = digits(numerator) - digits(denominator), so scaling by this
        # exponent leaves a quotient of `precision` or `precision + 1` digits.
        var exponent = precision - (
            dividend.number_of_digits() - divisor.number_of_digits()
        )
        var scaled_dividend = dividend.copy()
        var scaled_divisor = divisor.copy()
        if exponent >= 0:
            scaled_dividend = dividend * (BigInt(10) ** exponent)
        else:
            scaled_divisor = divisor * (BigInt(10) ** (-exponent))

        var division = scaled_dividend.__divmod__(scaled_divisor)
        if division[0].number_of_digits() > precision:
            # One digit too many: take one decimal place back and redo it.
            exponent -= 1
            scaled_dividend = dividend.copy()
            scaled_divisor = divisor.copy()
            if exponent >= 0:
                scaled_dividend = dividend * (BigInt(10) ** exponent)
            else:
                scaled_divisor = divisor * (BigInt(10) ** (-exponent))
            division = scaled_dividend.__divmod__(scaled_divisor)

        var quotient = division[0].copy()
        var remainder = division[1].copy()

        if remainder.is_zero():
            # The value fits exactly. Drop the padding zeros the scaling
            # added, so that 1/2 reads as 0.5 rather than 0.500...0.
            while exponent > 0 and (quotient % BigInt(10)).is_zero():
                quotient = quotient // BigInt(10)
                exponent -= 1
        else:
            # `2 * remainder` against the divisor is the exact comparison of
            # the dropped tail against one half of the last kept digit.
            var half = (remainder * BigInt(2)).compare(scaled_divisor)
            var round_away: Bool
            if rounding_mode == RoundingMode.ROUND_DOWN:
                round_away = False
            elif rounding_mode == RoundingMode.ROUND_UP:
                round_away = True
            elif rounding_mode == RoundingMode.ROUND_CEILING:
                round_away = not sign
            elif rounding_mode == RoundingMode.ROUND_FLOOR:
                round_away = sign
            elif rounding_mode == RoundingMode.ROUND_HALF_UP:
                round_away = half >= 0
            elif rounding_mode == RoundingMode.ROUND_HALF_DOWN:
                round_away = half > 0
            else:  # ROUND_HALF_EVEN
                round_away = (half > 0) or (
                    half == 0 and not (quotient % BigInt(2)).is_zero()
                )

            if round_away:
                quotient = quotient + BigInt(1)
                if quotient.number_of_digits() > precision:
                    # 999...9 became 1000...0: drop the digit it gained.
                    quotient = quotient // BigInt(10)
                    exponent -= 1

        return Self(
            coefficient=quotient.to_biguint(),
            scale=exponent,
            sign=sign,
        )

    @staticmethod
    def from_string(value: StringSpan) raises BaseError -> Self:
        """Initializes a BigDecimal from a string representation.
        The string is normalized with `decimo.str.parse_numeric_string()`.

        Args:
            value: The string representation of the BigDecimal.

        Returns:
            The BigDecimal representation of the string.

        Raises:
            ValueError: If the string does not represent a valid number.
            OverflowError: If the exponent is too large.
        """
        # Nearly every string a program parses is a sign, some digits and at
        # most one point: no exponent, no separators, nothing to normalize.
        # That shape can go straight into the words, where the general parser
        # first writes a `List[UInt8]` of one digit per byte and then reads it
        # back. Anything else falls through to it.
        var packed = _from_plain_string(value)
        if packed:
            return packed.take()

        var _tuple = decimo_str.parse_numeric_string(value)
        ref coef: List[UInt8] = _tuple[0]
        var scale: Int = _tuple[1]
        var sign: Bool = _tuple[2]

        var number_of_digits = len(coef)
        var number_of_words = math.ceildiv(
            number_of_digits, BigUInt.DIGITS_PER_WORD
        )

        # Packed straight into the coefficient. Filling a `List[BigUInt.Word]` and
        # handing it to `raw_words=` allocated once for the list and again to
        # copy it into place.
        var coefficient = BigUInt(uninitialized_capacity=number_of_words)

        var end: Int = number_of_digits
        var start: Int
        while end >= BigUInt.DIGITS_PER_WORD:
            start = end - BigUInt.DIGITS_PER_WORD
            var word: BigUInt.Word = 0
            for i in range(start, end):
                word = word * 10 + BigUInt.Word(coef[i])
            coefficient.words.append(word)
            end = start
        if end > 0:
            var word: BigUInt.Word = 0
            for i in range(end):
                word = word * 10 + BigUInt.Word(coef[i])
            coefficient.words.append(word)

        coefficient.remove_leading_empty_words()

        return Self(coefficient=coefficient^, scale=scale, sign=sign)

    @staticmethod
    def from_python_decimal(value: PythonObject) raises BaseError -> Self:
        """Initializes a BigDecimal from a Python Decimal object.
        Only finite Decimal values are supported for conversion.

        Args:
            value: A Python Decimal object (from decimal module).

        Returns:
            The BigDecimal representation of the Python Decimal.

        Raises:
            ValueError: If the conversion from Python Decimal fails, or if
                the as_tuple() method returns invalid data.

        Examples:
        ```mojo
        from std.python import Python
        from decimo.prelude import *

        def main() raises:
            var decimal = Python.import_module("decimal")
            var py_dec = decimal.Decimal("123.456")
            var mojo_dec = BigDecimal.from_python_decimal(py_dec)
            print(mojo_dec)  # 123.456
        ```
        End of examples.

        Notes:

        This method uses Python's `as_tuple()` API to extract the decimal's
        components: (sign, digits, exponent). The digits are individual
        base-10 digits (0-9), not the internal limb representation.

        Why use as_tuple() instead of direct memory copy?

        Python's decimal module (libmpdec) uses a base-10^9 representation
        on 64-bit systems (base 10^4 on 32-bit), which matches BigDecimal's
        internal representation. Theoretically, we could directly memcpy the
        internal limbs for better performance.

        However, this approach is NOT used because:

        1. No API for direct access: Python's PythonObject doesn't expose
           the internal mpd_t pointer. Accessing it would require unsafe
           pointer manipulation, breaking abstraction boundaries.
        2. Platform dependency: 32-bit systems use base 10^4, requiring
           platform-specific code paths and runtime detection.
        3. Maintenance burden: Direct memory access depends on CPython
           internal implementation details that may change between versions.
        4. Safety concerns: Unsafe pointer operations risk memory safety
           violations, GC issues, and data races.
        5. Marginal performance gain: The time complexity of as_tuple() is still
           O(n) compared to O(n) for direct memory copy.

        """
        try:
            # Get DecimalTuple: (sign, digits, exponent)
            var tuple_repr = value.as_tuple()

            # Extract components
            # Convert PythonObject to Int via String
            var sign_int = Int(py=tuple_repr[0])
            var sign = True if sign_int == 1 else False
            var digits_tuple = tuple_repr[1]
            # When Python's Decimal.as_tuple() is called on these special
            # values, the exponent field is a string ('F' for infinity,
            # 'n' for NaN) rather than an integer.
            # Thus, only finite decimal values are supported for conversion.
            var exponent = Int(py=tuple_repr[2])

            # Convert digits tuple to coefficient string
            # digits are individual base-10 digits (0-9)
            var num_digits = len(digits_tuple)

            # Handle special case: zero.
            # Per IEEE 754-2008 / IBM General Decimal Arithmetic, the sign of
            # zero and the scale (quantum) of zero are both significant and
            # must be preserved by `to-string`. Python's `decimal` follows the
            # spec: `Decimal("-0.00").as_tuple()` is `(sign=1, digits=(0,),
            # exponent=-2)`. Mirror that here instead of collapsing to +0/scale=0.
            if num_digits == 1 and Int(py=digits_tuple[0]) == 0:
                return Self(
                    coefficient=BigUInt.zero(), scale=-exponent, sign=sign
                )

            # Build coefficient from digits
            var number_of_words = math.ceildiv(
                num_digits, BigUInt.DIGITS_PER_WORD
            )

            var coefficient_words = List[BigUInt.Word](capacity=number_of_words)

            # Process digits from right to left, one word of digits at a time
            var end = num_digits
            var start: Int
            while end >= BigUInt.DIGITS_PER_WORD:
                start = end - BigUInt.DIGITS_PER_WORD
                var word: BigUInt.Word = 0
                for i in range(start, end):
                    var digit = Int(py=digits_tuple[i])
                    word = word * 10 + BigUInt.Word(digit)
                coefficient_words.append(word)
                end = start

            # Handle remaining digits
            if end > 0:
                var word: BigUInt.Word = 0
                for i in range(0, end):
                    var digit = Int(py=digits_tuple[i])
                    word = word * 10 + BigUInt.Word(digit)
                coefficient_words.append(word)

            var coefficient = BigUInt(raw_words=coefficient_words^)

            # In Python's Decimal.as_tuple():
            # - exponent is the power of 10 to multiply by
            # - In BigDecimal, scale is the number of decimal places
            # - So scale = -exponent
            var scale = -exponent

            return Self(coefficient=coefficient^, scale=scale, sign=sign)

        except e:
            raise ValueError(
                message="Failed to convert Python Decimal to BigDecimal.",
                function="BigDecimal.from_python_decimal()",
                previous_error=e,
            )

    # ===------------------------------------------------------------------=== #
    # Output dunders, type-transfer dunders
    # __int__()
    # __float__()
    # ===------------------------------------------------------------------=== #

    def __int__(self) raises -> Int:
        """Converts the BigDecimal to an integer.

        Returns:
            The integer representation, truncating any fractional part.

        Raises:
            OverflowError: If the value is out of the range of `Int`.
        """
        if self.coefficient.is_zero() or self.adjusted() < 0:
            return 0
        if self.adjusted() <= 18:
            var whole = self.truncate()
            if self.adjusted() < 18 or (
                Self(Int.min) <= whole and whole <= Self(Int.max)
            ):
                return Int(whole.to_string(force_plain=True))
        raise OverflowError(
            message="The value is out of the range of Int.",
            function="BigDecimal.__int__()",
        )

    def __float__(self) raises -> Float64:
        """Converts the BigDecimal to a floating-point number.

        Returns:
            The `Float64` representation of this value.

        Raises:
            ValueError: If the value cannot be parsed as a `Float64`.
        """
        return Float64(self.to_string())

    # ===------------------------------------------------------------------=== #
    # Type-transfer or output methods that are not dunders
    # ===------------------------------------------------------------------=== #

    def to_string(
        self,
        scientific: Bool = False,
        engineering: Bool = False,
        force_plain: Bool = False,
        force_exponent: Bool = False,
        delimiter: String = "",
        line_width: Int = 0,
    ) -> String:
        """Returns string representation of the number.

        This method follows CPython's `Decimal.__str__` logic exactly for
        the default and scientific-notation paths.

        - Engineering notation (`engineering=True`) changes only the choice
          of exponent, to a multiple of 3 (e.g. `123E+3`, `500E-9`). Whether
          an exponent is shown at all is decided by the same rules as below,
          so `123456` still prints plainly. Trailing zeros are kept. This
          matches CPython's `Decimal.to_eng_string()`.
        - `force_exponent=True` shows one regardless. That is what someone
          asking a formatter for engineering notation means -- the calculator's
          `--engineering` flag, say -- as opposed to `to_eng_string()`, which
          has to answer the way CPython does.
        - Scientific notation is used when:
          1. `scientific` parameter is True, OR
          2. The internal exponent > 0 (i.e., scale < 0), OR
          3. There are more than 6 leading zeros after the decimal
             point (adjusted exponent < -6), unless `force_plain=True`.
        - Otherwise, plain (fixed-point) notation is used.

        When both `engineering` and `scientific` are True, engineering
        notation takes precedence.

        Args:
            scientific: If True, the number is always represented in
                scientific notation (trailing zeros stripped).  The format is
                otherwise determined by the CPython-compatible rules above.
            engineering: If True, any exponent shown is a multiple of 3, with
                one to three digits before the point. Trailing zeros are
                kept.
            force_plain: If True, suppress the CPython-compatible
                auto-detection of scientific notation (the `scale < 0` and
                `leftdigits <= -6` rules are not applied).  Useful when a
                guaranteed fixed-point string is needed regardless of
                magnitude.  Has no effect when `scientific` or
                `engineering` is True.
            force_exponent: If True, always show an exponent, even where the
                rules above would print the number plainly. Only meaningful
                together with `engineering` or `scientific`.
            delimiter: A string inserted every 3 digits in both the integer
                and fractional parts (e.g. `"_"` gives `1_234.567_89`).
                An empty string (default) disables grouping.
            line_width: The maximum line width for the string representation.
                If 0, the string is returned as a single line.
                If greater than 0, the string is split into multiple lines.

        Returns:
            A string representation of the number.
        """

        if self.coefficient.is_unitialized():
            return String("Unitilialized maginitude of BigDecimal")

        # The plain form, asked for plainly: the digits go from the
        # coefficient's words into one buffer that the `String` then owns.
        # The general path below builds a `String` of the coefficient and
        # concatenates around it, which for a 28-digit value was 159
        # nanoseconds against 105 here and 84 for CPython's `decimal`.
        if (
            not scientific
            and not engineering
            and not force_exponent
            and not delimiter
            and line_width == 0
            and self._is_plain()
        ):
            return self._plain_string()

        var result = String("-") if self.sign else String("")
        var coefficient_string = self.coefficient.to_string()
        var num_digits = coefficient_string.byte_length()

        # CPython-compatible logic for Decimal.__str__:
        #
        # In CPython, a Decimal stores (_sign, _int, _exp) where:
        #   value = (-1)**_sign * int(_int) * 10**_exp
        #
        # Mapping to Decimo:
        #   CPython _exp  = -self.scale
        #   CPython _int  = coefficient_string (digit string)
        #
        # leftdigits = _exp + len(_int) = num_digits - self.scale
        #
        # CPython uses plain notation when:
        #   _exp <= 0 (i.e., scale >= 0) AND leftdigits > -6
        # Otherwise, scientific notation with 1 digit before the point.

        var leftdigits = num_digits - self.scale

        # Determine whether to use scientific notation
        var use_scientific = scientific or (
            not force_plain and (self.scale < 0 or leftdigits <= -6)
        )

        if engineering and (use_scientific or force_exponent):
            # Engineering notation differs from scientific in one way only:
            # the exponent is rounded down to a multiple of 3, so one to three
            # digits stand before the point. Whether an exponent is shown at
            # all is the same question as for scientific notation, which is
            # why this branch is guarded by `use_scientific` -- CPython's
            # `to_eng_string()` prints 123456 and 0.00012 plainly, exactly as
            # `str()` does.
            #
            # `force_exponent` is the other reading: a caller who has asked a
            # formatter for engineering notation wants to see one. The two are
            # different questions and used to share an answer.
            #
            # Trailing zeros stay. They are not noise: `1.2300` and `1.23` are
            # equal numbers with different exponents, and the string is what
            # tells them apart.
            var adjusted_exp = leftdigits - 1
            var eng_exp: Int
            if adjusted_exp >= 0:
                eng_exp = (adjusted_exp // 3) * 3
            else:
                eng_exp = -((-adjusted_exp + 2) // 3) * 3
            var lead_digits = adjusted_exp - eng_exp + 1  # always 1, 2, or 3

            var coef = coefficient_string

            # Zero-pad the right side if fewer sig-digits than lead_digits
            # e.g. coef="5", lead_digits=3  ->  coef="500"  (500E-3)
            if coef.byte_length() < lead_digits:
                coef = coef + "0" * (lead_digits - coef.byte_length())

            # Build mantissa
            if coef.byte_length() <= lead_digits:
                result += coef
            else:
                result += coef[byte=:lead_digits]
                result += "."
                result += coef[byte=lead_digits:]

            # Append exponent (omit the 'E' suffix when eng_exp == 0)
            if eng_exp != 0:
                result += "E"
                if eng_exp > 0:
                    result += "+"
                result += String(eng_exp)

        elif use_scientific:
            # Scientific notation: 1 digit on left of the decimal point
            var exponent = leftdigits - 1
            # When the caller explicitly requests scientific notation, strip
            # trailing zeros that are artifacts of working precision (e.g.
            # "5.0000...0E-1" -> "5E-1").  When scientific notation is
            # triggered automatically by CPython-compatibility rules we
            # preserve all digits so that __str__ stays round-trip safe.
            var coef = coefficient_string
            if scientific:
                var coef_byte = StringSpan(coef).as_bytes()
                var clen = len(coef_byte)
                var cptr = coef_byte.unsafe_ptr()
                while (
                    clen > 1 and cptr[unsafe_offset=clen - 1] == 48
                ):  # ord('0')
                    clen -= 1
                if clen < num_digits:
                    var trimmed = List[UInt8](capacity=clen)
                    for i in range(clen):
                        trimmed.append(cptr[unsafe_offset=i])
                    coef = String(unsafe_from_utf8=trimmed)
            result += coef[byte=0]
            if coef.byte_length() > 1:
                result += "."
                result += coef[byte=1:]
            result += "E"
            if exponent > 0:
                result += "+"
            result += String(exponent)

        else:
            # Plain notation (scale >= 0 and leftdigits > -6)
            if leftdigits <= 0:
                # All digits are after the decimal point with leading zeros.
                # Example: coefficient "123", scale 5 -> leftdigits = -2
                #          -> "0.00123"
                result += "0."
                result += "0" * (-leftdigits)
                result += coefficient_string

            elif leftdigits >= num_digits:
                # All digits are before the decimal point.
                # When scale == 0 we land here with leftdigits == num_digits
                # and emit the coefficient as-is (e.g. "12345" / scale 0
                # -> "12345"). When `force_plain=True` is set on a value
                # with scale < 0 (i.e. an integer-with-trailing-zeros
                # backed by an exponent rather than the coefficient itself,
                # e.g. coefficient "1" / scale -40 representing 1e40),
                # `leftdigits - num_digits` trailing zeros must be appended
                # so the plain-notation result reflects the true magnitude
                # ("10000000000000000000000000000000000000000" rather than
                # "1"). Without this padding `from_string(to_string(...))`
                # round-trips silently to the wrong value.
                result += coefficient_string
                if leftdigits > num_digits:
                    result += "0" * (leftdigits - num_digits)

            else:
                # Decimal point falls within the digit string.
                # Example: coefficient "123456", scale 3 -> "123.456"
                result += coefficient_string[byte=:leftdigits]
                result += "."
                result += coefficient_string[byte=leftdigits:]

        # Insert digit-group separators if requested
        if delimiter:
            result = _insert_digit_separators(result, delimiter)

        # Split the result in multiple lines if line_width > 0
        if line_width > 0:
            var start = 0
            var end = line_width
            var lines = List[String](
                capacity=result.byte_length() // line_width + 1
            )
            while end < result.byte_length():
                lines.append(String(result[byte=start:end]))
                start = end
                end += line_width
            lines.append(String(result[byte=start:]))
            result = String("\n").join(lines)

        return result^

    @always_inline
    def _is_plain(self) -> Bool:
        """Returns whether the value writes as digits with a point in or
        beside them, which is what the quick path handles.

        Returns:
            False for a negative scale, for something small enough to want
            an exponent, and for zero, which carries its own trailing zeros.
        """
        return not (
            self.scale < 0
            or (self.coefficient.number_of_digits() - self.scale) <= -6
            or self.coefficient.is_zero()
        )

    @always_inline
    def _plain_length(self, digits: Int) -> Int:
        """Returns how many bytes the plain form takes.

        Args:
            digits: How many digits the coefficient has, which the caller
                already knows.
        """
        var leftdigits = digits - self.scale
        var leading_zeros = 0 if leftdigits > 0 else 1 - leftdigits
        return (
            (1 if self.sign else 0)
            + digits
            + leading_zeros
            + (1 if self.scale != 0 else 0)
        )

    def _write_plain_into(
        self,
        pointer: Pointer[UInt8, MutUntrackedOrigin],
        digits: Int,
    ):
        """Writes the plain form -- sign, digits and point -- into a buffer.

        Args:
            pointer: The start of a buffer with room for `_plain_length()`
                bytes.
            digits: How many digits the coefficient has.

        Notes:
            The digits go in right-aligned, straight from the coefficient's
            words, and the integer part then slides one byte left to open the
            slot the point goes in. Nothing is built and copied a second
            time, and the buffer may be on the stack.
        """
        var leftdigits = digits - self.scale
        # For a value below one: the `0` before the point, and the zeros
        # between it and the first digit.
        var leading_zeros = 0 if leftdigits > 0 else 1 - leftdigits
        var total_digits = digits + leading_zeros
        var before = total_digits - self.scale
        var sign_length = 1 if self.sign else 0
        var length = self._plain_length(digits)

        if self.sign:
            pointer[unsafe_offset=0] = 45

        self.coefficient.write_digits_into(
            pointer.unsafe_offset(length - digits), digits
        )

        if self.scale == 0:
            return

        if leading_zeros > 0:
            pointer[unsafe_offset=sign_length] = 48
            pointer[unsafe_offset=sign_length + 1] = 46
            for index in range(leading_zeros - 1):
                pointer[unsafe_offset=sign_length + 2 + index] = 48
            return

        for index in range(before):
            pointer[unsafe_offset=sign_length + index] = pointer[
                unsafe_offset=sign_length + index + 1
            ]
        pointer[unsafe_offset=sign_length + before] = 46

    def _plain_string(self) -> String:
        """Returns the plain form as a `String`, in one buffer.

        Returns:
            The text. `_is_plain()` says whether this form applies.

        Notes:
            Short values are laid out on the stack and copied into the
            `String`'s own inline storage, which is what the old single-word
            path did by way of `String(word)`; anything longer gets one heap
            buffer that the `String` takes ownership of.
        """
        comptime STACK_BYTES = 64
        var digits = self.coefficient.number_of_digits()
        var length = self._plain_length(digits)
        if length <= STACK_BYTES:
            var buffer = Array[UInt8, STACK_BYTES](uninitialized=True)
            self._write_plain_into(
                buffer.unsafe_ptr().unsafe_origin_cast[MutUntrackedOrigin](),
                digits,
            )
            return String(
                StringSpan(
                    unsafe_from_utf8=Span(
                        unsafe_ptr=buffer.unsafe_ptr(), length=length
                    )
                )
            )
        var buffer = List[UInt8](unsafe_uninit_length=length)
        self._write_plain_into(
            buffer.unsafe_ptr().unsafe_origin_cast[MutUntrackedOrigin](),
            digits,
        )
        return String(unsafe_from_utf8=buffer)

    def __str__(self) -> String:
        """Returns the value as text.

        Returns:
            The same text `to_string()` gives, in one allocation which the
            `String` takes ownership of.
        """
        if not self._is_plain():
            return self.to_string()
        return self._plain_string()

    def write_to[W: Writer](self, mut writer: W):
        """Writes the BigDecimal to a writer.
        This implement the `write` method of the `Writer` trait.

        Parameters:
            W: A type conforming to the `Writer` interface.

        Args:
            writer: The writer instance.

        Notes:
            The whole text goes in one `write`. Building a `String` of the
            coefficient, then a `String` of the result, then copying that
            into the writer cost 350 nanoseconds for a 28-digit value
            against CPython `decimal`'s 84.
        """
        if not self._is_plain():
            writer.write(self.to_string())
            return

        comptime STACK_BYTES = 64
        var digits = self.coefficient.number_of_digits()
        var length = self._plain_length(digits)
        if length <= STACK_BYTES:
            var buffer = Array[UInt8, STACK_BYTES](uninitialized=True)
            self._write_plain_into(
                buffer.unsafe_ptr().unsafe_origin_cast[MutUntrackedOrigin](),
                digits,
            )
            writer.write(
                StringSpan(
                    unsafe_from_utf8=Span(
                        unsafe_ptr=buffer.unsafe_ptr(), length=length
                    )
                )
            )
            return
        var buffer = List[UInt8](unsafe_uninit_length=length)
        self._write_plain_into(
            buffer.unsafe_ptr().unsafe_origin_cast[MutUntrackedOrigin](),
            digits,
        )
        writer.write(
            StringSpan(
                unsafe_from_utf8=Span(
                    unsafe_ptr=buffer.unsafe_ptr(), length=length
                )
            )
        )

    def write_repr_to[W: Writer](self, mut writer: W):
        """Writes the debug representation to a writer.

        Parameters:
            W: A type conforming to the `Writer` interface.

        Args:
            writer: The writer instance.
        """
        writer.write('BigDecimal("', self.to_string(), '")')

    def to_scientific_string(self) -> String:
        """Returns the number in scientific notation (trailing zeros stripped).

        Convenience alias for `to_string(scientific=True)`.

        Examples:

        ```
        BigDecimal("123456.789").to_scientific_string()  # "1.23456789E+5"
        BigDecimal("0.00123").to_scientific_string()     # "1.23E-3"
        ```

        Returns:
            The number formatted in scientific notation.
        """
        return self.to_string(scientific=True)

    def to_eng_string(self) -> String:
        """Returns the number in engineering notation, as CPython does.

        This is `String(self)` with one change: where that would show an
        exponent, this shows one that is a multiple of 3, leaving one to three
        digits before the point. Where `String(self)` prints plainly, so does
        this. Matches `decimal.Decimal.to_eng_string()`.

        Convenience alias for `to_string(engineering=True)`.

        Examples:

        ```
        BigDecimal("123456").to_eng_string()   # "123456"   (as str does)
        BigDecimal("0.00012").to_eng_string()  # "0.00012"  (as str does)
        BigDecimal("1.23E+5").to_eng_string()  # "123E+3"
        BigDecimal("5E-7").to_eng_string()     # "500E-9"
        BigDecimal("1.2300").to_eng_string()   # "1.2300"   (zeros kept)
        ```

        Returns:
            The number formatted in engineering notation.
        """
        return self.to_string(engineering=True)

    def to_string_with_separators(self, separator: String = "_") -> String:
        """Returns a string with digit-group separators inserted every 3 digits.

        Groups both the integer and fractional parts.  Convenience alias for
        `to_string(delimiter=separator)`.

        Args:
            separator: The separator character (default: `"_"`).

        Examples:

        ```
        BigDecimal("1234567.89").to_string_with_separators()       # "1_234_567.89"
        BigDecimal("1234567.89").to_string_with_separators(",")    # "1,234,567.89"
        BigDecimal("-9876543210.123456").to_string_with_separators()
        # "-9_876_543_210.123_456"
        ```

        Returns:
            The number formatted with digit-group separators.
        """
        return self.to_string(delimiter=separator)

    def to_chinese(
        self,
        style: ChineseNumeralStyle = ChineseNumeralStyle.simplified(),
        max_digits: Int = decimo_chinese.MAX_CHINESE_NUMERAL_DIGITS,
    ) raises BaseError -> String:
        """Returns the number written in Chinese numerals.

        The integer part is read with the 十/百/千/万 units within each section
        of eight digits, and the sections are joined by 亿, which multiplies
        everything read before it.  The fractional part is read digit by digit
        after 点, zeros included, so the written precision is preserved.  See
        `decimo.numerals.chinese` for the details of the magnitude system.

        Args:
            style: The numeral style to render with.  Defaults to the everyday
                simplified-Chinese style; `ChineseNumeralStyle` also offers
                financial (大写) and traditional (繁体) presets.
            max_digits: The largest number of digits the reading may write out.
                The reading is always in plain notation, so a compact value
                such as `BigDecimal("1E+1000000000")` would otherwise expand
                into a billion digits.  The budget is checked before the plain
                string is built.  Pass `0` to lift the cap.

        Examples:

        ```console
        BigDecimal("1050.07").to_chinese()      -> 一千零五十点零七
        BigDecimal("-100000001").to_chinese()   -> 负一亿零一
        BigDecimal("1.50").to_chinese()         -> 一点五零
        BigDecimal("1050.07").to_chinese(
            ChineseNumeralStyle.simplified_financial()
        )                                       -> 壹仟零伍拾点零柒
        ```
        End of examples.

        Returns:
            The Chinese reading of the number.

        Raises:
            ValueError: If the number cannot be rendered as a plain decimal
                string, or needs more than `max_digits` digits to write out.
        """
        # Checked up front: `force_plain=True` on a value with a large positive
        # exponent would materialize the whole expansion before we ever see it.
        decimo_chinese._check_digit_budget(
            self.coefficient.number_of_digits(),
            self.scale,
            max_digits,
            "BigDecimal.to_chinese()",
        )
        return decimo_chinese.decimal_string_to_chinese(
            self.to_string(force_plain=True), style, max_digits
        )

    # ===------------------------------------------------------------------=== #
    # Basic unary operation dunders
    # neg
    # ===------------------------------------------------------------------=== #

    @always_inline
    def __abs__(self) -> Self:
        """Returns the absolute value of this number.
        See `absolute()` for more information.

        Returns:
            The absolute value.
        """
        return Self(
            coefficient=self.coefficient.copy(),
            scale=self.scale,
            sign=False,
        )

    @always_inline
    def __neg__(self) -> Self:
        """Returns the negation of this number.
        See `negative()` for more information.

        Returns:
            The negated value.
        """
        return Self(
            coefficient=self.coefficient.copy(),
            scale=self.scale,
            sign=not self.sign,
        )

    @always_inline
    def __bool__(self) -> Bool:
        """Returns True if the number is nonzero.

        This enables `if x:` syntax, consistent with Python's `decimal.Decimal`.

        Returns:
            True if the number is nonzero, False otherwise.
        """
        return not self.coefficient.is_zero()

    @always_inline
    def __pos__(self) -> Self:
        """Returns the number unchanged (unary plus).

        This enables `+x` syntax, consistent with Python's `decimal.Decimal`.
        In Python, unary plus applies context rounding. Here it returns a copy.

        Returns:
            A copy of this number.
        """
        return self.copy()

    # ===------------------------------------------------------------------=== #
    # Basic binary arithmetic operation dunders
    # These methods are called to implement the binary arithmetic operations
    # (+, -, *, @, /, //, %, divmod(), pow(), **, <<, >>, &, ^, |)
    # ===------------------------------------------------------------------=== #

    @always_inline
    def __add__(self, other: Self) raises BaseError -> Self:
        """Adds two values, rounding the result to `PRECISION` significant
        digits (HALF_EVEN), matching Python `decimal.Decimal`.
        Use `self.add(other)` to get the exact, unrounded sum.

        Args:
            other: The right-hand side operand.

        Returns:
            The sum of the two values, rounded to `PRECISION` digits.

        Raises:
            BaseError: If the underlying addition or rounding fails.
        """
        return bigdecimal_arithmetics.add(self, other, precision=PRECISION)

    @always_inline
    def __sub__(self, other: Self) raises BaseError -> Self:
        """Subtracts two values, rounding the result to `PRECISION`
        significant digits (HALF_EVEN), matching Python
        `decimal.Decimal`.
        Use `self.subtract(other)` to get the exact, unrounded difference.

        Args:
            other: The right-hand side operand.

        Returns:
            The difference of the two values, rounded to `PRECISION`
            digits.

        Raises:
            BaseError: If the underlying subtraction or rounding fails.
        """
        return bigdecimal_arithmetics.subtract(self, other, precision=PRECISION)

    @always_inline
    def __mul__(self, other: Self) raises BaseError -> Self:
        """Multiplies two values, rounding the result to `PRECISION`
        significant digits (HALF_EVEN), matching Python
        `decimal.Decimal`.
        Use `self.multiply(other)` to get the exact, unrounded product.

        Args:
            other: The right-hand side operand.

        Returns:
            The product of the two values, rounded to `PRECISION`
            digits.

        Raises:
            BaseError: If the underlying multiplication or rounding fails.
        """
        return bigdecimal_arithmetics.multiply(self, other, precision=PRECISION)

    @always_inline
    def __truediv__(self, other: Self) raises BaseError -> Self:
        """Divides two values using true division.

        Args:
            other: The right-hand side operand.

        Returns:
            The quotient of the two values.

        Raises:
            ZeroDivisionError: If the divisor is zero.
        """
        return bigdecimal_arithmetics.true_divide(
            self, other, precision=PRECISION
        )

    @always_inline
    def __floordiv__(self, other: Self) raises BaseError -> Self:
        """Returns the result of floor division.
        See `arithmetics.truncate_divide()` for more information.

        Args:
            other: The right-hand side operand.

        Returns:
            The integer quotient, truncated toward zero.

        Raises:
            ZeroDivisionError: If the divisor is zero.
        """
        return bigdecimal_arithmetics.truncate_divide(self, other)

    @always_inline
    def __mod__(self, other: Self) raises BaseError -> Self:
        """Returns the result of modulo operation.
        See `arithmetics.truncate_modulo()` for more information.

        Args:
            other: The right-hand side operand.

        Returns:
            The remainder after truncated division.

        Raises:
            ZeroDivisionError: If the divisor is zero.
        """
        return bigdecimal_arithmetics.truncate_modulo(
            self, other, precision=PRECISION
        )

    @always_inline
    def __pow__(self, exponent: Self) raises BaseError -> Self:
        """Returns the result of exponentiation.

        Args:
            exponent: The power to raise this value to.

        Returns:
            This value raised to the given exponent.

        Raises:
            ValueError: If the operation is mathematically undefined
                (e.g. negative base with non-integer exponent, or `0**0`
                in contexts that disallow it).
            ZeroDivisionError: If zero is raised to a negative power.
            OverflowError: If the result is too large to represent.

        Notes:

        This is `self.power(exponent=exponent)`, correctly rounded to `PRECISION`
        digits half-even. It used to call the unrounded kernel, which kept
        nine guard digits however large `exponent * ln(self)` was and so
        disagreed with `power()` in the last digit: `2 ** 10000000000` ended
        in `089` where the answer ends in `088`.
        """
        return bigdecimal_exponential.power_rounded(
            self, exponent, PRECISION, RoundingMode.ROUND_HALF_EVEN
        )

    @always_inline
    def __divmod__(self, other: Self) raises BaseError -> Tuple[Self, Self]:
        """Returns `(self // other, self % other)`.

        This enables `divmod(a, b)` syntax, consistent with Python's
        `decimal.Decimal`.

        Notes:

        Uses truncated division (toward zero), matching Python's
        `decimal.Decimal.__divmod__()` behavior.

        Args:
            other: The right-hand side operand.

        Returns:
            A tuple of `(quotient, remainder)` from truncated division.

        Raises:
            ZeroDivisionError: If the divisor is zero.
        """
        var quotient = bigdecimal_arithmetics.truncate_divide(self, other)
        var remainder = bigdecimal_arithmetics.subtract(
            self,
            bigdecimal_arithmetics.multiply(quotient, other),
        )
        return (quotient^, remainder^)

    @always_inline
    def __rdivmod__(self, other: Self) raises BaseError -> Tuple[Self, Self]:
        """Returns `divmod(other, self)` for right-side divmod.

        Args:
            other: The left-hand side operand.

        Returns:
            A tuple of `(quotient, remainder)` from truncated division.

        Raises:
            ZeroDivisionError: If `self` (the divisor) is zero.
        """
        var quotient = bigdecimal_arithmetics.truncate_divide(other, self)
        var remainder = bigdecimal_arithmetics.subtract(
            other,
            bigdecimal_arithmetics.multiply(quotient, self),
        )
        return (quotient^, remainder^)

    # ===------------------------------------------------------------------=== #
    # Basic binary right-side arithmetic operation dunders
    # These methods are called to implement the binary arithmetic operations
    # (+, -, *, @, /, //, %, divmod(), pow(), **, <<, >>, &, ^, |)
    # ===------------------------------------------------------------------=== #

    @always_inline
    def __radd__(self, other: Self) raises BaseError -> Self:
        """Adds two values (reflected). Rounds to `PRECISION` digits
        (HALF_EVEN), matching `__add__`.

        Args:
            other: The left-hand side operand.

        Returns:
            The sum of the two values.

        Raises:
            BaseError: If the underlying addition or rounding fails.
        """
        return bigdecimal_arithmetics.add(self, other, precision=PRECISION)

    @always_inline
    def __rsub__(self, other: Self) raises BaseError -> Self:
        """Subtracts two values (reflected). Rounds to `PRECISION` digits
        (HALF_EVEN), matching `__sub__`.

        Args:
            other: The left-hand side operand.

        Returns:
            The difference `other - self`.

        Raises:
            BaseError: If the underlying subtraction or rounding fails.
        """
        return bigdecimal_arithmetics.subtract(other, self, precision=PRECISION)

    @always_inline
    def __rmul__(self, other: Self) raises BaseError -> Self:
        """Multiplies two values (reflected). Rounds to `PRECISION`
        digits (HALF_EVEN), matching `__mul__`.

        Args:
            other: The left-hand side operand.

        Returns:
            The product of the two values.

        Raises:
            BaseError: If the underlying multiplication or rounding fails.
        """
        return bigdecimal_arithmetics.multiply(self, other, precision=PRECISION)

    @always_inline
    def __rfloordiv__(self, other: Self) raises BaseError -> Self:
        """Divides two values using floor division (reflected).

        Args:
            other: The left-hand side operand.

        Returns:
            The integer quotient `other // self`, truncated toward zero.

        Raises:
            ZeroDivisionError: If `self` (the divisor) is zero.
        """
        return bigdecimal_arithmetics.truncate_divide(other, self)

    @always_inline
    def __rmod__(self, other: Self) raises BaseError -> Self:
        """Returns the remainder of division (reflected).

        Args:
            other: The left-hand side operand.

        Returns:
            The remainder `other % self`.

        Raises:
            ZeroDivisionError: If `self` (the divisor) is zero.
        """
        return bigdecimal_arithmetics.truncate_modulo(
            other, self, precision=PRECISION
        )

    @always_inline
    def __rpow__(self, base: Self) raises BaseError -> Self:
        """Raises to a power (reflected).

        Args:
            base: The base to raise to the power of self.

        Returns:
            The base raised to the power of self.

        Raises:
            ValueError: If the operation is mathematically undefined.
            ZeroDivisionError: If zero is raised to a negative power.
            OverflowError: If the result is too large to represent.
        """
        return bigdecimal_exponential.power_rounded(
            base, self, PRECISION, RoundingMode.ROUND_HALF_EVEN
        )

    @always_inline
    def __rtruediv__(self, other: Self) raises BaseError -> Self:
        """Divides two values using true division (reflected).

        Args:
            other: The left-hand side operand.

        Returns:
            The quotient `other / self`.

        Raises:
            ZeroDivisionError: If `self` (the divisor) is zero.
        """
        return bigdecimal_arithmetics.true_divide(
            other, self, precision=PRECISION
        )

    # ===------------------------------------------------------------------=== #
    # Basic binary augmented arithmetic assignments dunders
    # These methods are called to implement the binary augmented arithmetic
    # assignments
    # (+=, -=, *=, @=, /=, //=, %=, **=, <<=, >>=, &=, ^=, |=)
    # ===------------------------------------------------------------------=== #

    @always_inline
    def __iadd__(mut self, other: Self) raises BaseError:
        """Adds in place, rounding to `PRECISION` significant digits
        (HALF_EVEN), matching Python `decimal.Decimal`.
        Use `self.add_inplace(other)` to add in place exactly without
        rounding.

        Args:
            other: The right-hand side operand.

        Raises:
            BaseError: If the underlying addition or rounding fails.
        """
        bigdecimal_arithmetics.add_inplace(self, other, precision=PRECISION)

    @always_inline
    def __isub__(mut self, other: Self) raises BaseError:
        """Subtracts in place, rounding to `PRECISION` significant digits
        (HALF_EVEN), matching Python `decimal.Decimal`.
        Use `self.subtract_inplace(other)` to subtract in place exactly
        without rounding.

        Args:
            other: The right-hand side operand.

        Raises:
            BaseError: If the underlying subtraction or rounding fails.
        """
        bigdecimal_arithmetics.subtract_inplace(
            self, other, precision=PRECISION
        )

    @always_inline
    def __imul__(mut self, other: Self) raises BaseError:
        """Multiplies in place, rounding to `PRECISION` significant digits
        (HALF_EVEN), matching Python `decimal.Decimal`.
        Use `self.multiply_inplace(other)` to multiply in place exactly
        without rounding.

        Args:
            other: The right-hand side operand.

        Raises:
            BaseError: If the underlying multiplication or rounding fails.
        """
        bigdecimal_arithmetics.multiply_inplace(
            self, other, precision=PRECISION
        )

    @always_inline
    def __itruediv__(mut self, other: Self) raises BaseError:
        """Divides in place using true division.

        Args:
            other: The right-hand side operand.

        Raises:
            ZeroDivisionError: If the divisor is zero.
        """
        self = bigdecimal_arithmetics.true_divide(
            self, other, precision=PRECISION
        )

    @always_inline
    def __ipow__(mut self, exponent: Self) raises BaseError:
        """Raises to a power in place, as `**` does.

        Args:
            exponent: The power to raise this value to.

        Raises:
            ValueError: If the operation is mathematically undefined.
            OverflowError: If the result is too large to represent.
        """
        self = bigdecimal_exponential.power_rounded(
            self, exponent, PRECISION, RoundingMode.ROUND_HALF_EVEN
        )

    @always_inline
    def __ifloordiv__(mut self, other: Self) raises BaseError:
        """Divides in place using floor division.

        Args:
            other: The right-hand side operand.

        Raises:
            ZeroDivisionError: If the divisor is zero.
        """
        self = bigdecimal_arithmetics.truncate_divide(self, other)

    @always_inline
    def __imod__(mut self, other: Self) raises BaseError:
        """Computes the remainder in place.

        Args:
            other: The right-hand side operand.

        Raises:
            ZeroDivisionError: If the divisor is zero.
        """
        self = bigdecimal_arithmetics.truncate_modulo(
            self, other, precision=PRECISION
        )

    # ===------------------------------------------------------------------=== #
    # Basic binary comparison operation dunders
    # __gt__, __ge__, __lt__, __le__, __eq__, __ne__
    # ===------------------------------------------------------------------=== #

    @always_inline
    def __gt__(self, other: Self) -> Bool:
        """Returns whether self is greater than other.

        Args:
            other: The value to compare against.

        Returns:
            True if self is greater than other, False otherwise.
        """
        return bigdecimal_comparison.compare(self, other) > 0

    @always_inline
    def __ge__(self, other: Self) -> Bool:
        """Returns whether self is greater than or equal to other.

        Args:
            other: The value to compare against.

        Returns:
            True if self is greater than or equal to other, False otherwise.
        """
        return bigdecimal_comparison.compare(self, other) >= 0

    @always_inline
    def __lt__(self, other: Self) -> Bool:
        """Returns whether self is less than other.

        Args:
            other: The value to compare against.

        Returns:
            True if self is less than other, False otherwise.
        """
        return bigdecimal_comparison.compare(self, other) < 0

    @always_inline
    def __le__(self, other: Self) -> Bool:
        """Returns whether self is less than or equal to other.

        Args:
            other: The value to compare against.

        Returns:
            True if self is less than or equal to other, False otherwise.
        """
        return bigdecimal_comparison.compare(self, other) <= 0

    @always_inline
    def __eq__(self, other: Self) -> Bool:
        """Returns whether self equals other.

        Args:
            other: The value to compare against.

        Returns:
            True if the two values are equal, False otherwise.
        """
        return bigdecimal_comparison.compare(self, other) == 0

    @always_inline
    def __ne__(self, other: Self) -> Bool:
        """Returns whether self does not equal other.

        Args:
            other: The value to compare against.

        Returns:
            True if the two values are not equal, False otherwise.
        """
        return bigdecimal_comparison.compare(self, other) != 0

    def __hash__[H: Hasher](self, mut hasher: H):
        """Hashes this number, so that it can be the key of a dictionary.

        Trailing zeros carry no value, only the precision a value was
        written with, and `1.0 == 1.00` because of it. They are dropped
        here, together with the scale that goes with them, so the two agree.
        A zero is a zero whatever its sign and scale, and every one of them
        hashes alike.

        Parameters:
            H: The hasher to use.

        Args:
            hasher: The hasher to feed.
        """
        if self.coefficient.is_zero():
            UInt8(0).__hash__(hasher)
            return
        var dropped = self.number_of_trailing_zeros()
        UInt8(self.sign).__hash__(hasher)
        Int64(self.scale - dropped).__hash__(hasher)
        self.coefficient.floor_divide_by_power_of_ten(dropped).__hash__(hasher)

    # ===------------------------------------------------------------------=== #
    # Other dunders that implements traits
    # round
    # ===------------------------------------------------------------------=== #

    def __round__(self, ndigits: Int) -> Self:
        """Rounds the number to the specified number of decimal places.
        If `ndigits` is not given, rounds to 0 decimal places.
        If rounding causes errors, returns the value itself.

        Args:
            ndigits: The number of decimal places to round to.

        Returns:
            A new `BigDecimal` rounded to the specified decimal places.
        """
        try:
            return bigdecimal_rounding.round(
                self,
                ndigits=ndigits,
                rounding_mode=RoundingMode.half_even,
            )
        except e:
            return self.copy()

    def __round__(self) -> Self:
        """Rounds the number to the specified number of decimal places.
        If `ndigits` is not given, rounds to 0 decimal places.
        If rounding causes errors, returns the value itself.

        Returns:
            A new `BigDecimal` rounded to 0 decimal places.
        """
        try:
            return bigdecimal_rounding.round(
                self, ndigits=0, rounding_mode=RoundingMode.half_even
            )
        except e:
            return self.copy()

    # ===------------------------------------------------------------------=== #
    # Other dunders
    # ===------------------------------------------------------------------=== #

    def __ceil__(self) raises BaseError -> Self:
        """Returns the smallest integer value >= self.

        Equivalent to `math.ceil()` in Python. Returns a BigDecimal with
        scale 0.

        Returns:
            The ceiling of this value.

        Raises:
            BaseError: If the underlying rounding or addition fails.
        """
        if self.scale <= 0:
            return self.copy()
        # Truncate toward zero first
        var truncated = bigdecimal_rounding.round(
            self, ndigits=0, rounding_mode=RoundingMode.down
        )
        # If positive and there was a fractional part, add 1
        if not self.sign and truncated != self:
            # Exactly, whatever the number of digits.
            return bigdecimal_arithmetics.add(truncated, Self(1))
        return truncated^

    def __floor__(self) raises BaseError -> Self:
        """Returns the largest integer value <= self.

        Equivalent to `math.floor()` in Python. Returns a BigDecimal with
        scale 0.

        Returns:
            The floor of this value.

        Raises:
            BaseError: If the underlying rounding or subtraction fails.
        """
        if self.scale <= 0:
            return self.copy()
        # Truncate toward zero first
        var truncated = bigdecimal_rounding.round(
            self, ndigits=0, rounding_mode=RoundingMode.down
        )
        # If negative and there was a fractional part, subtract 1
        if self.sign and truncated != self:
            # Exactly, whatever the number of digits.
            return bigdecimal_arithmetics.subtract(truncated, Self(1))
        return truncated^

    def __trunc__(self) raises BaseError -> Self:
        """Returns self truncated toward zero (removes the fractional part).

        Equivalent to `math.trunc()` in Python; delegates to `truncate()`.
        Returns a BigDecimal with scale 0.

        Returns:
            The truncated integer part of this value.

        Raises:
            BaseError: If the underlying rounding operation fails.
        """
        return self.truncate()

    # ===------------------------------------------------------------------=== #
    # Basic arithmetic operation without dunders
    # These methods allow users to set the precision explicitly
    # ===------------------------------------------------------------------=== #

    @always_inline
    def add(
        self,
        other: Self,
        precision: Int = 0,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Adds two values with explicit precision.

        Args:
            other: The right-hand side operand.
            precision: Target significant-digit precision for the result.
                When `0` (default) the exact, unrounded sum is returned.
                When `> 0` the exact sum is computed and then rounded to
                `precision` significant digits with `rounding_mode`.
                Note: this differs from the `+` operator which always
                rounds to `PRECISION` (matching Python `decimal.Decimal`).
            rounding_mode: How to round when `precision > 0`. HALF_EVEN by
                default.

        Returns:
            The sum of the two values.

        Raises:
            BaseError: If the underlying addition or rounding fails.
        """
        return bigdecimal_arithmetics.add(
            self, other, precision=precision, rounding_mode=rounding_mode
        )

    @always_inline
    def subtract(
        self,
        other: Self,
        precision: Int = 0,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Subtracts two values with explicit precision.

        Args:
            other: The right-hand side operand.
            precision: Target significant-digit precision for the result.
                When `0` (default) the exact, unrounded difference is
                returned. When `> 0` the exact difference is computed
                and then rounded to `precision` significant digits with
                `rounding_mode`.
                Note: this differs from the `-` operator which always
                rounds to `PRECISION` (matching Python `decimal.Decimal`).
            rounding_mode: How to round when `precision > 0`. HALF_EVEN by
                default.

        Returns:
            The difference of the two values.

        Raises:
            BaseError: If the underlying subtraction or rounding fails.
        """
        return bigdecimal_arithmetics.subtract(
            self, other, precision=precision, rounding_mode=rounding_mode
        )

    @always_inline
    def multiply(
        self,
        other: Self,
        precision: Int = 0,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Multiplies two values with explicit precision.

        Args:
            other: The right-hand side operand.
            precision: Target significant-digit precision for the result.
                When `0` (default) the exact, unrounded product is
                returned. When `> 0` the exact product is computed and
                then rounded to `precision` significant digits with
                `rounding_mode`.
                Note: this differs from the `*` operator which always
                rounds to `PRECISION` (matching Python `decimal.Decimal`).
            rounding_mode: How to round when `precision > 0`. HALF_EVEN by
                default.

        Returns:
            The product of the two values.

        Raises:
            BaseError: If the underlying multiplication or rounding fails.
        """
        return bigdecimal_arithmetics.multiply(
            self, other, precision=precision, rounding_mode=rounding_mode
        )

    @always_inline
    def true_divide(
        self,
        other: Self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Divides two values using true division with explicit precision.

        Args:
            other: The right-hand side operand.
            precision: The precision to use for the operation.
            rounding_mode: How to round the quotient. HALF_EVEN by default.

        Returns:
            The quotient of the two values.

        Raises:
            ZeroDivisionError: If the divisor is zero.
        """
        return bigdecimal_arithmetics.true_divide(
            self, other, precision=precision, rounding_mode=rounding_mode
        )

    @always_inline
    def add_inplace(
        mut self,
        other: Self,
        precision: Int = 0,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError:
        """Adds `other` to `self` in place with explicit precision.

        Args:
            other: The right-hand side operand.
            precision: Target significant-digit precision for the result.
                When `0` (default) the exact, unrounded sum is stored in
                `self`. When `> 0` the exact sum is computed and then
                rounded to `precision` significant digits with
                `rounding_mode`.
                Note: this differs from the `+=` operator which always
                rounds to `PRECISION` (matching Python `decimal.Decimal`).
            rounding_mode: How to round when `precision > 0`. HALF_EVEN
                by default.

        Raises:
            BaseError: If the underlying addition or rounding fails.
        """
        bigdecimal_arithmetics.add_inplace(
            self, other, precision, rounding_mode
        )

    @always_inline
    def subtract_inplace(
        mut self,
        other: Self,
        precision: Int = 0,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError:
        """Subtracts `other` from `self` in place with explicit precision.

        Args:
            other: The right-hand side operand.
            precision: Target significant-digit precision for the result.
                When `0` (default) the exact, unrounded difference is
                stored in `self`. When `> 0` the exact difference is
                computed and then rounded to `precision` significant
                digits with `rounding_mode`.
                Note: this differs from the `-=` operator which always
                rounds to `PRECISION` (matching Python `decimal.Decimal`).
            rounding_mode: How to round when `precision > 0`. HALF_EVEN
                by default.

        Raises:
            BaseError: If the underlying subtraction or rounding fails.
        """
        bigdecimal_arithmetics.subtract_inplace(
            self, other, precision, rounding_mode
        )

    @always_inline
    def multiply_inplace(
        mut self,
        other: Self,
        precision: Int = 0,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError:
        """Multiplies `self` by `other` in place with explicit precision.

        Args:
            other: The right-hand side operand.
            precision: Target significant-digit precision for the result.
                When `0` (default) the exact, unrounded product is stored
                in `self`. When `> 0` the exact product is computed and
                then rounded to `precision` significant digits with
                `rounding_mode`.
                Note: this differs from the `*=` operator which always
                rounds to `PRECISION` (matching Python `decimal.Decimal`).
            rounding_mode: How to round when `precision > 0`. HALF_EVEN
                by default.

        Raises:
            BaseError: If the underlying multiplication or rounding fails.
        """
        bigdecimal_arithmetics.multiply_inplace(
            self, other, precision, rounding_mode
        )

    # ===------------------------------------------------------------------=== #
    # Mathematical methods that do not implement a trait (not a dunder)
    # ===------------------------------------------------------------------=== #

    # === Comparisons === #

    @always_inline
    def compare(self, other: Self) raises BaseError -> Int8:
        """Compares two BigDecimal numbers.
        See `comparison.compare()` for more information.

        Args:
            other: The value to compare against.

        Returns:
            1 if self > other, 0 if equal, -1 if self < other.

        Raises:
            BaseError: If the underlying comparison fails.
        """
        return bigdecimal_comparison.compare(self, other)

    @always_inline
    def compare_absolute(self, other: Self) raises BaseError -> Int8:
        """Compares two BigDecimal numbers by absolute value.
        See `comparison.compare_absolute()` for more information.

        Args:
            other: The value to compare against.

        Returns:
            1 if |self| > |other|, 0 if equal, -1 if |self| < |other|.

        Raises:
            BaseError: If the underlying comparison fails.
        """
        return bigdecimal_comparison.compare_absolute(self, other)

    # === Extrema === #

    @always_inline
    def max(self, other: Self) raises BaseError -> Self:
        """Returns the maximum of two BigDecimal numbers.

        Args:
            other: The value to compare against.

        Returns:
            The larger of the two values.

        Raises:
            BaseError: If the underlying comparison fails.
        """
        return bigdecimal_comparison.max(self, other)

    @always_inline
    def min(self, other: Self) raises BaseError -> Self:
        """Returns the minimum of two BigDecimal numbers.

        Args:
            other: The value to compare against.

        Returns:
            The smaller of the two values.

        Raises:
            BaseError: If the underlying comparison fails.
        """
        return bigdecimal_comparison.min(self, other)

    def clamp(self, lower: Self, upper: Self) raises BaseError -> Self:
        """Clamps this value into the closed interval `[lower, upper]`.
        See `clamp()` for more information.

        Args:
            lower: The inclusive lower bound.
            upper: The inclusive upper bound.

        Returns:
            `lower` if `self < lower`, `upper` if `self > upper`, otherwise
            `self`.

        Raises:
            ValueError: If `lower > upper`.
        """
        return bigdecimal_comparison.clamp(self, lower, upper)

    def is_close(
        self,
        other: Self,
        *,
        rel_tol: Self = bigdecimal_comparison.default_rel_tol(),
        abs_tol: Self = Self(),
    ) raises BaseError -> Bool:
        """Returns whether two values are close, as Python's `math.isclose()`
        does: `|a - b| <= max(rel_tol * max(|a|, |b|), abs_tol)`.

        Args:
            other: The value to compare against.
            rel_tol: The tolerance relative to the larger magnitude. The
                default is `1E-9`.
            abs_tol: The least tolerance. The default is zero, so give one if
                a value may be zero.

        Returns:
            True if they are close. The answer is that of exact arithmetic.

        Raises:
            ValueError: If a tolerance is negative.
            BaseError: If the underlying arithmetic fails.
        """
        return bigdecimal_comparison.is_close(self, other, rel_tol, abs_tol)

    # === Constants === #

    @always_inline
    @staticmethod
    def pi(precision: Int) raises BaseError -> Self:
        """Returns the mathematical constant pi to the specified precision.

        Args:
            precision: The number of significant digits to compute.

        Returns:
            The value of π to the specified precision.

        Raises:
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_constants.pi(precision=precision)

    @always_inline
    @staticmethod
    def e(precision: Int) raises BaseError -> Self:
        """Returns the mathematical constant e to the specified precision.

        Args:
            precision: The number of significant digits to compute.

        Returns:
            The value of e to the specified precision.

        Raises:
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_cache.rounded[
            bigdecimal_exponential._e_computed, bigdecimal_exponential.EXP_SLACK
        ](bigdecimal_cache.E, precision, RoundingMode.half_even)

    # === Exponential operations === #

    @always_inline
    def exp(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the exponential of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Every mode is decided
                rather than approximated; see `_round_by_deciding()`.

        Returns:
            The value of e raised to the power of self.

        Raises:
            OverflowError: If the result is too large or too small to represent.
        """
        return bigdecimal_exponential.exp_rounded(
            self, precision, rounding_mode
        )

    def factorial(self, precision: Int = 0) raises BaseError -> Self:
        """Returns the factorial of this value (`self!`).

        Args:
            precision: Significant digits for the result. `0` (the default)
                computes the exact factorial with no rounding. A positive
                value rounds intermediate products to keep the computation
                bounded and returns `precision` correct significant digits.

        Returns:
            `self!` (`0! == 1`). Exact when `precision == 0`.

        Raises:
            ValueError: If `self` is not an integer or is negative.
            OverflowError: If `self` is larger than 10^6.
        """
        return bigdecimal_special.factorial(self, precision)

    def permutation(self, k: Int, precision: Int = 0) raises BaseError -> Self:
        """Returns the number of `k`-permutations of `self` items.

        `P(n, k) = n! / (n - k)!`, where `n = self`. Exact when
        `precision == 0`; a positive `precision` returns that many
        significant digits.

        Args:
            k: The number of ordered positions to fill (non-negative).
            precision: Significant digits for the result (`0` = exact).

        Returns:
            `P(self, k)`; 0 when `k > self`, and `P(self, 0) == 1`.

        Raises:
            ValueError: If `self` is not an integer, or `self` or `k` is
                negative.
            OverflowError: If `k` is larger than 10^6.
        """
        return bigdecimal_special.permutation(self, k, precision)

    def gamma(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the gamma function of this value.

        `gamma(n)` is `(n - 1)!` for a positive integer, and the function
        carries the factorial to every other value: `x!` is
        `(x + 1).gamma()`.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result, which is correctly
                rounded in every mode.

        Returns:
            The gamma function of this value.

        Raises:
            ValueError: If `self` is zero or a negative integer.
            OverflowError: If the result is too large or too small to
                represent.
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_special.gamma_rounded(self, precision, rounding_mode)

    def lgamma(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the natural logarithm of the magnitude of `gamma(self)`.

        This has a value long after `gamma()` is too large. The sign of
        `gamma()` is lost: it is negative when `floor(self)` is negative and
        odd.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result, which is correctly
                rounded in every mode.

        Returns:
            The logarithm.

        Raises:
            ValueError: If `self` is zero or a negative integer.
            OverflowError: If the result is too large to represent.
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_special.lgamma_rounded(self, precision, rounding_mode)

    def digamma(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the digamma function of this value.

        This is the derivative of `ln(abs(gamma(x)))`. For a positive integer
        it is `1 + 1/2 + ... + 1/(n - 1)` minus Euler's constant.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result, which is correctly
                rounded in every mode.

        Returns:
            The digamma function of this value.

        Raises:
            ValueError: If `self` is zero or a negative integer.
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_special.digamma_rounded(
            self, precision, rounding_mode
        )

    def beta(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
        *,
        other: Self,
    ) raises BaseError -> Self:
        """Returns the beta function of this value and another.

        This is `gamma(a) * gamma(b) / gamma(a + b)`, and the order of the two
        does not matter. It is zero when only `a + b` is zero or a negative
        integer.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result, which is correctly
                rounded in every mode.
            other: The second argument.

        Returns:
            The beta function of the two values.

        Raises:
            ValueError: If an argument is zero or a negative integer. The only
                exception is a negative integer `-n` or below next to a
                positive integer `n`, where the value is finite.
            OverflowError: If the result is too large or too small to
                represent.
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_special.beta_rounded(
            self, other, precision, rounding_mode
        )

    def erf(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the error function of this value.

        This is `2/sqrt(pi)` times the integral of `e^(-t^2)` from zero to
        `self`. It lies between -1 and 1.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result, which is correctly
                rounded in every mode.

        Returns:
            The error function of this value.

        Raises:
            OverflowError: If `self` is too close to the smallest exponent to
                work with.
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_special.erf_rounded(self, precision, rounding_mode)

    def erfc(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns `1 - erf(self)`, the complementary error function.

        Every digit is right for a large `self` too, where subtracting
        `erf()` from one would keep none.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result, which is correctly
                rounded in every mode.

        Returns:
            The complementary error function of this value.

        Raises:
            OverflowError: If the result is too small to represent.
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_special.erfc_rounded(self, precision, rounding_mode)

    def zeta(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the Riemann zeta function of this value.

        Above one this is `1 + 1/2^x + 1/3^x + ...`. It is defined for every
        other value but one, and is zero at the negative even integers.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result, which is correctly
                rounded in every mode.

        Returns:
            The zeta function of this value.

        Raises:
            ValueError: If `self` is one.
            OverflowError: If the result is too large to represent.
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_special.zeta_rounded(self, precision, rounding_mode)

    @always_inline
    def ln(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the natural logarithm of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Every mode is decided
                rather than approximated; see `_round_by_deciding()`.

        Returns:
            The natural logarithm (base e) of this value.

        Raises:
            ValueError: If the value is zero or negative.
        """
        return bigdecimal_exponential.ln_rounded(self, precision, rounding_mode)

    @always_inline
    def ln(
        self,
        precision: Int,
        mut cache: MathCache,
    ) raises BaseError -> Self:
        """Returns the natural logarithm using a cache for ln(2)/ln(1.25).

        Args:
            precision: The number of significant digits for the result.
            cache: The shared math constant cache for ln(2) and ln(1.25).

        Returns:
            The natural logarithm (base e) of this value.

        Raises:
            ValueError: If the value is zero or negative.
        """
        return bigdecimal_exponential.ln(self, precision, cache)

    @always_inline
    def log(
        self,
        precision: Int = PRECISION,
        *,
        base: Self,
    ) raises BaseError -> Self:
        """Returns the logarithm of the BigDecimal number with the given base.

        Args:
            precision: The number of significant digits for the result.
            base: The logarithmic base.

        Returns:
            The logarithm of this value in the given base.

        Raises:
            ValueError: If the value or base is zero, negative, or if the
                base equals one.
        """
        return bigdecimal_exponential.log(self, base, precision)

    @always_inline
    def log10(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the base-10 logarithm of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Every mode is decided
                rather than approximated; see `_round_by_deciding()`.

        Returns:
            The base-10 logarithm of this value.

        Raises:
            ValueError: If the value is zero or negative.
        """
        return bigdecimal_exponential.log10_rounded(
            self, precision, rounding_mode
        )

    @always_inline
    def root(self, n: Int) raises BaseError -> Self:
        """Returns the nth root of the BigDecimal number with default
        precision.

        This is the spelling `Decimal128.root` and `MPF.root` share.

        Args:
            n: The degree of the root (e.g. 2 for square root, 3 for cube
                root).

        Returns:
            The nth root of this value.

        Raises:
            ValueError: If the value is negative for an even root, or if
                the root degree is invalid.
        """
        return bigdecimal_exponential.root(self, Self(n), precision=PRECISION)

    @always_inline
    def root(self, n: Int, precision: Int) raises BaseError -> Self:
        """Returns the nth root of the BigDecimal number.

        Args:
            n: The degree of the root (e.g. 2 for square root, 3 for cube
                root).
            precision: The number of significant digits for the result.

        Returns:
            The nth root of this value.

        Raises:
            ValueError: If the value is negative for an even root, or if
                the root degree is invalid.
        """
        return bigdecimal_exponential.root(self, Self(n), precision)

    @always_inline
    def root(self, root: Self) raises BaseError -> Self:
        """Returns the root of the BigDecimal number with default precision.

        A non-integral degree is permitted here, which is why the degree may
        be a `BigDecimal` at all.

        Args:
            root: The degree of the root (e.g. 2 for square root, 3 for cube
                root).

        Returns:
            The nth root of this value.

        Raises:
            ValueError: If the value is negative for an even root, or if
                the root degree is invalid.
        """
        return bigdecimal_exponential.root(self, root, precision=PRECISION)

    @always_inline
    def root(self, root: Self, precision: Int) raises BaseError -> Self:
        """Returns the root of the BigDecimal number.

        Args:
            root: The degree of the root (e.g. 2 for square root, 3 for cube
                root).
            precision: The number of significant digits for the result.

        Returns:
            The nth root of this value.

        Raises:
            ValueError: If the value is negative for an even root, or if
                the root degree is invalid.
        """
        return bigdecimal_exponential.root(self, root, precision)

    @always_inline
    def to_ieee754_decimal128(self) raises BaseError -> UInt128:
        """Returns this value in the IEEE 754 decimal128 interchange format.

        Returns:
            The sixteen bytes, as one integer, in the binary integer decimal
            encoding.

        Raises:
            ValueError: If the coefficient has more than 34 digits.
            OverflowError: If the exponent is outside the range the format
                holds, which is -6176 to 6111. A `BigDecimal` has neither limit, so this is
                the direction that can fail; round it first if the extra
                digits are not wanted.

        Notes:
            Trailing zeros are kept: `1.0` and `1` are one number and two
            encodings, and this writes the one it was given.
        """
        if self.coefficient.number_of_digits() > ieee754.DECIMAL128_PRECISION:
            raise ValueError(
                message=(
                    "The coefficient has more than 34 digits, which"
                    " decimal128 does not hold."
                ),
                function="BigDecimal.to_ieee754_decimal128()",
            )
        return ieee754.encode_decimal128(
            self.sign, self.coefficient.to_uint128(), -self.scale
        )

    @staticmethod
    def from_ieee754_decimal128(bits: UInt128) raises BaseError -> Self:
        """Returns an IEEE 754 decimal128 as a `BigDecimal`.

        Args:
            bits: The sixteen bytes, as one integer, in the binary integer
                decimal encoding.

        Returns:
            The same number, exactly, with the same trailing zeros.

        Raises:
            ValueError: If the bytes hold an infinity or a NaN, which this
                type does not have.

        Notes:
            Nothing is lost in this direction: 34 digits and an exponent
            inside 6144 are well within what a `BigDecimal` holds.
        """
        var parts = ieee754.decode_decimal128(bits)
        return Self(
            BigUInt.from_unsigned_integral_scalar(parts[1]),
            -parts[2],
            parts[0],
        )

    def sqrt(self) raises BaseError -> Self:
        """Returns the square root of the BigDecimal number with default
        precision.

        Returns:
            The square root of this value.

        Raises:
            ValueError: If the value is negative.
        """
        return bigdecimal_exponential.sqrt(self, precision=PRECISION)

    @always_inline
    def sqrt(
        self,
        precision: Int,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the square root of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Exact under every mode,
                unlike the other transcendentals: a root is algebraic, so
                squaring the candidate back settles which side of a boundary
                the true value falls on.

        Returns:
            The square root of this value.

        Raises:
            ValueError: If the value is negative.
        """
        return bigdecimal_exponential.sqrt(self, precision, rounding_mode)

    @always_inline
    def cbrt(self, precision: Int = PRECISION) raises BaseError -> Self:
        """Returns the cube root of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.

        Returns:
            The cube root of this value.

        Raises:
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_exponential.cbrt(self, precision)

    @always_inline
    def power(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
        *,
        exponent: Self,
    ) raises BaseError -> Self:
        """Returns the result of exponentiation with the given precision.
        See `exponential.power()` for more information.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `power_rounded()`.
            exponent: The power to raise this value to.

        Returns:
            This value raised to the given exponent.

        Raises:
            ValueError: If the operation is mathematically undefined.
            ZeroDivisionError: If zero is raised to a negative power.
            OverflowError: If the result is too large to represent.
        """
        return bigdecimal_exponential.power_rounded(
            self, exponent, precision, rounding_mode
        )

    # === Trigonometric operations === #
    @always_inline
    def sin(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the sine of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The sine of this value.

        Raises:
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_trigonometric.sin_rounded(
            self, precision, rounding_mode
        )

    @always_inline
    def cos(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the cosine of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The cosine of this value.

        Raises:
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_trigonometric.cos_rounded(
            self, precision, rounding_mode
        )

    @always_inline
    def tan(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the tangent of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The tangent of this value.

        Raises:
            ZeroDivisionError: At the singularities x = π/2 + nπ where
                cos(x) is zero and tan(x) is undefined.
        """
        return bigdecimal_trigonometric.tan_rounded(
            self, precision, rounding_mode
        )

    @always_inline
    def cot(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the cotangent of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The cotangent of this value.

        Raises:
            ZeroDivisionError: If this value is zero.
        """
        return bigdecimal_trigonometric.cot_rounded(
            self, precision, rounding_mode
        )

    @always_inline
    def csc(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the cosecant of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The cosecant of this value.

        Raises:
            ZeroDivisionError: If this value is zero.
        """
        return bigdecimal_trigonometric.csc_rounded(
            self, precision, rounding_mode
        )

    @always_inline
    def sec(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the secant of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The secant of this value.

        Raises:
            ZeroDivisionError: At the singularities x = π/2 + nπ where
                cos(x) is zero and sec(x) is undefined.
        """
        return bigdecimal_trigonometric.sec_rounded(
            self, precision, rounding_mode
        )

    @always_inline
    def arctan(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the arctangent of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The arctangent of this value in radians.

        Raises:
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_trigonometric.arctan_rounded(
            self, precision, rounding_mode
        )

    def arcsin(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the arcsine of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The arcsine of this value in radians, in `[-π/2, π/2]`.

        Raises:
            ValueError: If the value is outside `[-1, 1]`.
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_trigonometric.arcsin_rounded(
            self, precision, rounding_mode
        )

    def arccos(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the arccosine of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The arccosine of this value in radians, in `[0, π]`.

        Raises:
            ValueError: If the value is outside `[-1, 1]`.
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_trigonometric.arccos_rounded(
            self, precision, rounding_mode
        )

    def arctan2(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
        *,
        other: Self,
    ) raises BaseError -> Self:
        """Returns the angle of the point `(other, self)` from the x-axis.

        `self` is the ordinate and `other` the abscissa, which is the order
        `atan2(y, x)` has everywhere else.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.
            other: The abscissa of the point.

        Returns:
            The angle in radians, in `[-π, π]`. It is `-π` only for a `y`
            of `-0` and an `x` that is negative or `-0`.

        Raises:
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_trigonometric.arctan2_rounded(
            self, other, precision, rounding_mode
        )

    def expm1(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns `exp(self) - 1`, keeping the digits near zero.

        `exp(x) - 1` written out loses its answer for a small `x`: `exp(x)` is
        `1.000...` there, and subtracting the one discards the leading digits.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            `exp(self) - 1`.

        Raises:
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_exponential.expm1_rounded(
            self, precision, rounding_mode
        )

    def log1p(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns `ln(1 + self)`, keeping the digits near zero.

        `ln(1 + x)` written out loses its answer for a small `x`: `1 + x`
        rounds to one before the logarithm is reached.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            `ln(1 + self)`.

        Raises:
            ValueError: If `self <= -1`.
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_exponential.log1p_rounded(
            self, precision, rounding_mode
        )

    def hypot(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
        *,
        other: Self,
    ) raises BaseError -> Self:
        """Returns `sqrt(self*self + other*other)`, the hypotenuse.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result.
            other: The other leg.

        Returns:
            The hypotenuse, which is never negative.

        Raises:
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_exponential.hypot_rounded(
            self, other, precision, rounding_mode
        )

    def sinh(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the hyperbolic sine of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The hyperbolic sine of this value.

        Raises:
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_hyperbolic.sinh_rounded(
            self, precision, rounding_mode
        )

    def cosh(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the hyperbolic cosine of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The hyperbolic cosine of this value, never below one.

        Raises:
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_hyperbolic.cosh_rounded(
            self, precision, rounding_mode
        )

    def tanh(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the hyperbolic tangent of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The hyperbolic tangent of this value. Mathematically this lies
            in `(-1, 1)`; at a finite precision an argument large enough that
            the shortfall falls below the last digit returns exactly one,
            except under the modes that round toward zero.

        Raises:
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_hyperbolic.tanh_rounded(
            self, precision, rounding_mode
        )

    def arcsinh(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the inverse hyperbolic sine of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The inverse hyperbolic sine of this value.

        Raises:
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_hyperbolic.arcsinh_rounded(
            self, precision, rounding_mode
        )

    def arccosh(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the inverse hyperbolic cosine of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The inverse hyperbolic cosine of this value, never negative.

        Raises:
            ValueError: If the value is below one.
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_hyperbolic.arccosh_rounded(
            self, precision, rounding_mode
        )

    def arctanh(
        self,
        precision: Int = PRECISION,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns the inverse hyperbolic tangent of the BigDecimal number.

        Args:
            precision: The number of significant digits for the result.
            rounding_mode: How to round the result. Decided rather than
                approximated; see `_round_by_deciding()`.

        Returns:
            The inverse hyperbolic tangent of this value.

        Raises:
            ValueError: If the value is outside `(-1, 1)`.
            BaseError: If the underlying computation fails.
        """
        return bigdecimal_hyperbolic.arctanh_rounded(
            self, precision, rounding_mode
        )

    # === Arithmetic operations === #

    @always_inline
    def true_divide_inexact(
        self, other: Self, number_of_significant_digits: Int
    ) raises BaseError -> Self:
        """Returns the result of true division with inexact precision.
        See `arithmetics.true_divide_inexact()` for more information.

        Args:
            other: The divisor.
            number_of_significant_digits: The number of significant digits for the result.

        Returns:
            The quotient of the division with the specified significant digits.

        Raises:
            ZeroDivisionError: If the divisor is zero.
        """
        return bigdecimal_arithmetics.true_divide_inexact(
            self, other, number_of_significant_digits
        )

    @always_inline
    def true_divide_inexact_by_word(
        self, y: BigUInt.Word, number_of_significant_digits: Int
    ) raises BaseError -> Self:
        """Returns the result of division by a single-word integer.
        See `arithmetics.true_divide_inexact_by_word()` for more information.

        Args:
            y: The small unsigned integer divisor.
            number_of_significant_digits: The number of significant digits for the result.

        Returns:
            The quotient of dividing this value by the given word.

        Raises:
            ZeroDivisionError: If `y` is zero.
        """
        return bigdecimal_arithmetics.true_divide_inexact_by_word(
            self, y, number_of_significant_digits
        )

    @always_inline
    def truncate_divide(self, other: Self) raises BaseError -> Self:
        """Returns the result of truncating division of two BigDecimal numbers.
        See `arithmetics.truncate_divide()` for more information.

        Args:
            other: The divisor.

        Returns:
            The integer quotient, truncated toward zero.

        Raises:
            ZeroDivisionError: If the divisor is zero.
        """
        return bigdecimal_arithmetics.truncate_divide(self, other)

    # === Rounding operations === #

    @always_inline
    def round(
        self,
        ndigits: Int,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Rounds the number to the specified number of decimal places.

        Args:
            ndigits: Number of decimal places to round to.
            rounding_mode: Rounding mode to use. Default is `ROUND_HALF_EVEN`.
                RoundingMode.ROUND_DOWN: Round down.
                RoundingMode.ROUND_UP: Round up.
                RoundingMode.ROUND_HALF_UP: Round half up.
                RoundingMode.ROUND_HALF_EVEN: Round half even.

        Notes:
            If `ndigits` is negative, the last `ndigits` digits of the integer part of
            the number will be dropped and the scale will be `ndigits`.
            Examples:
                round(123.456, 2) -> 123.46
                round(123.456, -1) -> 12E+1
                round(123.456, -2) -> 1E+2
                round(123.456, -3) -> 0E+3
                round(678.890, -3) -> 1E+3

        Returns:
            A new `BigDecimal` rounded to the specified decimal places.

        Raises:
            BaseError: If the underlying rounding operation fails.
        """
        return bigdecimal_rounding.round(self, ndigits, rounding_mode)

    def round_to_precision(self, precision: Int) raises BaseError -> Self:
        """Rounds to `precision` significant digits, as an operation would.

        This is what Python's unary `+` does: it takes a value computed at
        some wider working precision and brings it back to the precision you
        actually want, HALF_EVEN, with no trailing zeros added.

        A carry out of the leading digit is handled, so the result never has
        more than `precision` significant digits: at precision 5,
        `0.99999999` rounds to `1.0000`, not `1.00000`.

        Args:
            precision: The number of significant digits to keep.

        Returns:
            A new `BigDecimal` rounded to `precision` significant digits.

        Raises:
            BaseError: If the underlying rounding operation fails.

        Examples:

        ```mojo
        from decimo import BigDecimal

        print(BigDecimal("1.2345678").round_to_precision(5))   # 1.2346
        print(BigDecimal("0.99999999").round_to_precision(5))  # 1.0000
        ```
        """
        var result = self.copy()
        result.round_to_precision_inplace(
            precision,
            RoundingMode.ROUND_HALF_EVEN,
            remove_extra_digit_due_to_rounding=True,
            fill_zeros_to_precision=False,
        )
        return result^

    @always_inline
    def round_to_precision_inplace(
        mut self,
        precision: Int,
        rounding_mode: RoundingMode,
        remove_extra_digit_due_to_rounding: Bool,
        fill_zeros_to_precision: Bool,
    ) raises BaseError:
        """Rounds the number to the specified precision in-place.

        Notes:

        Precision is the number of significant digits, not the number of
        decimal places. To round to a given number of decimal places, use
        `round()` instead.

        See `rounding.round_to_precision_inplace()` for more information.

        Args:
            precision: The number of significant digits to round to.
            rounding_mode: The rounding strategy to use.
            remove_extra_digit_due_to_rounding: Whether to remove an extra leading digit caused by rounding up.
            fill_zeros_to_precision: Whether to pad with trailing zeros to reach the target precision.

        Raises:
            BaseError: If the underlying rounding operation fails.
        """
        bigdecimal_rounding.round_to_precision_inplace(
            self,
            precision,
            rounding_mode,
            remove_extra_digit_due_to_rounding,
            fill_zeros_to_precision,
        )

    @always_inline
    def quantize(
        self,
        exp: Self,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Rounds this BigDecimal according to the scale of another BigDecimal.

        This method adjusts the scale (exponent) of this number to match the
        scale of `exp`, performing rounding if necessary. Unlike `round()`,
        which specifies the number of decimal places, `quantize()` uses the
        scale of another decimal as a template.

        Args:
            exp: A BigDecimal whose scale will be used as the target scale.
                The actual value of `exp` is ignored; only its scale matters.
            rounding_mode: The rounding mode to use. Default is ROUND_HALF_EVEN.

        Returns:
            A new BigDecimal with the same value (subject to rounding) and
            the same scale as `exp`.

        Raises:
            BaseError: If the underlying rounding operation fails.

        Examples:

        ```mojo
        from decimo import BigDecimal

        var x = BigDecimal("1.2345")

        # Use different scale templates
        print(x.quantize(BigDecimal("0.01")))   # "1.23" (scale=2)
        print(x.quantize(BigDecimal("0.1")))    # "1.2"  (scale=1)
        print(x.quantize(BigDecimal("1")))      # "1"    (scale=0)

        # Important: \"100\" and \"1E+2\" have different scales!
        print(x.quantize(BigDecimal("100")))    # "1"    (scale=0, same as above)
        print(x.quantize(BigDecimal("1E+2")))   # "0"    (scale=-2, rounds to hundreds)

        # Align currency amounts
        var price = BigDecimal("19.999")
        var cent = BigDecimal("0.01")
        print(price.quantize(cent))  # "20.00" (rounded to cents)
        ```

        Notes:
            See `decimo.bigdecimal.rounding.quantize()` for detailed examples
            and technical information.
        """
        return bigdecimal_rounding.quantize(self, exp, rounding_mode)

    def fma(self, a: Self, b: Self) raises BaseError -> Self:
        """Fused multiply-add: returns `self * a + b` with no intermediate
        rounding.

        Matches Python's `decimal.Decimal.fma(other, third)`.

        `self * a + b` is not the same thing: the operators round to
        `PRECISION` at each step, so a product that needs more digits than
        that is rounded once before the addition and once after. Here both
        steps are exact and the caller rounds what comes back, which is what
        `decimal` does and what makes the name honest.

        Args:
            a: The value to multiply by.
            b: The value to add after multiplication.

        Returns:
            The exact result of `self * a + b`.

        Raises:
            BaseError: If the underlying multiplication or addition fails.

        Examples:

        ```
        BigDecimal("2").fma(BigDecimal("3"), BigDecimal("4"))    # 10 (2*3+4)
        BigDecimal("1.5").fma(BigDecimal("2"), BigDecimal("0.1"))  # 3.1
        ```
        """
        return self.multiply(a, precision=0).add(b, precision=0)

    def truncate(self) raises BaseError -> Self:
        """Returns self truncated toward zero (removes the fractional part).

        Returns a BigDecimal with scale 0.

        Returns:
            The truncated integer part of this value.

        Raises:
            BaseError: If the underlying rounding operation fails.
        """
        if self.scale <= 0:
            return self.copy()
        return bigdecimal_rounding.round(
            self, ndigits=0, rounding_mode=RoundingMode.down
        )

    def to_integral_value(
        self,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns this value rounded to a whole number, by `rounding_mode`.

        Equivalent to `decimal.Decimal.to_integral_value()` in Python. A value
        with no digits after the point is returned as it is, exponent and all:
        `1E+2` stays `1E+2` rather than becoming `100`.

        Args:
            rounding_mode: How to round. Defaults to `ROUND_HALF_EVEN`, the
                default of Python's context.

        Returns:
            The whole number, with no digits after the point.

        Raises:
            BaseError: If the underlying rounding operation fails.

        Examples:

        ```mojo
        from decimo import BigDecimal, RoundingMode

        print(BigDecimal("2.5").to_integral_value())  # 2
        print(BigDecimal("-2.5").to_integral_value(RoundingMode.half_up))
        # -3
        ```
        """
        if self.scale <= 0:
            return self.copy()
        return bigdecimal_rounding.round(
            self, ndigits=0, rounding_mode=rounding_mode
        )

    def to_integral_exact(
        self,
        rounding_mode: RoundingMode = RoundingMode.ROUND_HALF_EVEN,
    ) raises BaseError -> Self:
        """Returns this value rounded to a whole number, by `rounding_mode`.

        The same value as `to_integral_value()`. In Python the two differ
        only in the flags they raise in the context, and `BigDecimal` keeps no
        flags. Use `is_integer()` to ask whether the rounding changed the
        value.

        Args:
            rounding_mode: How to round. Defaults to `ROUND_HALF_EVEN`.

        Returns:
            The whole number, with no digits after the point.

        Raises:
            BaseError: If the underlying rounding operation fails.
        """
        return self.to_integral_value(rounding_mode)

    # ===------------------------------------------------------------------=== #
    # Other methods
    # ===------------------------------------------------------------------=== #

    def adjusted(self) -> Int:
        """Returns the adjusted exponent.

        This is the exponent of the number when written with a single leading
        digit in scientific notation.  Equivalently,
        `as_tuple_exponent + number_of_digits - 1` where `as_tuple_exponent`
        is `-scale`.

        For zero, the adjusted exponent is always 0 regardless of scale,
        matching Python's behavior.

        Examples:

        ```
        BigDecimal("123.45").adjusted()   # 2   (1.2345E+2)
        BigDecimal("0.00123").adjusted()  # -3  (1.23E-3)
        BigDecimal("100").adjusted()      # 2   (1E+2)
        BigDecimal("1").adjusted()        # 0   (1E0)
        BigDecimal("0.00").adjusted()     # 0   (zero has no order of magnitude)
        ```

        Returns:
            The adjusted exponent of this number.
        """
        if self.coefficient.is_zero():
            return 0
        return self.coefficient.number_of_digits() - 1 - self.scale

    def exponent(self) -> Int:
        """Returns the power of ten that `significand()` is multiplied by.

        It is the exponent of `as_tuple()`, and of `decimal`'s in Python. The
        value is `significand() * 10^exponent()`, with a minus sign if
        `is_negative()`.

        Examples:

        ```
        BigDecimal("123.45").exponent()   # -2
        BigDecimal("1.50").exponent()     # -2
        BigDecimal("12E+3").exponent()    # 3
        ```

        Returns:
            The exponent.
        """
        return -self.scale

    def significand(self) -> BigInt:
        """Returns the digits of this number as an integer, without the sign.

        Trailing zeros count: that of `1.50` is 150. See `exponent()`.

        Examples:

        ```
        BigDecimal("-123.45").significand()   # 12345
        BigDecimal("1.50").significand()      # 150
        BigDecimal("12E+3").significand()     # 12
        ```

        Returns:
            The integer, not negative.
        """
        return BigInt.from_biguint(self.coefficient)

    def as_tuple(self) -> Tuple[Bool, List[UInt8], Int]:
        """Returns a 3-tuple `(sign, digits, exponent)`.

        The components are:
        - `sign`: `False` for positive/zero, `True` for negative.
        - `digits`: each decimal digit of the coefficient as a `UInt8` in 0–9,
          most-significant first. Equivalent to Python's `digits` tuple.
        - `exponent`: `-scale`, i.e. the power of 10 such that
          `value = coefficient × 10^exponent`. Negative exponent means digits
          after the decimal point; positive means trailing zeros.

        Returns:
            `Tuple[Bool, List[UInt8], Int]`

        Examples:

        ```
        var sign, digits, exp = BigDecimal("7.25").as_tuple()
        # sign=False, digits=[7, 2, 5], exp=-2
        # => 7.25 matches Python: Decimal("7.25").as_tuple()
        #    -> DecimalTuple(sign=0, digits=(7, 2, 5), exponent=-2)

        var sign, digits, exp = BigDecimal("-0.001").as_tuple()
        # sign=True, digits=[1], exp=-3

        var sign, digits, exp = BigDecimal("1E+5").as_tuple()
        # sign=False, digits=[1], exp=5
        ```

        Notes:

        To reconstruct the value from the tuple, join the digits into a
        coefficient string, parse as BigUInt, then apply sign and exponent.

        This method is designed to match Python's `decimal.Decimal.as_tuple()`
        output, except that the `digits` are returned as a `List[UInt8]`
        instead of a `Tuple[int]` for better performance in Mojo.
        """
        var coef_str = self.coefficient.to_string()
        var coef_byte = StringSpan(coef_str).as_bytes()
        var n = len(coef_byte)
        var ptr = coef_byte.unsafe_ptr()
        var digits = List[UInt8](capacity=n)
        for i in range(n):
            digits.append(ptr[unsafe_offset=i] - 48)  # 48 == ord('0')
        return (self.sign, digits^, -self.scale)

    def as_integer_ratio(self) raises BaseError -> Tuple[BigInt, BigInt]:
        """Returns the value as an exact fraction, in lowest terms.

        Equivalent to `decimal.Decimal.as_integer_ratio()` in Python. The
        denominator is positive, and the sign is carried by the numerator.
        Zero, negative zero included, is `(0, 1)`.

        Returns:
            The pair `(numerator, denominator)`.

        Raises:
            BaseError: If the underlying integer arithmetic fails.

        Examples:

        ```mojo
        from decimo import BigDecimal

        var n, d = BigDecimal("-0.75").as_integer_ratio()  # -3, 4
        var m, e = BigDecimal("1.5E+3").as_integer_ratio()  # 1500, 1
        ```
        """
        var numerator = BigInt.from_biguint(self.coefficient)
        if self.sign and not numerator.is_zero():
            numerator = -numerator
        if self.scale <= 0:
            return (numerator * (BigInt(10) ** (-self.scale)), BigInt.one())

        var denominator = BigInt(10) ** self.scale
        var common = gcd(numerator, denominator)
        if common.is_one():
            return (numerator^, denominator^)
        return (numerator // common, denominator // common)

    @always_inline
    def copy_abs(self) -> Self:
        """Returns a copy with the sign set to positive.

        Equivalent to `abs(self)`. Matches Python's
        `decimal.Decimal.copy_abs()`.

        Returns:
            A copy of this number with positive sign.
        """
        return self.__abs__()

    @always_inline
    def copy_negate(self) -> Self:
        """Returns a copy with the sign inverted.

        Equivalent to `-self`. Matches Python's
        `decimal.Decimal.copy_negate()`.

        Returns:
            A copy of this number with the opposite sign.
        """
        return self.__neg__()

    @always_inline
    def copy_sign(self, other: Self) -> Self:
        """Returns a copy of `self` with the sign of `other`.

        Matches Python's `decimal.Decimal.copy_sign(other)`.

        Args:
            other: The BigDecimal whose sign to copy.

        Returns:
            A copy of this number with the sign taken from `other`.
        """
        return Self(
            coefficient=self.coefficient.copy(),
            scale=self.scale,
            sign=other.sign,
        )

    @always_inline
    def same_quantum(self, other: Self) -> Bool:
        """Returns True if both operands have the same scale (exponent).

        Matches Python's `decimal.Decimal.same_quantum(other)`.  Two numbers
        are in the same quantum when they have the same scale, meaning they
        are expressed with the same number of decimal places.

        Args:
            other: The BigDecimal to compare quantum with.

        Examples:

        ```
        BigDecimal("1.23").same_quantum(BigDecimal("4.56"))   # True  (both scale=2)
        BigDecimal("1.2").same_quantum(BigDecimal("4.56"))    # False (scale 1 vs 2)
        BigDecimal("100").same_quantum(BigDecimal("1"))       # True  (both scale=0)
        ```

        Returns:
            True if both values have the same scale, False otherwise.
        """
        return self.scale == other.scale

    @always_inline
    def scaleb(self, n: Int) raises BaseError -> Self:
        """Multiplies the value by 10^n by adjusting the scale.

        Matches Python's `decimal.Decimal.scaleb(other)`.  The name
        comes from the IEEE 754 "scaleB" (scale Binary/Base) operation.

        This operation is O(1) — it only changes the exponent without
        touching the coefficient digits.

        Args:
            n: The power of ten to scale by.  Positive values make the
                number larger, negative values make it smaller.

        Returns:
            A new BigDecimal whose value is `self * 10^n`.

        Raises:
            OverflowError: If the scale of the result is out of range.

        Examples:

        ```
        BigDecimal("1.23").scaleb(2)   # 123
        BigDecimal("1.23").scaleb(-2)  # 0.0123
        BigDecimal("100").scaleb(-1)   # 10
        ```
        """
        # Past twice the limit every `n` is out of range, and the bound keeps
        # the subtraction from wrapping.
        comptime FARTHEST = 2 * MAX_SCALE + 1
        var result = self.copy()
        result.scale = bigdecimal_arithmetics.checked_scale(
            self.scale - max(min(n, FARTHEST), -FARTHEST), "scaleb()"
        )
        return result^

    def extend_precision(self, precision_diff: Int) -> Self:
        """Returns a number with additional decimal places (trailing zeros).
        This multiplies the coefficient by 10^precision_diff and increases
        the scale accordingly, preserving the numeric value.
        If `precision_diff` is negative, nothing is done and the
        original number is returned.

        Args:
            precision_diff: The number of decimal places to add, which must be
                non-negative.

        Returns:
            A new BigDecimal with increased precision.

        Notes:

        In debug mode, negative `precision_diff` raises an assertion error.

        Examples:

        ```
        print(BigDecimal("123.456").extend_precision(5))  # Output: 123.45600000
        print(BigDecimal("123456").extend_precision(3))  # Output: 123456.000
        print(BigDecimal("123456").extend_precision(-1))  # Output: 123456 (no change)
        ```
        """
        debug_assert(
            precision_diff >= 0,
            "bigdecimal.BigDecimal.extend_precision(): ",
            "precision_diff must be non-negative, got: ",
            precision_diff,
        )

        if precision_diff <= 0:
            return self.copy()

        return Self(
            biguint_arithmetics.multiply_by_power_of_ten(
                self.coefficient, precision_diff
            ),
            self.scale + precision_diff,
            self.sign,
        )

    def extend_precision_inplace(mut self, precision_diff: Int):
        """Add additional decimal places (trailing zeros) in-place.
        This multiplies the coefficient by 10^precision_diff and increases
        the scale accordingly, preserving the numeric value.
        If `precision_diff` is negative, nothing is done and the
        original number is returned.

        Args:
            precision_diff: The number of decimal places to add, which must be
                non-negative.

        Notes:

        In debug mode, negative `precision_diff` raises an assertion error.

        Examples:
        ```
        BigDecimal("123.456).extend_precision_inplace(5)  # Output: 123.45600000
        BigDecimal("123456").extend_precision_inplace(3)  # Output: 123456.000
        BigDecimal("123456").extend_precision_inplace(-1)  # Output: 123456 (no change)
        ```
        """
        debug_assert(
            precision_diff >= 0,
            "bigdecimal.BigDecimal.extend_precision(): ",
            "precision_diff must be non-negative, got: ",
            precision_diff,
        )

        if precision_diff <= 0:
            return

        biguint_arithmetics.multiply_by_power_of_ten_inplace(
            self.coefficient, precision_diff
        )
        self.scale += precision_diff

    def internal_representation(self) -> String:
        """Returns the internal representation of the BigDecimal as a String.

        Returns:
            A formatted string showing the coefficient, scale, sign, and words.
        """
        # Collect all labels to find max width
        var fixed_labels = List[String]()
        fixed_labels.append("number:")
        fixed_labels.append("coefficient:")
        fixed_labels.append("negative:")
        fixed_labels.append("scale:")
        var max_label_len = 0
        for i in range(len(fixed_labels)):
            if fixed_labels[i].byte_length() > max_label_len:
                max_label_len = fixed_labels[i].byte_length()
        for i in range(len(self.coefficient.words)):
            var label_len = "word :".byte_length() + String(i).byte_length()
            if label_len > max_label_len:
                max_label_len = label_len

        var col = max_label_len + 4  # 4 spaces after longest label
        var value_width = 30
        var sep_line = String("-") * (col + value_width)

        var result = String("\nInternal Representation Details of BigDecimal\n")
        result += sep_line + "\n"

        # number line
        var string_of_number = self.to_string(line_width=value_width).split(
            "\n"
        )
        result += "number:" + String(" ") * (col - "number:".byte_length())
        for i in range(len(string_of_number)):
            if i > 0:
                result += String(" ") * col
            result += string_of_number[i] + "\n"

        # coefficient line
        var string_of_coefficient = self.coefficient.to_string(
            line_width=value_width
        ).split("\n")
        var coeff_label = String("coefficient:")
        result += coeff_label + String(" ") * (col - coeff_label.byte_length())
        for i in range(len(string_of_coefficient)):
            if i > 0:
                result += String(" ") * col
            result += string_of_coefficient[i] + "\n"

        # negative line
        result += "negative:" + String(" ") * (col - "negative:".byte_length())
        result += String(self.sign) + "\n"

        # scale line
        result += "scale:" + String(" ") * (col - "scale:".byte_length())
        result += String(self.scale) + "\n"

        # word lines
        for i in range(len(self.coefficient.words)):
            var label = "word " + String(i) + ":"
            result += label + String(" ") * (col - label.byte_length())
            result += (
                decimo_str.rjust(
                    String(self.coefficient.words[i]),
                    BigUInt.DIGITS_PER_WORD,
                    fillchar="0",
                )
                + "\n"
            )

        result += sep_line
        return result^

    def print_internal_representation(self):
        """Prints the internal representation of the BigDecimal."""
        print(self.internal_representation())

    def print_representation_as_components(self):
        """Prints the representation of the BigDecimal as components."""
        print(
            (
                "BigDecimal(\n    coefficient=BigUInt(\n       "
                " words=List[BigUInt.Word](\n            "
            ),
            end="",
        )
        ref words = self.coefficient.words
        for i in range(len(words)):
            if i != len(words) - 1:
                print(words[i], end=",\n            ")
            else:
                print(words[i], end=",\n        ),\n    ),\n")
        print(
            "    scale=",
            self.scale,
            ",\n    sign=",
            self.sign,
            ")",
            sep="",
        )

    def is_integer(self) -> Bool:
        """Returns True if this number represents an integer value.

        Returns:
            True if there is no fractional part, False otherwise.
        """
        # A zero is whole at any scale, `0.00` included.
        return (
            self.coefficient.is_zero()
            or self.number_of_trailing_zeros() >= self.scale
        )

    @always_inline
    def is_negative(self) -> Bool:
        """Returns True if this number represents a negative value.

        Returns:
            True if negative, False otherwise.
        """
        return self.sign

    @always_inline
    def is_positive(self) -> Bool:
        """Returns True if this number represents a strictly positive value.

        Returns:
            True if strictly positive, False otherwise.
        """
        return not self.sign and not self.coefficient.is_zero()

    def signum(self) -> Self:
        """Returns the sign of this value: 1, -1, or 0 for a zero of either
        sign.

        Returns:
            The sign, as a `BigDecimal`.
        """
        if self.is_zero():
            return Self(0)
        return Self(-1) if self.sign else Self(1)

    def is_odd(self) raises BaseError -> Bool:
        """Returns True if this number represents an odd value.

        Returns:
            True if the integer part is odd, False otherwise.

        Raises:
            IndexError: If accessing the digit at the truncation position fails.
        """
        if self.scale < 0:
            return False

        var cutoff_digit = self.coefficient.ith_digit(self.scale)
        if cutoff_digit % 2 == 0:
            return False
        else:
            return True

    def is_one(self) raises BaseError -> Bool:
        """Returns True if this number represents one.

        Returns:
            True if the value equals 1, False otherwise.

        Raises:
            IndexError: If accessing the digit at the truncation position fails.
        """
        if self.sign:
            return False
        if self.scale < 0:
            return False
        var number_of_digits = self.coefficient.number_of_digits()
        if number_of_digits - self.scale != 1:
            return False
        if number_of_digits - self.number_of_trailing_zeros() != 1:
            return False
        if self.coefficient.ith_digit(self.scale) != 1:
            return False
        return True

    @always_inline
    def is_zero(self) -> Bool:
        """Returns True if this number represents zero.

        Returns:
            True if the value equals 0, False otherwise.
        """
        return self.coefficient.is_zero()

    def normalize(self) raises BaseError -> Self:
        """Removes trailing zeros from coefficient while adjusting scale.

        For example,
        1.2345000 (coefficient = 123450000, scale = 7) is normalized to
        1.2345 (coefficient = 12345, scale = 4).

        Notes:

        Only call it when necessary. Do not normalize after every operation.
        The information conveyed by trailing zeros in the coefficient may be
        useful for some applications, as it indicates the precision of the
        number. Normalization may cause loss of this information.

        Returns:
            A new `BigDecimal` with trailing zeros removed.

        Raises:
            BaseError: If the underlying division operation fails.
        """
        if self.coefficient.is_zero():
            return Self(BigUInt(raw_words=[0]), 0, False)

        # At the largest exponent, zeros that keep the scale in range stay.
        var number_of_digits_to_remove = max(
            min(self.number_of_trailing_zeros(), self.scale + MAX_SCALE), 0
        )

        var number_of_words_to_remove = (
            number_of_digits_to_remove // BigUInt.DIGITS_PER_WORD
        )
        var number_of_remaining_digits_to_remove = (
            number_of_digits_to_remove % BigUInt.DIGITS_PER_WORD
        )

        var kept = len(self.coefficient.words) - number_of_words_to_remove
        var words = List[BigUInt.Word](capacity=kept)
        for index in range(
            number_of_words_to_remove, len(self.coefficient.words)
        ):
            words.append(self.coefficient.words[index])
        var coefficient = BigUInt(raw_words=words^)

        # `number_of_remaining_digits_to_remove` runs from 0 to
        # `DIGITS_PER_WORD - 1`. This used to be an `if` chain stopping at 8,
        # which was every case a nine-digit word could produce; a wider word
        # folded all the larger shifts into the last branch and divided by the
        # wrong power of ten.
        if number_of_remaining_digits_to_remove > 0:
            var divisor = BigUInt.Word(1)
            for _ in range(number_of_remaining_digits_to_remove):
                divisor *= 10
            coefficient = coefficient // BigUInt(raw_words=[divisor])

        return Self(
            coefficient^,
            self.scale - number_of_digits_to_remove,
            self.sign,
        )

    def number_of_trailing_zeros(self) -> Int:
        """Returns the number of trailing zeros in the coefficient.

        Returns:
            The count of trailing zero digits.
        """
        if self.coefficient.is_zero():
            return 0

        # Count trailing zero words
        var number_of_zero_words = 0
        while self.coefficient.words[number_of_zero_words] == BigUInt.Word(0):
            number_of_zero_words += 1

        # Count trailing zeros in the last non-zero word
        var number_of_trailing_zeros = 0
        var last_non_zero_word = self.coefficient.words[number_of_zero_words]
        while (last_non_zero_word % BigUInt.Word(10)) == 0:
            last_non_zero_word = last_non_zero_word // BigUInt.Word(10)
            number_of_trailing_zeros += 1

        return (
            number_of_zero_words * BigUInt.DIGITS_PER_WORD
            + number_of_trailing_zeros
        )

    def number_of_digits(self) -> Int:
        """Returns the total number of digits in the coefficient.

        This counts all digits stored in the coefficient, including any
        trailing zeros that were explicitly provided (e.g. `"1.0000"` has 5).
        Equivalent to `len(coefficient_as_string)`.

        Examples:

        ```
        BigDecimal("123.456").number_of_digits()   # 6
        BigDecimal("0.00123").number_of_digits()   # 3
        BigDecimal("100.00").number_of_digits()    # 5  (trailing zeros in fractional part)
        BigDecimal("100").number_of_digits()       # 3
        ```

        Returns:
            The total count of decimal digits in the coefficient.
        """
        return self.coefficient.number_of_digits()


# ===----------------------------------------------------------------------=== #
# Module-level helpers
# ===----------------------------------------------------------------------=== #


def _insert_digit_separators(s: String, delimiter: String) -> String:
    """Insert `delimiter` every 3 digits in both the integer and
    fractional parts of a numeric string.

    The function is aware of an optional leading `-` sign and a trailing
    exponent suffix (`E+3`, `E-12`, …).  Only the mantissa digits are
    grouped; the sign and exponent are preserved verbatim.

    Examples (with `delimiter = "_"`):
      `"1234567"`          → `"1_234_567"`
      `"1234567.891011"`   → `"1_234_567.891_011"`
      `"12.345678E+6"`     → `"12.345_678E+6"`
      `"-0.00123"`         → `"-0.001_23"`
    """
    if not delimiter:
        return s

    var sb = StringSpan(s).as_bytes()
    var n = len(sb)
    var ptr = sb.unsafe_ptr()

    # Locate optional leading minus (ASCII 45)
    var start = 0
    if n > 0 and ptr[unsafe_offset=0] == 45:
        start = 1

    # Locate optional exponent suffix 'E' (ASCII 69)
    var e_pos = n  # points past end if no 'E'
    for i in range(start, n):
        if ptr[unsafe_offset=i] == 69:
            e_pos = i
            break

    # Locate optional decimal point '.' (ASCII 46) within the mantissa
    var dot_pos = -1
    for i in range(start, e_pos):
        if ptr[unsafe_offset=i] == 46:
            dot_pos = i
            break

    # Determine integer-part and fractional-part ranges within `s`
    var int_end = dot_pos if dot_pos >= 0 else e_pos
    var int_part = String(s[byte=start:int_end])

    var frac_part = String("")
    if dot_pos >= 0:
        frac_part = String(s[byte = dot_pos + 1 : e_pos])

    # --- Group integer part (right-to-left every 3 digits) ---
    var int_len = int_part.byte_length()
    if int_len > 3:
        var blocks = List[String](capacity=int_len // 3 + 1)
        var end_i = int_len
        var start_i = end_i - 3
        while start_i > 0:
            blocks.append(String(int_part[byte=start_i:end_i]))
            end_i = start_i
            start_i = end_i - 3
        blocks.append(String(int_part[byte=0:end_i]))
        blocks.reverse()
        int_part = delimiter.join(blocks)

    # --- Group fractional part (left-to-right every 3 digits) ---
    var frac_len = frac_part.byte_length()
    if frac_len > 3:
        var blocks = List[String](capacity=frac_len // 3 + 1)
        var i = 0
        while i + 3 < frac_len:
            blocks.append(String(frac_part[byte = i : i + 3]))
            i += 3
        blocks.append(String(frac_part[byte=i:]))
        frac_part = delimiter.join(blocks)

    # --- Rebuild ---
    var result = String(s[byte=:start])  # sign (if any)
    result += int_part
    if dot_pos >= 0:
        result += "."
        result += frac_part
    if e_pos < n:
        result += String(s[byte=e_pos:])  # exponent suffix
    return result^


# ===----------------------------------------------------------------------=== #
# Helpers for exact float conversion
#
# `multiply_by_word_inplace()` needs its multiplier below BASE, or the carry
# out of a word no longer fits in one. So both of these step by the largest
# power that stays under `BASE` and finish with the remainder.
# ===----------------------------------------------------------------------=== #


def _largest_power_below_base[base: Int]() -> BigUInt.Word:
    """The largest power of `base` that a word holds, as the word itself."""
    comptime FACTOR = BigUInt.Word(base)
    var value = BigUInt.Word(1)
    while value <= BigUInt.Word(BigUInt.BASE_MAX) // FACTOR:
        value *= FACTOR
    return value


def _steps_below_base[base: Int]() -> Int:
    """How many times `base` multiplies into one word."""
    comptime FACTOR = BigUInt.Word(base)
    var value = BigUInt.Word(1)
    var steps = 0
    while value <= BigUInt.Word(BigUInt.BASE_MAX) // FACTOR:
        value *= FACTOR
        steps += 1
    return steps


def _multiply_by_power_of_five(mut x: BigUInt, n: Int):
    """Multiplies `x` by `5^n` in place."""
    # Derived rather than written out: a nine-digit word took 5^12 and an
    # eighteen-digit one takes 5^25, and neither number should be a literal.
    comptime STEP = _steps_below_base[5]()
    comptime STEP_FACTOR = _largest_power_below_base[5]()
    var remaining = n
    while remaining >= STEP:
        biguint_arithmetics.multiply_by_word_inplace(x, STEP_FACTOR)
        remaining -= STEP
    if remaining > 0:
        var factor = BigUInt.Word(1)
        for _ in range(remaining):
            factor *= 5
        biguint_arithmetics.multiply_by_word_inplace(x, factor)


def _multiply_by_power_of_two(mut x: BigUInt, n: Int):
    """Multiplies `x` by `2^n` in place."""
    comptime STEP = _steps_below_base[2]()
    comptime STEP_FACTOR = _largest_power_below_base[2]()
    var remaining = n
    while remaining >= STEP:
        biguint_arithmetics.multiply_by_word_inplace(x, STEP_FACTOR)
        remaining -= STEP
    if remaining > 0:
        biguint_arithmetics.multiply_by_word_inplace(
            x, BigUInt.Word(1) << BigUInt.Word(remaining)
        )


def _from_plain_string(
    value: StringSpan,
) raises BaseError -> Optional[BigDecimal]:
    """Reads `[-+]?digits[.digits]` into words without an intermediate list.

    Args:
        value: The text to read.

    Returns:
        The value, or nothing when the text is not of that shape -- an
        exponent, a separator, a second point, no digits at all -- in which
        case the caller falls back to `parse_numeric_string()`.

    Raises:
        BaseError: If building the coefficient fails.

    Notes:

    Leading zeros need no attention: packing `000123` into a word gives the
    same number as packing `123`, and `remove_leading_empty_words()` drops
    what is left over.
    """
    var bytes = value.as_bytes()
    var length = len(bytes)
    var start = 0
    var sign = False
    if length > 0 and (bytes[0] == 0x2D or bytes[0] == 0x2B):
        sign = bytes[0] == 0x2D
        start = 1

    var point = -1
    var digits = 0
    for index in range(start, length):
        var character = bytes[index]
        if character >= 0x30 and character <= 0x39:
            digits += 1
        elif character == 0x2E and point < 0:
            point = index
        else:
            return None
    if digits == 0:
        return None

    var scale = 0 if point < 0 else length - point - 1
    var coefficient = BigUInt(
        uninitialized_capacity=math.ceildiv(digits, BigUInt.DIGITS_PER_WORD)
    )

    # Right to left, since a word holds the *lowest* eighteen digits; the
    # point is stepped over wherever it falls.
    var index = length - 1
    var remaining = digits
    while remaining > 0:
        var word: BigUInt.Word = 0
        var place: BigUInt.Word = 1
        var taken = 0
        while taken < BigUInt.DIGITS_PER_WORD and remaining > 0:
            var character = bytes[index]
            if character != 0x2E:
                word += BigUInt.Word(character - 0x30) * place
                place *= 10
                taken += 1
                remaining -= 1
            index -= 1
        coefficient.words.append(word)

    coefficient.remove_leading_empty_words()
    return BigDecimal(coefficient=coefficient^, scale=scale, sign=sign)
