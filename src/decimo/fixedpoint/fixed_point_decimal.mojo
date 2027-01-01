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
"""Implements the `FixedPointDecimal` type.

Two rules decide where a number is rounded:

1. Between types, nothing is rounded unless a rounding mode is named.
2. Within one type, `*`, `/` and `round()` round once, half to even unless
   another mode is given.
"""

from std.hash.hasher import Hasher
from std.os import abort

from decimo.bigdecimal.bigdecimal import BigDecimal
from decimo.biguint.biguint import BigUInt
from decimo.decimal128.decimal128 import Decimal128
from decimo.decimal128.utility import power_of_10
from decimo.errors import BaseError, OverflowError, ValueError
import decimo.fixedpoint.arithmetics as fixed_arithmetics
from decimo.rounding_mode import RoundingMode
from decimo.str import group_digits, parse_numeric_string, plain_number
from decimo.traits import Numeric, Parsable


@always_inline("builtin")
def _larger(a: Int, b: Int) -> Int:
    """The larger of two numbers.

    It is evaluated while the program is parsed, which `max()` is not, so that
    the type of a sum is the same as one that is written out.
    """
    return a if a > b else b


def _ten_to(exponent: Int) -> Int256:
    """A power of ten for the compiler, and 1 for a negative exponent.

    The compiler works out constants before it looks at the checks, so with
    `[12, -1]` a negative power would hide the message about the parameters.
    """
    return Int256(10) ** max(exponent, 0)


@always_inline
def _checked_int(value: IntLiteral) -> Int:
    """An integer literal as an `Int`, if it fits.

    A literal that is passed as an `Int` loses its high bits without an error.
    """
    comptime V = type_of(value)()
    comptime assert (
        V >= -9223372036854775808 and V <= 9223372036854775807
    ), "the integer does not fit in an Int; write it as a value of the type"
    return Int(value)


comptime FixedDec = FixedPointDecimal
"""A decimal with its precision and scale in the type, as `FixedDec[12, 2]`."""


struct FixedPointDecimal[precision: Int, scale: Int](
    Absable,
    Boolable,
    Comparable,
    Floatable,
    Hashable,
    IntableRaising,
    Numeric,
    Parsable,
    TrivialRegisterPassable,
    Writable,
):
    """A decimal number with a fixed number of decimal places.

    `precision` is the number of all digits, before and after the decimal point
    together, and `scale` the number of those after it. This is the `DECIMAL`
    of SQL, and the decimal of Apache Arrow and Parquet.

    ```mojo
    from decimo.prelude import *

    comptime Price = FixedPointDecimal[12, 2]

    def main() raises:
        var price = Price("19.99")
        print(price * 3)  # 59.97
    ```

    Parameters:
        precision: The number of digits in all, 1 to 38.
        scale: The number of digits after the decimal point, 0 to `precision`.

    Notes:

    Types with a different precision or scale are different types, and an
    operator does not accept a value of each: a hidden conversion could round.
    The compiler refuses it. Say what you want instead:

    - `price.multiply_to[12, 2](rate, .half_up)` rounds the product once.
    - `a.add_exact(b)`, `a.subtract_exact(b)` and `a.multiply_exact(b)` return
      a wider type and never round.
    - `a.rescale[12, 2]()` converts, and raises if a digit would be lost. Then
      two values can be compared, too.

    `*` and `/` of two values of one type return that type, so they round. A
    function for any `Numeric` type rounds every product, and a sum can
    overflow on the way although the total fits. To add up a column, widen the
    values first: `total += x.rescale[38, 2]()` or
    `total += x.multiply_exact(y).rescale[38, 4]()`.

    A value takes 16 bytes. It is the integer `value * 10^scale`, as a signed
    128-bit integer, which is how Arrow stores a decimal128. `Storage` is the
    type of that integer; code for any precision should use this name.
    """

    comptime Failure = BaseError
    """What an operation raises."""

    comptime Storage = Int128
    """The type of the unscaled value."""

    comptime _IS_TYPE = 1 <= Self.precision <= 38 and (
        0 <= Self.scale <= Self.precision
    )
    """Whether the parameters are allowed.

    Every value is made by a constructor that checks it.
    """

    comptime _NOT_A_TYPE = (
        "the precision of a FixedPointDecimal must be 1 to 38, and the scale"
        " 0 to the precision"
    )
    """What the compiler says if they are not."""

    comptime _LIMIT = Int128(_ten_to(Self.precision))
    """The first magnitude that does not fit."""

    var _unscaled: Self.Storage
    """The value times `10^scale`."""

    # ===------------------------------------------------------------------=== #
    # Special values
    # ===------------------------------------------------------------------=== #

    @always_inline
    @staticmethod
    def zero() -> Self:
        """Returns zero.

        Returns:
            The value 0.
        """
        return Self(_unscaled=0)

    @always_inline
    @staticmethod
    def one() -> Self:
        """Returns one. Does not compile if the type has no digit before the
        decimal point.

        Returns:
            The value 1.
        """
        comptime assert Self._IS_TYPE, Self._NOT_A_TYPE
        comptime assert (
            Self.scale < Self.precision
        ), "1 does not fit in a type without digits before the decimal point"
        return Self(_unscaled=Int128(10) ** Self.scale)

    @always_inline
    @staticmethod
    def MAX() -> Self:
        """Returns the largest value.

        Returns:
            The value with the digit 9 in every place.
        """
        comptime assert Self._IS_TYPE, Self._NOT_A_TYPE
        return Self(_unscaled=Self._LIMIT - 1)

    @always_inline
    @staticmethod
    def MIN() -> Self:
        """Returns the smallest value, which is negative.

        Returns:
            The negative of `MAX()`.
        """
        comptime assert Self._IS_TYPE, Self._NOT_A_TYPE
        return Self(_unscaled=1 - Self._LIMIT)

    # ===------------------------------------------------------------------=== #
    # Constructors
    # ===------------------------------------------------------------------=== #

    @always_inline
    def __init__(out self, *, _unscaled: Self.Storage):
        """Takes an unscaled value without a check.

        Every value is made here, so this is where the parameters are checked.

        Args:
            _unscaled: The unscaled value, which must fit.
        """
        comptime assert Self._IS_TYPE, Self._NOT_A_TYPE
        self._unscaled = _unscaled

    @always_inline
    @implicit
    def __init__(out self, value: IntLiteral):
        """Takes an integer literal: `var x: FixedPointDecimal[12, 2] = 5`.

        A literal that does not fit is a compile-time error.

        Args:
            value: The literal.
        """
        comptime assert Self._IS_TYPE, Self._NOT_A_TYPE
        comptime V = type_of(value)()
        # The literal itself is compared, as a conversion drops high bits.
        comptime assert (
            V > -100000000000000000000000000000000000000
            and V < 100000000000000000000000000000000000000
        ), "the number does not fit in this FixedPointDecimal"
        comptime UNSCALED = Int256(V) * _ten_to(Self.scale)
        comptime assert abs(UNSCALED) < _ten_to(
            Self.precision
        ), "the number does not fit in this FixedPointDecimal"
        self = Self(_unscaled=Int128(UNSCALED))

    @always_inline
    @implicit
    def __init__(out self, value: FloatLiteral):
        """Takes a decimal literal: `var x: FixedPointDecimal[12, 2] = 1.25`.

        Mojo keeps such a literal exactly until it is compiled, so no binary
        fraction is involved. A literal that does not fit, or with more decimal
        places than the type keeps, is a compile-time error.

        Args:
            value: The literal.
        """
        comptime assert Self._IS_TYPE, Self._NOT_A_TYPE
        comptime V = type_of(value)()
        comptime assert (
            V > -100000000000000000000000000000000000000.0
            and V < 100000000000000000000000000000000000000.0
        ), "the number does not fit in this FixedPointDecimal"
        comptime AT_38 = V * 100000000000000000000000000000000000000.0
        comptime WHOLE = type_of(AT_38.__int_literal__())()
        comptime STEP = _ten_to(38 - Self.scale)
        comptime UNSCALED = Int256(WHOLE) // STEP
        comptime assert AT_38 == FloatLiteral(
            WHOLE
        ) and UNSCALED * STEP == Int256(WHOLE), (
            "the number has more decimal places than this FixedPointDecimal"
            " keeps; for a product, use multiply_to() with a value of a type"
            " that keeps them"
        )
        comptime assert abs(UNSCALED) < _ten_to(
            Self.precision
        ), "the number does not fit in this FixedPointDecimal"
        self = Self(_unscaled=Int128(UNSCALED))

    def __init__[
        dtype: DType, //
    ](
        out self, value: Scalar[dtype]
    ) raises BaseError where dtype.is_integral():
        """Takes an integer of any type, such as an `Int`.

        Parameters:
            dtype: The type of the integer.

        Args:
            value: The integer.

        Raises:
            OverflowError: If it does not fit.
        """
        comptime assert Self._IS_TYPE, Self._NOT_A_TYPE
        var wide = value.cast[DType.int256]()
        comptime if not dtype.is_signed():
            # Only a `UInt256` can lose its sign bit.
            if wide < 0:
                raise Self._does_not_fit(
                    "FixedPointDecimal.__init__()", String(value)
                )
        comptime LIMIT = _ten_to(Self.precision - Self.scale)
        if wide >= LIMIT or wide <= -LIMIT:
            raise Self._does_not_fit(
                "FixedPointDecimal.__init__()", String(value)
            )
        self = Self(_unscaled=Int128(wide) * Int128(10) ** Self.scale)

    def __init__(
        out self,
        value: String,
        *,
        separator: String = "",
        decimal_point: String = ".",
    ) raises BaseError:
        """Reads a number: `FixedPointDecimal[12, 2]("123.45")`.

        Args:
            value: The text.
            separator: The character that groups the digits, such as `","`.
                Empty if there is none; `1_000` needs no separator.
            decimal_point: The character before the fraction.

        Raises:
            ValueError: If the text is not a number written that way, or has a
                digit other than 0 beyond the scale.
            OverflowError: If the number does not fit.
        """
        if separator or decimal_point != ".":
            self = Self._read(
                plain_number(value, separator, decimal_point),
                None,
                "FixedPointDecimal.__init__()",
            )
        else:
            self = Self._read(value, None, "FixedPointDecimal.__init__()")

    def __init__(
        out self,
        value: String,
        *,
        separator: String = "",
        decimal_point: String = ".",
        rounding_mode: RoundingMode,
    ) raises BaseError:
        """Reads a number and rounds it to the scale.

        Args:
            value: The text.
            separator: The character that groups the digits, such as `","`.
                Empty if there is none; `1_000` needs no separator.
            decimal_point: The character before the fraction.
            rounding_mode: How to round.

        Raises:
            ValueError: If the text is not a number written that way.
            OverflowError: If the number does not fit.
        """
        if separator or decimal_point != ".":
            self = Self._read(
                plain_number(value, separator, decimal_point),
                rounding_mode,
                "FixedPointDecimal.__init__()",
            )
        else:
            self = Self._read(
                value, rounding_mode, "FixedPointDecimal.__init__()"
            )

    # ===------------------------------------------------------------------=== #
    # Constructing methods that are not dunders
    # ===------------------------------------------------------------------=== #

    @staticmethod
    def from_string(value: StringSpan) raises BaseError -> Self:
        """Reads a number and refuses to round it.

        Args:
            value: The text, such as `"123.45"` or `"1.2345E+2"`.

        Returns:
            The number.

        Raises:
            ValueError: If the text is not a number, or has a digit other than
                0 beyond the scale.
            OverflowError: If the number does not fit.
        """
        return Self._read(value, None, "FixedPointDecimal.from_string()")

    @staticmethod
    def from_string(
        value: StringSpan, *, rounding_mode: RoundingMode
    ) raises BaseError -> Self:
        """Reads a number and rounds it to the scale.

        Args:
            value: The text.
            rounding_mode: How to round.

        Returns:
            The number, rounded once.

        Raises:
            ValueError: If the text is not a number.
            OverflowError: If the number does not fit.
        """
        return Self._read(
            value, rounding_mode, "FixedPointDecimal.from_string()"
        )

    @staticmethod
    def _read(
        value: StringSpan,
        rounding_mode: Optional[RoundingMode],
        function: StaticString,
    ) raises BaseError -> Self:
        """Reads a number, and rounds it if there is a mode."""
        # Most text has only digits, a point and a sign. Anything else, and
        # every error, is left to the parser of all types.
        var plain = fixed_arithmetics.PlainNumber(value)
        if plain.is_plain:
            var magnitude = plain.magnitude
            var places = Self.scale - plain.scale
            var fits = True
            if places >= 0:
                fits = magnitude < power_of_10[DType.uint128](
                    Self.precision - places
                )
                if fits:
                    magnitude *= power_of_10[DType.uint128](places)
            elif rounding_mode:
                magnitude = UInt128(
                    fixed_arithmetics.drop_digits(
                        UInt256(magnitude),
                        -places,
                        plain.sign,
                        rounding_mode.value(),
                    )
                )
            else:
                var step = power_of_10[DType.uint128](-places)
                var kept = magnitude // step
                fits = kept * step == magnitude
                magnitude = kept
            if fits and magnitude < UInt128(Self._LIMIT):
                return Self._from_magnitude(magnitude, plain.sign)

        var digits, from_scale, sign = parse_numeric_string(value)
        return Self._from_magnitude(
            fixed_arithmetics.magnitude_of_digits(
                digits,
                from_scale,
                Self.precision,
                Self.scale,
                sign,
                rounding_mode,
                value,
                function,
            ),
            sign,
        )

    @staticmethod
    def from_unscaled[
        dtype: DType, //
    ](value: Scalar[dtype]) raises BaseError -> Self where dtype.is_integral():
        """Takes the integer that stands for the number, as Arrow, Parquet and
        databases store it.

        `FixedPointDecimal[12, 2].from_unscaled(12345)` is `123.45`.

        Parameters:
            dtype: The type of the integer.

        Args:
            value: The number times `10^scale`.

        Returns:
            The number.

        Raises:
            OverflowError: If it has more digits than the precision.
        """
        comptime assert Self._IS_TYPE, Self._NOT_A_TYPE
        var wide = value.cast[DType.int256]()
        comptime if not dtype.is_signed():
            if wide < 0:
                raise Self._unscaled_does_not_fit(String(value))
        if wide >= Int256(Self._LIMIT) or wide <= -Int256(Self._LIMIT):
            raise Self._unscaled_does_not_fit(String(value))
        return Self(_unscaled=Int128(wide))

    @always_inline
    @staticmethod
    def from_unscaled(value: IntLiteral) -> Self:
        """Takes a literal for the integer that stands for the number.

        A literal that does not fit is a compile-time error.

        Args:
            value: The number times `10^scale`.

        Returns:
            The number.
        """
        comptime assert Self._IS_TYPE, Self._NOT_A_TYPE
        comptime V = type_of(value)()
        comptime assert (
            V > -100000000000000000000000000000000000000
            and V < 100000000000000000000000000000000000000
        ), "the unscaled value does not fit in this FixedPointDecimal"
        comptime assert abs(Int256(V)) < _ten_to(
            Self.precision
        ), "the unscaled value does not fit in this FixedPointDecimal"
        return Self(_unscaled=Int128(Int256(V)))

    @staticmethod
    def from_fixed[
        from_precision: Int, from_scale: Int, //
    ](
        value: FixedPointDecimal[from_precision, from_scale]
    ) raises BaseError -> Self:
        """Converts from another `FixedPointDecimal` and refuses to round.

        It does what `rescale()` does, with the target named by its type:
        `Price.from_fixed(x)`.

        Parameters:
            from_precision: The precision of the other type.
            from_scale: The scale of the other type.

        Args:
            value: The number.

        Returns:
            The same number as this type.

        Raises:
            ValueError: If a digit other than 0 would be lost.
            OverflowError: If the number does not fit.
        """
        return value._rescale[Self.precision, Self.scale](
            "FixedPointDecimal.from_fixed()"
        )

    @staticmethod
    def from_fixed[
        from_precision: Int, from_scale: Int, //
    ](
        value: FixedPointDecimal[from_precision, from_scale],
        *,
        rounding_mode: RoundingMode,
    ) raises BaseError -> Self:
        """Converts from another `FixedPointDecimal` and rounds to the scale.

        Parameters:
            from_precision: The precision of the other type.
            from_scale: The scale of the other type.

        Args:
            value: The number.
            rounding_mode: How to round.

        Returns:
            The number, rounded once.

        Raises:
            OverflowError: If the number does not fit.
        """
        return value._rescale[Self.precision, Self.scale](
            rounding_mode, "FixedPointDecimal.from_fixed()"
        )

    @staticmethod
    def from_decimal128(value: Decimal128) raises BaseError -> Self:
        """Converts from a `Decimal128` and refuses to round.

        Args:
            value: The number.

        Returns:
            The same number as this type.

        Raises:
            ValueError: If a digit other than 0 would be lost.
            OverflowError: If the number does not fit.
        """
        var sign = value.is_negative()
        return Self._from_magnitude(
            fixed_arithmetics.change_scale_exactly(
                value.coefficient(),
                value.scale(),
                Self.precision,
                Self.scale,
                sign,
                "FixedPointDecimal.from_decimal128()",
            ),
            sign,
        )

    @staticmethod
    def from_decimal128(
        value: Decimal128, *, rounding_mode: RoundingMode
    ) raises BaseError -> Self:
        """Converts from a `Decimal128` and rounds to the scale.

        Args:
            value: The number.
            rounding_mode: How to round.

        Returns:
            The number, rounded once.

        Raises:
            OverflowError: If the number does not fit.
        """
        var sign = value.is_negative()
        return Self._from_magnitude(
            fixed_arithmetics.change_scale(
                UInt256(value.coefficient()),
                value.scale(),
                Self.precision,
                Self.scale,
                sign,
                rounding_mode,
                "FixedPointDecimal.from_decimal128()",
            ),
            sign,
        )

    @staticmethod
    def from_bigdecimal(value: BigDecimal) raises BaseError -> Self:
        """Converts from a `BigDecimal` and refuses to round.

        Args:
            value: The number.

        Returns:
            The same number as this type.

        Raises:
            ValueError: If a digit other than 0 would be lost.
            OverflowError: If the number does not fit.
        """
        return Self._read(
            String(value), None, "FixedPointDecimal.from_bigdecimal()"
        )

    @staticmethod
    def from_bigdecimal(
        value: BigDecimal, *, rounding_mode: RoundingMode
    ) raises BaseError -> Self:
        """Converts from a `BigDecimal` and rounds to the scale.

        Args:
            value: The number.
            rounding_mode: How to round.

        Returns:
            The number, rounded once.

        Raises:
            OverflowError: If the number does not fit.
        """
        return Self._read(
            String(value),
            rounding_mode,
            "FixedPointDecimal.from_bigdecimal()",
        )

    # ===------------------------------------------------------------------=== #
    # Internal helpers
    # ===------------------------------------------------------------------=== #

    @always_inline
    def _magnitude(self) -> UInt128:
        """The unscaled value without its sign."""
        return UInt128(-self._unscaled) if self._unscaled < 0 else UInt128(
            self._unscaled
        )

    @always_inline
    @staticmethod
    def _from_magnitude(value: UInt128, sign: Bool) -> Self:
        """Puts a magnitude that fits and a sign together."""
        return Self(_unscaled=-Int128(value) if sign else Int128(value))

    @staticmethod
    def _does_not_fit(function: StaticString, value: String = "") -> BaseError:
        """The error for a number that does not fit in this type."""
        return fixed_arithmetics.does_not_fit(
            Self.precision, Self.scale, function, value
        )

    @no_inline
    @staticmethod
    def _unscaled_does_not_fit(value: String) -> BaseError:
        """The error for an unscaled value with too many digits."""
        return OverflowError(
            message=String(
                "The unscaled value ",
                value,
                " does not fit in FixedPointDecimal[",
                Self.precision,
                ", ",
                Self.scale,
                "]. The largest one is ",
                Self._LIMIT - 1,
                ".",
            ),
            function="FixedPointDecimal.from_unscaled()",
        )

    @always_inline
    @staticmethod
    def _sum(
        a: Int128, b: Int128, function: StaticString
    ) raises BaseError -> Self:
        """Adds two unscaled values.

        The bound is checked before the addition, as a sum of two values with
        38 digits can pass the largest `Int128`.
        """
        if (b >= 0 and a >= Self._LIMIT - b) or (
            b < 0 and a <= -Self._LIMIT - b
        ):
            raise Self._does_not_fit(function)
        return Self(_unscaled=a + b)

    @always_inline
    @staticmethod
    def _from_int(value: Int) -> FixedPointDecimal[19, 0]:
        """Any `Int` as a fixed-point number, whose 19 digits always hold it."""
        return {_unscaled = Int128(value)}

    @always_inline
    def _rescale[
        to_precision: Int, to_scale: Int
    ](self, function: StaticString) raises BaseError -> FixedPointDecimal[
        to_precision, to_scale
    ]:
        """The same number as another type, or an error."""
        var sign = self._unscaled < 0
        return FixedPointDecimal[to_precision, to_scale]._from_magnitude(
            fixed_arithmetics.change_scale_exactly(
                self._magnitude(),
                Self.scale,
                to_precision,
                to_scale,
                sign,
                function,
            ),
            sign,
        )

    @always_inline
    def _rescale[
        to_precision: Int, to_scale: Int
    ](
        self, rounding_mode: RoundingMode, function: StaticString
    ) raises BaseError -> FixedPointDecimal[to_precision, to_scale]:
        """The number as another type, rounded once."""
        var sign = self._unscaled < 0
        return FixedPointDecimal[to_precision, to_scale]._from_magnitude(
            fixed_arithmetics.change_scale(
                UInt256(self._magnitude()),
                Self.scale,
                to_precision,
                to_scale,
                sign,
                rounding_mode,
                function,
            ),
            sign,
        )

    @always_inline
    def _multiply[
        other_precision: Int,
        other_scale: Int,
        //,
        to_precision: Int,
        to_scale: Int,
    ](
        self,
        other: FixedPointDecimal[other_precision, other_scale],
        rounding_mode: RoundingMode,
        function: StaticString,
    ) raises BaseError -> FixedPointDecimal[to_precision, to_scale]:
        """The product, rounded once. Every rounded product is made here."""
        var sign = (self._unscaled < 0) != (other._unscaled < 0)
        return FixedPointDecimal[to_precision, to_scale]._from_magnitude(
            fixed_arithmetics.change_scale(
                fixed_arithmetics.multiply(
                    self._magnitude(), other._magnitude()
                ),
                Self.scale + other_scale,
                to_precision,
                to_scale,
                sign,
                rounding_mode,
                function,
            ),
            sign,
        )

    @always_inline
    def _divide[
        other_precision: Int,
        other_scale: Int,
        //,
        to_precision: Int,
        to_scale: Int,
    ](
        self,
        other: FixedPointDecimal[other_precision, other_scale],
        rounding_mode: RoundingMode,
        function: StaticString,
    ) raises BaseError -> FixedPointDecimal[to_precision, to_scale]:
        """The quotient, rounded once. Every rounded quotient is made here."""
        var sign = (self._unscaled < 0) != (other._unscaled < 0)
        return FixedPointDecimal[to_precision, to_scale]._from_magnitude(
            fixed_arithmetics.divide(
                self._magnitude(),
                other._magnitude(),
                to_scale + other_scale - Self.scale,
                to_precision,
                to_scale,
                sign,
                rounding_mode,
                function,
            ),
            sign,
        )

    # ===------------------------------------------------------------------=== #
    # Conversion to other types, and text
    # ===------------------------------------------------------------------=== #

    @always_inline
    def unscaled(self) -> Self.Storage:
        """Returns the integer that stands for the number.

        Returns:
            The number times `10^scale`: 12345 for `123.45` with a scale of 2.
        """
        return self._unscaled

    def is_valid(self) -> Bool:
        """Whether the stored integer fits the precision.

        It always does, unless the value was read from memory that another
        program has filled. Check such a value before any arithmetic, which
        would give a wrong number that can look valid.

        Returns:
            True if the value has at most `precision` digits.
        """
        return -Self._LIMIT < self._unscaled < Self._LIMIT

    def to_decimal128(self) raises BaseError -> Decimal128:
        """Converts to a `Decimal128`, which keeps the decimal places.

        Zeros at the end are left out if the number does not fit otherwise.

        Returns:
            The same number as a `Decimal128`.

        Raises:
            OverflowError: If the number is too large.
            ValueError: If it has more digits than a `Decimal128`.
        """
        var value = self._magnitude()
        var places = Self.scale
        while (
            places > Decimal128.MAX_SCALE or value > Decimal128.MAX_AS_UINT128
        ) and places > 0:
            if value % 10 != 0:
                if (
                    value // power_of_10[DType.uint128](places)
                    > Decimal128.MAX_AS_UINT128
                ):
                    break
                raise ValueError(
                    message=String(
                        self,
                        (
                            " has more digits than a Decimal128 keeps. Convert"
                            " it to a BigDecimal, or rescale it first."
                        ),
                    ),
                    function="FixedPointDecimal.to_decimal128()",
                )
            value //= 10
            places -= 1
        if value > Decimal128.MAX_AS_UINT128:
            raise OverflowError(
                message=String(self, " is too large for a Decimal128."),
                function="FixedPointDecimal.to_decimal128()",
            )
        return Decimal128.from_uint128(
            value, UInt32(places), self._unscaled < 0
        )

    def to_bigdecimal(self) -> BigDecimal:
        """Converts to a `BigDecimal`, which keeps the decimal places.

        Returns:
            The same number as a `BigDecimal`.
        """
        return BigDecimal(
            BigUInt.from_unsigned_integral_scalar(self._magnitude()),
            Self.scale,
            self._unscaled < 0,
        )

    def __int__(self) raises -> Int:
        """Returns the whole part; the decimal places are cut off.

        Returns:
            The number without its decimal places.

        Raises:
            OverflowError: If it does not fit in an `Int`.
        """
        var whole = self._magnitude() // power_of_10[DType.uint128](Self.scale)
        var is_negative = self._unscaled < 0
        if whole > UInt128(Int.max) + UInt128(is_negative):
            raise OverflowError(
                message=String(self, " does not fit in an Int."),
                function="FixedPointDecimal.__int__()",
            )
        return Int(-Int128(whole) if is_negative else Int128(whole))

    def __float__(self) -> Float64:
        """Returns the nearest `Float64`.

        Returns:
            The number as a binary fraction, which is rarely exact.
        """
        comptime if Self.scale <= 22:
            # Both are exact in a `Float64`, so the division rounds once.
            if self._magnitude() <= UInt128(1 << 53):
                comptime UNIT = (Int128(10) ** Self.scale).cast[DType.float64]()
                return self._unscaled.cast[DType.float64]() / UNIT
        try:
            return atof(String(self))
        except:
            abort("FixedPointDecimal.__float__(): the text is a number")

    def write_to[W: Writer](self, mut writer: W):
        """Writes the number with all its decimal places, never an exponent.

        Parameters:
            W: The type of the writer.

        Args:
            writer: The writer to write to.
        """
        fixed_arithmetics.write_number(
            writer, self._magnitude(), Self.scale, self._unscaled < 0
        )

    def write_repr_to[W: Writer](self, mut writer: W):
        """Writes the number and its type: `FixedPointDecimal[12, 2]("5.00")`.

        Parameters:
            W: The type of the writer.

        Args:
            writer: The writer to write to.
        """
        writer.write(
            "FixedPointDecimal[",
            Self.precision,
            ", ",
            Self.scale,
            ']("',
            self,
            '")',
        )

    def to_string(
        self, *, separator: String = "", decimal_point: String = "."
    ) -> String:
        """Returns the number as text, with groups of digits if wanted.

        Args:
            separator: What to put between groups of three digits. A comma or a
                point only groups the digits before the decimal point.
            decimal_point: What to put before the decimal places.

        Returns:
            The text. `separator="."` with `decimal_point=","` gives
            `1.234,56`, which the constructor reads with the same arguments.
        """
        return group_digits(String(self), separator, decimal_point)

    # ===------------------------------------------------------------------=== #
    # Properties
    # ===------------------------------------------------------------------=== #

    @always_inline
    def __bool__(self) -> Bool:
        """Whether the number is not zero.

        Returns:
            False for zero.
        """
        return self._unscaled != 0

    @always_inline
    def is_zero(self) -> Bool:
        """Whether the number is zero.

        Returns:
            True for zero.
        """
        return self._unscaled == 0

    @always_inline
    def is_negative(self) -> Bool:
        """Whether the number is below zero.

        Returns:
            True for a negative number. Zero has no sign.
        """
        return self._unscaled < 0

    @always_inline
    def is_positive(self) -> Bool:
        """Whether the number is above zero.

        Returns:
            True for a positive number.
        """
        return self._unscaled > 0

    @always_inline
    def sign(self) -> Int:
        """Returns the sign of the number.

        Returns:
            -1, 0 or 1.
        """
        return Int(self._unscaled > 0) - Int(self._unscaled < 0)

    # ===------------------------------------------------------------------=== #
    # Comparison
    # ===------------------------------------------------------------------=== #

    @always_inline
    def __eq__(self, other: Self) -> Bool:
        """Whether two numbers are equal.

        Args:
            other: The other number, of the same type.

        Returns:
            True if they are equal.
        """
        return self._unscaled == other._unscaled

    @always_inline
    def __ne__(self, other: Self) -> Bool:
        """Whether two numbers differ.

        Args:
            other: The other number, of the same type.

        Returns:
            True if they differ.
        """
        return self._unscaled != other._unscaled

    @always_inline
    def __lt__(self, other: Self) -> Bool:
        """Whether this number is smaller.

        Args:
            other: The other number, of the same type.

        Returns:
            True if `self` is below `other`.
        """
        return self._unscaled < other._unscaled

    @always_inline
    def __le__(self, other: Self) -> Bool:
        """Whether this number is smaller or equal.

        Args:
            other: The other number, of the same type.

        Returns:
            True if `self` is not above `other`.
        """
        return self._unscaled <= other._unscaled

    @always_inline
    def __gt__(self, other: Self) -> Bool:
        """Whether this number is larger.

        Args:
            other: The other number, of the same type.

        Returns:
            True if `self` is above `other`.
        """
        return self._unscaled > other._unscaled

    @always_inline
    def __ge__(self, other: Self) -> Bool:
        """Whether this number is larger or equal.

        Args:
            other: The other number, of the same type.

        Returns:
            True if `self` is not below `other`.
        """
        return self._unscaled >= other._unscaled

    def __hash__[H: Hasher](self, mut hasher: H):
        """Hashes the number.

        Parameters:
            H: The type of the hasher.

        Args:
            hasher: The hasher to update.
        """
        self._unscaled.__hash__(hasher)

    # ===------------------------------------------------------------------=== #
    # Unary operators
    # ===------------------------------------------------------------------=== #

    @always_inline
    def __neg__(self) -> Self:
        """Returns the negative.

        Returns:
            The number with the other sign, which always fits.
        """
        return Self(_unscaled=-self._unscaled)

    @always_inline
    def __pos__(self) -> Self:
        """Returns the number itself.

        Returns:
            The same number.
        """
        return self

    @always_inline
    def __abs__(self) -> Self:
        """Returns the number without its sign.

        Returns:
            The absolute value, which always fits.
        """
        return Self(
            _unscaled=-self._unscaled if self._unscaled < 0 else self._unscaled
        )

    # ===------------------------------------------------------------------=== #
    # Operators for two values of this type
    # ===------------------------------------------------------------------=== #

    @always_inline
    def __add__(self, other: Self) raises BaseError -> Self:
        """Adds two numbers of this type, exactly.

        Args:
            other: The other number.

        Returns:
            The sum.

        Raises:
            OverflowError: If the sum does not fit.
        """
        return Self._sum(
            self._unscaled, other._unscaled, "FixedPointDecimal.__add__()"
        )

    @always_inline
    def __sub__(self, other: Self) raises BaseError -> Self:
        """Subtracts a number of this type, exactly.

        Args:
            other: The number to subtract.

        Returns:
            The difference.

        Raises:
            OverflowError: If the difference does not fit.
        """
        return Self._sum(
            self._unscaled, -other._unscaled, "FixedPointDecimal.__sub__()"
        )

    @always_inline
    def __mul__(self, other: Self) raises BaseError -> Self:
        """Multiplies two numbers of this type and rounds half to even.

        With a scale of 2, `0.05 * 0.05` is `0.00`, and `1.50 * 0.19` is `0.28`
        although `.half_up` gives `0.29`. For a tax or a rate, use
        `multiply_to()`, which takes a rate with more decimal places and the
        rounding mode, or `multiply_exact()`.

        Args:
            other: The other number.

        Returns:
            The product, rounded once to the scale.

        Raises:
            OverflowError: If the product does not fit.
        """
        return self._multiply[Self.precision, Self.scale](
            other, .half_even, "FixedPointDecimal.__mul__()"
        )

    @always_inline
    def __truediv__(self, other: Self) raises BaseError -> Self:
        """Divides by a number of this type and rounds half to even.

        Args:
            other: The divisor.

        Returns:
            The quotient, rounded once to the scale.

        Raises:
            ZeroDivisionError: If the divisor is zero.
            OverflowError: If the quotient does not fit.
        """
        return self._divide[Self.precision, Self.scale](
            other, .half_even, "FixedPointDecimal.__truediv__()"
        )

    def __floordiv__(self, other: Self) raises BaseError -> Self:
        """Returns the whole part of the quotient, cut off toward zero, as the
        other decimals do.

        Args:
            other: The divisor.

        Returns:
            The quotient without its decimal places.

        Raises:
            ZeroDivisionError: If the divisor is zero.
            OverflowError: If the quotient does not fit.
        """
        if other._unscaled == 0:
            raise fixed_arithmetics.divides_by_zero(
                "FixedPointDecimal.__floordiv__()"
            )
        return Self._from_magnitude(
            fixed_arithmetics.raise_scale(
                UInt256(self._magnitude() // other._magnitude()),
                Self.scale,
                Self.precision,
                Self.scale,
                "FixedPointDecimal.__floordiv__()",
            ),
            (self._unscaled < 0) != (other._unscaled < 0),
        )

    def __mod__(self, other: Self) raises BaseError -> Self:
        """Returns what is left of this number after a division without decimal
        places. It has the sign of this number, as with the other decimals.

        Args:
            other: The divisor.

        Returns:
            The remainder, which is exact and always fits.

        Raises:
            ZeroDivisionError: If the divisor is zero.
        """
        if other._unscaled == 0:
            raise fixed_arithmetics.divides_by_zero(
                "FixedPointDecimal.__mod__()"
            )
        return Self._from_magnitude(
            self._magnitude() % other._magnitude(), self._unscaled < 0
        )

    def __divmod__(self, other: Self) raises BaseError -> Tuple[Self, Self]:
        """Returns `(self // other, self % other)`.

        Args:
            other: The divisor.

        Returns:
            The quotient and the remainder.

        Raises:
            ZeroDivisionError: If the divisor is zero.
            OverflowError: If the quotient does not fit.
        """
        return (self // other, self % other)

    @always_inline
    def multiply(
        self, other: Self, rounding_mode: RoundingMode = .half_even
    ) raises BaseError -> Self:
        """Multiplies two numbers of this type and rounds as asked.

        Args:
            other: The other number.
            rounding_mode: How to round, half to even if not given.

        Returns:
            The product, rounded once to the scale.

        Raises:
            OverflowError: If the product does not fit.
        """
        return self._multiply[Self.precision, Self.scale](
            other, rounding_mode, "FixedPointDecimal.multiply()"
        )

    @always_inline
    def true_divide(
        self, other: Self, rounding_mode: RoundingMode = .half_even
    ) raises BaseError -> Self:
        """Divides by a number of this type and rounds as asked.

        Args:
            other: The divisor.
            rounding_mode: How to round, half to even if not given.

        Returns:
            The quotient, rounded once to the scale.

        Raises:
            ZeroDivisionError: If the divisor is zero.
            OverflowError: If the quotient does not fit.
        """
        return self._divide[Self.precision, Self.scale](
            other, rounding_mode, "FixedPointDecimal.true_divide()"
        )

    # ===------------------------------------------------------------------=== #
    # Operators with an integer. A literal needs a form of its own, as it would
    # lose its high bits as an `Int`.
    # ===------------------------------------------------------------------=== #

    @always_inline
    def __mul__(self, other: Int) raises BaseError -> Self:
        """Multiplies by an integer, exactly.

        Args:
            other: The integer.

        Returns:
            The product.

        Raises:
            OverflowError: If the product does not fit.
        """
        return self._multiply[Self.precision, Self.scale](
            Self._from_int(other), .down, "FixedPointDecimal.__mul__()"
        )

    @always_inline
    def __mul__(self, other: IntLiteral) raises BaseError -> Self:
        """Multiplies by an integer literal, exactly.

        Args:
            other: The literal.

        Returns:
            The product.

        Raises:
            OverflowError: If the product does not fit.
        """
        return self * _checked_int(other)

    @always_inline
    def __mul__(self, other: FloatLiteral) raises BaseError -> Self:
        """Multiplies by a decimal literal, which is read as this type.

        Args:
            other: The literal.

        Returns:
            The product, rounded once to the scale, half to even.

        Raises:
            OverflowError: If the product does not fit.
        """
        return self * Self(other)

    @always_inline
    def __truediv__(self, other: Int) raises BaseError -> Self:
        """Divides by an integer and rounds half to even.

        To divide a product, use `true_divide_to()` on the exact product:
        `balance.multiply_exact(rate).true_divide_to[14, 2](365, .half_up)`.
        This operator followed by `rescale()` rounds twice.

        Args:
            other: The integer.

        Returns:
            The quotient, rounded once to the scale.

        Raises:
            ZeroDivisionError: If the integer is zero.
        """
        return self._divide[Self.precision, Self.scale](
            Self._from_int(other),
            .half_even,
            "FixedPointDecimal.__truediv__()",
        )

    @always_inline
    def __truediv__(self, other: IntLiteral) raises BaseError -> Self:
        """Divides by an integer literal and rounds half to even.

        Args:
            other: The literal.

        Returns:
            The quotient, rounded once to the scale.

        Raises:
            ZeroDivisionError: If the literal is zero.
        """
        return self / _checked_int(other)

    @always_inline
    def __truediv__(self, other: FloatLiteral) raises BaseError -> Self:
        """Divides by a decimal literal, which is read as this type.

        Args:
            other: The literal.

        Returns:
            The quotient, rounded once to the scale, half to even.

        Raises:
            ZeroDivisionError: If the literal is zero.
            OverflowError: If the quotient does not fit.
        """
        return self / Self(other)

    # ===------------------------------------------------------------------=== #
    # Reflected operators, for a literal on the left
    # ===------------------------------------------------------------------=== #

    @always_inline
    def __radd__(self, other: Self) raises BaseError -> Self:
        """Adds this number to another: `1 + x`.

        Args:
            other: The number on the left.

        Returns:
            The sum.

        Raises:
            OverflowError: If the sum does not fit.
        """
        return other + self

    @always_inline
    def __rsub__(self, other: Self) raises BaseError -> Self:
        """Subtracts this number from another: `1 - x`.

        Args:
            other: The number on the left.

        Returns:
            The difference.

        Raises:
            OverflowError: If the difference does not fit.
        """
        return other - self

    @always_inline
    def __rmul__(self, other: Int) raises BaseError -> Self:
        """Multiplies by an integer on the left: `n * x`.

        Args:
            other: The integer.

        Returns:
            The product.

        Raises:
            OverflowError: If the product does not fit.
        """
        return self * other

    @always_inline
    def __rmul__(self, other: IntLiteral) raises BaseError -> Self:
        """Multiplies by an integer literal on the left: `2 * x`.

        Args:
            other: The literal.

        Returns:
            The product.

        Raises:
            OverflowError: If the product does not fit.
        """
        return self * _checked_int(other)

    @always_inline
    def __rmul__(self, other: FloatLiteral) raises BaseError -> Self:
        """Multiplies by a decimal literal on the left: `1.5 * x`.

        Args:
            other: The literal.

        Returns:
            The product, rounded once to the scale, half to even.

        Raises:
            OverflowError: If the product does not fit.
        """
        return self * Self(other)

    @always_inline
    def __rtruediv__(self, other: Self) raises BaseError -> Self:
        """Divides another number by this one: `1 / x`.

        Args:
            other: The number on the left.

        Returns:
            The quotient, rounded once to the scale, half to even.

        Raises:
            ZeroDivisionError: If this number is zero.
            OverflowError: If the quotient does not fit.
        """
        return other / self

    def __rfloordiv__(self, other: Self) raises BaseError -> Self:
        """Divides another number by this one without decimal places: `1 // x`.

        Args:
            other: The number on the left.

        Returns:
            The quotient, cut off toward zero.

        Raises:
            ZeroDivisionError: If this number is zero.
            OverflowError: If the quotient does not fit.
        """
        return other // self

    def __rmod__(self, other: Self) raises BaseError -> Self:
        """Returns what is left of another number after a division by this one.

        Args:
            other: The number on the left.

        Returns:
            The remainder, with the sign of `other`.

        Raises:
            ZeroDivisionError: If this number is zero.
        """
        return other % self

    # ===------------------------------------------------------------------=== #
    # In-place operators
    # ===------------------------------------------------------------------=== #

    @always_inline
    def __iadd__(mut self, other: Self) raises BaseError:
        """Adds a number to this one.

        Args:
            other: The number to add.

        Raises:
            OverflowError: If the sum does not fit.
        """
        self = self + other

    @always_inline
    def __isub__(mut self, other: Self) raises BaseError:
        """Subtracts a number from this one.

        Args:
            other: The number to subtract.

        Raises:
            OverflowError: If the difference does not fit.
        """
        self = self - other

    @always_inline
    def __imul__(mut self, other: Self) raises BaseError:
        """Multiplies this number and rounds half to even.

        Args:
            other: The other number.

        Raises:
            OverflowError: If the product does not fit.
        """
        self = self * other

    @always_inline
    def __imul__(mut self, other: Int) raises BaseError:
        """Multiplies this number by an integer, exactly.

        Args:
            other: The integer.

        Raises:
            OverflowError: If the product does not fit.
        """
        self = self * other

    @always_inline
    def __imul__(mut self, other: IntLiteral) raises BaseError:
        """Multiplies this number by an integer literal, exactly.

        Args:
            other: The literal.

        Raises:
            OverflowError: If the product does not fit.
        """
        self = self * _checked_int(other)

    @always_inline
    def __imul__(mut self, other: FloatLiteral) raises BaseError:
        """Multiplies this number by a decimal literal and rounds half to even.

        Args:
            other: The literal.

        Raises:
            OverflowError: If the product does not fit.
        """
        self = self * Self(other)

    @always_inline
    def __itruediv__(mut self, other: Self) raises BaseError:
        """Divides this number and rounds half to even.

        Args:
            other: The divisor.

        Raises:
            ZeroDivisionError: If the divisor is zero.
            OverflowError: If the quotient does not fit.
        """
        self = self / other

    @always_inline
    def __itruediv__(mut self, other: Int) raises BaseError:
        """Divides this number by an integer and rounds half to even.

        Args:
            other: The integer.

        Raises:
            ZeroDivisionError: If the integer is zero.
        """
        self = self / other

    @always_inline
    def __itruediv__(mut self, other: IntLiteral) raises BaseError:
        """Divides this number by an integer literal and rounds half to even.

        Args:
            other: The literal.

        Raises:
            ZeroDivisionError: If the literal is zero.
        """
        self = self / _checked_int(other)

    @always_inline
    def __itruediv__(mut self, other: FloatLiteral) raises BaseError:
        """Divides this number by a decimal literal and rounds half to even.

        Args:
            other: The literal.

        Raises:
            ZeroDivisionError: If the literal is zero.
            OverflowError: If the quotient does not fit.
        """
        self = self / Self(other)

    def __ifloordiv__(mut self, other: Self) raises BaseError:
        """Divides this number without decimal places.

        Args:
            other: The divisor.

        Raises:
            ZeroDivisionError: If the divisor is zero.
            OverflowError: If the quotient does not fit.
        """
        self = self // other

    def __imod__(mut self, other: Self) raises BaseError:
        """Replaces this number by what is left after a division.

        Args:
            other: The divisor.

        Raises:
            ZeroDivisionError: If the divisor is zero.
        """
        self = self % other

    # ===------------------------------------------------------------------=== #
    # Between two types
    # ===------------------------------------------------------------------=== #

    @always_inline
    def rescale[
        to_precision: Int, to_scale: Int
    ](self) raises BaseError -> FixedPointDecimal[to_precision, to_scale]:
        """Converts to another precision and scale, and refuses to round.

        Parameters:
            to_precision: The precision of the result.
            to_scale: The scale of the result.

        Returns:
            The same number as the other type.

        Raises:
            ValueError: If a digit other than 0 would be lost.
            OverflowError: If the number does not fit.
        """
        return self._rescale[to_precision, to_scale](
            "FixedPointDecimal.rescale()"
        )

    @always_inline
    def rescale[
        to_precision: Int, to_scale: Int
    ](self, rounding_mode: RoundingMode) raises BaseError -> FixedPointDecimal[
        to_precision, to_scale
    ]:
        """Converts to another precision and scale, and rounds if needed.

        Parameters:
            to_precision: The precision of the result.
            to_scale: The scale of the result.

        Args:
            rounding_mode: How to round.

        Returns:
            The number as the other type, rounded once.

        Raises:
            OverflowError: If the number does not fit.
        """
        return self._rescale[to_precision, to_scale](
            rounding_mode, "FixedPointDecimal.rescale()"
        )

    @always_inline
    def add_exact[
        other_precision: Int, other_scale: Int, //
    ](
        self, other: FixedPointDecimal[other_precision, other_scale]
    ) -> FixedPointDecimal[
        _larger(Self.precision - Self.scale, other_precision - other_scale)
        + _larger(Self.scale, other_scale)
        + 1,
        _larger(Self.scale, other_scale),
    ]:
        """Adds a number of any fixed-point type, exactly.

        The result has the larger of the two scales, and one digit more before
        the decimal point than the larger of the two numbers, so the sum always
        fits. It does not compile if that takes more than 38 digits.

        Parameters:
            other_precision: The precision of the other number.
            other_scale: The scale of the other number.

        Args:
            other: The other number.

        Returns:
            The sum.
        """
        comptime SCALE = _larger(Self.scale, other_scale)
        comptime PRECISION = _larger(
            Self.precision - Self.scale, other_precision - other_scale
        ) + SCALE + 1
        comptime assert PRECISION <= 38, (
            "the exact sum needs more than 38 digits; use rescale() on the"
            " numbers first"
        )
        return {
            _unscaled = self._unscaled * Int128(10) ** (SCALE - Self.scale)
            + other._unscaled * Int128(10) ** (SCALE - other_scale)
        }

    @always_inline
    def subtract_exact[
        other_precision: Int, other_scale: Int, //
    ](
        self, other: FixedPointDecimal[other_precision, other_scale]
    ) -> FixedPointDecimal[
        _larger(Self.precision - Self.scale, other_precision - other_scale)
        + _larger(Self.scale, other_scale)
        + 1,
        _larger(Self.scale, other_scale),
    ]:
        """Subtracts a number of any fixed-point type, exactly.

        The type of the result is that of `add_exact()`.

        Parameters:
            other_precision: The precision of the other number.
            other_scale: The scale of the other number.

        Args:
            other: The number to subtract.

        Returns:
            The difference.
        """
        return self.add_exact(-other)

    @always_inline
    def multiply_exact[
        other_precision: Int, other_scale: Int, //
    ](
        self, other: FixedPointDecimal[other_precision, other_scale]
    ) -> FixedPointDecimal[
        Self.precision + other_precision, Self.scale + other_scale
    ]:
        """Multiplies by a number of any fixed-point type, exactly.

        The result has the digits and the decimal places of both numbers
        together, so the product always fits. Arrow and Spark give it one digit
        more. It does not compile if that takes more than 38 digits; then use
        `multiply_to()`.

        Parameters:
            other_precision: The precision of the other number.
            other_scale: The scale of the other number.

        Args:
            other: The other number.

        Returns:
            The product.
        """
        comptime assert Self.precision + other_precision <= 38, (
            "the exact product needs more than 38 digits; use multiply_to(),"
            " or rescale() on the numbers first"
        )
        return {_unscaled = self._unscaled * other._unscaled}

    @always_inline
    def multiply_to[
        other_precision: Int,
        other_scale: Int,
        //,
        to_precision: Int,
        to_scale: Int,
    ](
        self,
        other: FixedPointDecimal[other_precision, other_scale],
        rounding_mode: RoundingMode,
    ) raises BaseError -> FixedPointDecimal[to_precision, to_scale]:
        """Multiplies by a number of any fixed-point type and rounds once.

        A tax: `price.multiply_to[12, 2](rate, .half_up)`.

        Parameters:
            other_precision: The precision of the other number.
            other_scale: The scale of the other number.
            to_precision: The precision of the result.
            to_scale: The scale of the result.

        Args:
            other: The other number.
            rounding_mode: How to round the exact product.

        Returns:
            The product as the type that is asked for.

        Raises:
            OverflowError: If the product does not fit.
        """
        return self._multiply[to_precision, to_scale](
            other, rounding_mode, "FixedPointDecimal.multiply_to()"
        )

    @always_inline
    def multiply_to[
        to_precision: Int, to_scale: Int
    ](
        self, other: Int, rounding_mode: RoundingMode
    ) raises BaseError -> FixedPointDecimal[to_precision, to_scale]:
        """Multiplies by an integer and rounds once.

        Parameters:
            to_precision: The precision of the result.
            to_scale: The scale of the result.

        Args:
            other: The integer.
            rounding_mode: How to round the exact product.

        Returns:
            The product as the type that is asked for.

        Raises:
            OverflowError: If the product does not fit.
        """
        return self._multiply[to_precision, to_scale](
            Self._from_int(other),
            rounding_mode,
            "FixedPointDecimal.multiply_to()",
        )

    @always_inline
    def multiply_to[
        to_precision: Int, to_scale: Int
    ](
        self, other: IntLiteral, rounding_mode: RoundingMode
    ) raises BaseError -> FixedPointDecimal[to_precision, to_scale]:
        """Multiplies by an integer literal and rounds once.

        Parameters:
            to_precision: The precision of the result.
            to_scale: The scale of the result.

        Args:
            other: The literal.
            rounding_mode: How to round the exact product.

        Returns:
            The product as the type that is asked for.

        Raises:
            OverflowError: If the product does not fit.
        """
        return self.multiply_to[to_precision, to_scale](
            _checked_int(other), rounding_mode
        )

    @always_inline
    def multiply_to[
        to_precision: Int, to_scale: Int
    ](
        self, other: FloatLiteral, rounding_mode: RoundingMode
    ) raises BaseError -> FixedPointDecimal[to_precision, to_scale]:
        """Does not compile: a decimal literal has no precision or scale here.

        Write `var rate: FixedPointDecimal[5, 4] = 0.0825` and use `rate`.

        Parameters:
            to_precision: The precision of the result.
            to_scale: The scale of the result.

        Args:
            other: The literal.
            rounding_mode: How to round.

        Returns:
            Nothing, as it does not compile.

        Raises:
            BaseError: Never.
        """
        comptime assert False, (
            "give the decimal literal a type first, for example"
            " `var rate: FixedPointDecimal[5, 4] = 0.0825`"
        )

    @always_inline
    def true_divide_to[
        other_precision: Int,
        other_scale: Int,
        //,
        to_precision: Int,
        to_scale: Int,
    ](
        self,
        other: FixedPointDecimal[other_precision, other_scale],
        rounding_mode: RoundingMode,
    ) raises BaseError -> FixedPointDecimal[to_precision, to_scale]:
        """Divides by a number of any fixed-point type and rounds once.

        Parameters:
            other_precision: The precision of the divisor.
            other_scale: The scale of the divisor.
            to_precision: The precision of the result.
            to_scale: The scale of the result.

        Args:
            other: The divisor.
            rounding_mode: How to round the exact quotient.

        Returns:
            The quotient as the type that is asked for.

        Raises:
            ZeroDivisionError: If the divisor is zero.
            OverflowError: If the quotient does not fit.
        """
        return self._divide[to_precision, to_scale](
            other, rounding_mode, "FixedPointDecimal.true_divide_to()"
        )

    @always_inline
    def true_divide_to[
        to_precision: Int, to_scale: Int
    ](
        self, other: Int, rounding_mode: RoundingMode
    ) raises BaseError -> FixedPointDecimal[to_precision, to_scale]:
        """Divides by an integer and rounds once.

        The interest of a day, rounded once:
        `balance.multiply_exact(rate).true_divide_to[14, 2](365, .half_up)`.

        Parameters:
            to_precision: The precision of the result.
            to_scale: The scale of the result.

        Args:
            other: The integer.
            rounding_mode: How to round the exact quotient.

        Returns:
            The quotient as the type that is asked for.

        Raises:
            ZeroDivisionError: If the integer is zero.
            OverflowError: If the quotient does not fit.
        """
        return self._divide[to_precision, to_scale](
            Self._from_int(other),
            rounding_mode,
            "FixedPointDecimal.true_divide_to()",
        )

    @always_inline
    def true_divide_to[
        to_precision: Int, to_scale: Int
    ](
        self, other: IntLiteral, rounding_mode: RoundingMode
    ) raises BaseError -> FixedPointDecimal[to_precision, to_scale]:
        """Divides by an integer literal and rounds once.

        Parameters:
            to_precision: The precision of the result.
            to_scale: The scale of the result.

        Args:
            other: The literal.
            rounding_mode: How to round the exact quotient.

        Returns:
            The quotient as the type that is asked for.

        Raises:
            ZeroDivisionError: If the literal is zero.
            OverflowError: If the quotient does not fit.
        """
        return self.true_divide_to[to_precision, to_scale](
            _checked_int(other), rounding_mode
        )

    @always_inline
    def true_divide_to[
        to_precision: Int, to_scale: Int
    ](
        self, other: FloatLiteral, rounding_mode: RoundingMode
    ) raises BaseError -> FixedPointDecimal[to_precision, to_scale]:
        """Does not compile: a decimal literal has no precision or scale here.

        Write `var rate: FixedPointDecimal[5, 4] = 0.0825` and use `rate`.

        Parameters:
            to_precision: The precision of the result.
            to_scale: The scale of the result.

        Args:
            other: The literal.
            rounding_mode: How to round.

        Returns:
            Nothing, as it does not compile.

        Raises:
            BaseError: Never.
        """
        comptime assert False, (
            "give the decimal literal a type first, for example"
            " `var rate: FixedPointDecimal[5, 4] = 0.0825`"
        )

    # ===------------------------------------------------------------------=== #
    # Rounding within the type
    # ===------------------------------------------------------------------=== #

    def round(
        self, ndigits: Int, rounding_mode: RoundingMode = .half_even
    ) raises BaseError -> Self:
        """Rounds to fewer decimal places and keeps the type.

        `FixedPointDecimal[12, 2]("1.25").round(1)` is `1.20`. With `.floor`
        and 0 places it is the floor. The built-in `round()` does not take this
        type, as it cannot raise if the result does not fit.

        Args:
            ndigits: How many decimal places to keep. -2 rounds to hundreds.
            rounding_mode: How to round.

        Returns:
            The rounded number, with zeros in the other places.

        Raises:
            OverflowError: If the result does not fit, such as 9.99 with a
                precision of 3, rounded to one place.
        """
        if ndigits >= Self.scale:
            return self
        # Beyond the precision, more places make no difference.
        var count = Self.scale - max(ndigits, -Self.precision - 1)
        var sign = self._unscaled < 0
        var kept = fixed_arithmetics.drop_digits(
            UInt256(self._magnitude()), count, sign, rounding_mode
        )
        if kept == 0:
            return Self.zero()
        if count >= Self.precision:
            raise Self._does_not_fit("FixedPointDecimal.round()")
        return Self._from_magnitude(
            fixed_arithmetics.raise_scale(
                kept,
                count,
                Self.precision,
                Self.scale,
                "FixedPointDecimal.round()",
            ),
            sign,
        )
