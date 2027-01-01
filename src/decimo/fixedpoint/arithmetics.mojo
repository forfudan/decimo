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
"""
The digit work of `FixedPointDecimal`, on unsigned magnitudes.

A fixed-point value is an integer, the unscaled value, and a scale known at
compile time. The functions here take the magnitudes of such integers and the
scales as plain arguments, and return the magnitude of the result. The methods
of the type add the sign.

Every function with a `precision` raises an `OverflowError` if its result has
more digits than that. A magnitude of an argument is below `10^38`, or below
`2^64` if it comes from an `Int`, so that a product is below `10^76` and fits
in 256 bits.
"""

from decimo.decimal128.utility import (
    power_of_10,
    round_coefficient,
    udiv_u256_by_u128,
)
from decimo.errors import (
    BaseError,
    OverflowError,
    ValueError,
    ZeroDivisionError,
)
from decimo.rounding_mode import RoundingMode
from decimo.str import shortened


# ===----------------------------------------------------------------------=== #
# Errors. They are built out of line, as the operators are inlined.
# ===----------------------------------------------------------------------=== #


@no_inline
def does_not_fit(
    precision: Int, scale: Int, function: StaticString, value: String = ""
) -> BaseError:
    """The error for a number with too many digits.

    Args:
        precision: The precision of the type that cannot hold it.
        scale: The scale of that type.
        function: The function that raises.
        value: The number as text, if it is at hand.

    Returns:
        The error.
    """
    return OverflowError(
        message=String(
            shortened(value) if value else "The result",
            " does not fit in FixedPointDecimal[",
            precision,
            ", ",
            scale,
            "]. Its largest value is ",
            text_of(power_of_10[DType.uint128](precision) - 1, scale, False),
            ".",
        ),
        function=String(function),
    )


@no_inline
def loses_digits(
    value: String, precision: Int, scale: Int, function: StaticString
) -> BaseError:
    """The error for a conversion that would have to round.

    Args:
        value: The value, as text.
        precision: The precision of the type it does not fit in.
        scale: The scale of that type.
        function: The function that raises.

    Returns:
        The error.
    """
    return ValueError(
        message=String(
            shortened(value),
            " has more decimal places than FixedPointDecimal[",
            precision,
            ", ",
            scale,
            "] keeps, which is ",
            scale,
            ". Name a rounding mode, such as `.half_even`, to round it.",
        ),
        function=String(function),
    )


@no_inline
def divides_by_zero(function: StaticString) -> BaseError:
    """The error for a divisor of zero.

    Args:
        function: The function that raises.

    Returns:
        The error.
    """
    return ZeroDivisionError(
        message="Division by zero.", function=String(function)
    )


# ===----------------------------------------------------------------------=== #
# Rounding
# ===----------------------------------------------------------------------=== #


@always_inline
def rounds_up[
    dtype: DType, //
](
    remainder: Scalar[dtype],
    divisor: Scalar[dtype],
    quotient_is_odd: Bool,
    sign: Bool,
    rounding_mode: RoundingMode,
) -> Bool:
    """Whether a truncated quotient has to be raised by one.

    Parameters:
        dtype: The unsigned type of the two numbers.

    Args:
        remainder: The remainder of the division, below `divisor`.
        divisor: The divisor.
        quotient_is_odd: Whether the truncated quotient is odd.
        sign: Whether the result is negative.
        rounding_mode: How to round.

    Returns:
        True if the magnitude has to be one larger.

    Notes:
        The remainder is compared with what is missing to the next multiple,
        as twice the remainder may not fit.
    """
    if remainder == 0:
        return False
    match rounding_mode:
        case .down:
            return False
        case .up:
            return True
        case .ceiling:
            return not sign
        case .floor:
            return sign
        case .half_up:
            return remainder >= divisor - remainder
        case .half_down:
            return remainder > divisor - remainder
        case .half_even:
            var missing = divisor - remainder
            return remainder > missing or (
                remainder == missing and quotient_is_odd
            )


@always_inline
def drop_digits(
    value: UInt256, count: Int, sign: Bool, rounding_mode: RoundingMode
) -> UInt256:
    """Removes the last decimal digits of a magnitude and rounds once.

    Args:
        value: The magnitude.
        count: How many digits to remove, 0 to 77.
        sign: Whether the number is negative.
        rounding_mode: How to round.

    Returns:
        The magnitude without them.

    Notes:
        With at most 38 digits to remove, a value that fits in 128 bits is
        divided in 128 bits, which is about twice as fast. `10^39` does not
        fit in 128 bits.
    """
    if count <= 38 and value >> 128 == 0:
        return UInt256(
            round_coefficient(UInt128(value), count, sign, rounding_mode)
        )
    return round_coefficient(value, count, sign, rounding_mode)


# ===----------------------------------------------------------------------=== #
# Conversion to another scale
# ===----------------------------------------------------------------------=== #


@always_inline
def raise_scale(
    value: UInt256,
    places: Int,
    precision: Int,
    scale: Int,
    function: StaticString,
) raises BaseError -> UInt128:
    """Appends zeros to a magnitude.

    Args:
        value: The magnitude.
        places: How many zeros to append, 0 to `precision`.
        precision: The digits that the result may have.
        scale: The scale of the result, for the error.
        function: The function that raises.

    Returns:
        The magnitude times `10^places`.

    Raises:
        OverflowError: If the result has more than `precision` digits.
    """
    if value >= power_of_10[DType.uint256](precision - places):
        raise does_not_fit(precision, scale, function)
    return UInt128(value) * power_of_10[DType.uint128](places)


@always_inline
def change_scale(
    value: UInt256,
    from_scale: Int,
    precision: Int,
    scale: Int,
    sign: Bool,
    rounding_mode: RoundingMode,
    function: StaticString,
) raises BaseError -> UInt128:
    """Brings a magnitude to another scale and rounds once.

    Args:
        value: The magnitude.
        from_scale: Its scale, at most 76 above `scale`.
        precision: The digits that the result may have.
        scale: The scale of the result.
        sign: Whether the number is negative.
        rounding_mode: How to round.
        function: The function that raises.

    Returns:
        The magnitude at the new scale.

    Raises:
        OverflowError: If the result has more than `precision` digits.
    """
    if scale >= from_scale:
        return raise_scale(
            value, scale - from_scale, precision, scale, function
        )
    var result = drop_digits(value, from_scale - scale, sign, rounding_mode)
    if result >= power_of_10[DType.uint256](precision):
        raise does_not_fit(precision, scale, function)
    return UInt128(result)


@always_inline
def change_scale_exactly(
    value: UInt128,
    from_scale: Int,
    precision: Int,
    scale: Int,
    sign: Bool,
    function: StaticString,
) raises BaseError -> UInt128:
    """Brings a magnitude to another scale and refuses to round.

    Args:
        value: The magnitude.
        from_scale: Its scale, at most 38 above `scale`.
        precision: The digits that the result may have.
        scale: The scale of the result.
        sign: Whether the number is negative, for the error.
        function: The function that raises.

    Returns:
        The magnitude at the new scale.

    Raises:
        OverflowError: If the result has more than `precision` digits.
        ValueError: If a digit other than 0 would be lost.
    """
    if scale >= from_scale:
        var places = scale - from_scale
        if value >= power_of_10[DType.uint128](precision - places):
            raise does_not_fit(
                precision, scale, function, text_of(value, from_scale, sign)
            )
        return value * power_of_10[DType.uint128](places)
    var step = power_of_10[DType.uint128](from_scale - scale)
    var result = value // step
    # A number that is too large is an overflow, whatever its decimal places.
    if result >= power_of_10[DType.uint128](precision):
        raise does_not_fit(
            precision, scale, function, text_of(value, from_scale, sign)
        )
    if result * step != value:
        raise loses_digits(
            text_of(value, from_scale, sign), precision, scale, function
        )
    return result


# ===----------------------------------------------------------------------=== #
# Multiplication and division
# ===----------------------------------------------------------------------=== #


@always_inline
def multiply(a: UInt128, b: UInt128) -> UInt256:
    """The exact product of two magnitudes.

    Args:
        a: The first magnitude.
        b: The second magnitude.

    Returns:
        The product.
    """
    if (a | b) >> 64 == 0:
        return UInt256(a * b)
    return UInt256(a) * UInt256(b)


@always_inline
def divide(
    a: UInt128,
    b: UInt128,
    shift: Int,
    precision: Int,
    scale: Int,
    sign: Bool,
    rounding_mode: RoundingMode,
    function: StaticString,
) raises BaseError -> UInt128:
    """The quotient `a * 10^shift / b`, rounded once.

    Args:
        a: The magnitude of the dividend, below `10^38`.
        b: The magnitude of the divisor, below `10^38`.
        shift: The power of ten, -38 to 76. It is the scale of the result,
            plus that of the divisor, minus that of the dividend.
        precision: The digits that the result may have.
        scale: The scale of the result, for the error.
        sign: Whether the quotient is negative.
        rounding_mode: How to round.
        function: The function that raises.

    Returns:
        The magnitude of the quotient.

    Raises:
        ZeroDivisionError: If `b` is zero.
        OverflowError: If the result has more than `precision` digits.

    Notes:
        With a shift above 38 the dividend may pass 256 bits. It does so only
        if the quotient is too large as well: a quotient of at most
        `10^precision` means that `a * 10^shift` is at most
        `10^precision * b`, which is below `10^76`.
    """
    if b == 0:
        raise divides_by_zero(function)

    var quotient: UInt256
    var is_up: Bool
    if shift >= 0:
        if shift > 38:
            var largest = (
                power_of_10[DType.uint256](precision) * UInt256(b)
            ) // power_of_10[DType.uint256](shift)
            if UInt256(a) > largest:
                raise does_not_fit(precision, scale, function)
        var dividend = UInt256(a) * power_of_10[DType.uint256](shift)
        if dividend >> 128 == 0:
            var narrow = UInt128(dividend)
            var truncated = narrow // b
            quotient = UInt256(truncated)
            is_up = rounds_up(
                narrow - truncated * b,
                b,
                truncated & 1 == 1,
                sign,
                rounding_mode,
            )
        else:
            var parts = udiv_u256_by_u128(dividend, b)
            quotient = parts[0]
            is_up = rounds_up(
                parts[1], b, quotient & 1 == 1, sign, rounding_mode
            )
    else:
        var divisor = UInt256(b) * power_of_10[DType.uint256](-shift)
        if divisor >> 128 == 0:
            var narrow = UInt128(divisor)
            var truncated = a // narrow
            quotient = UInt256(truncated)
            is_up = rounds_up(
                a - truncated * narrow,
                narrow,
                truncated & 1 == 1,
                sign,
                rounding_mode,
            )
        else:
            # The divisor is above any dividend.
            quotient = 0
            is_up = rounds_up(UInt256(a), divisor, False, sign, rounding_mode)

    if is_up:
        quotient += 1
    if quotient >= power_of_10[DType.uint256](precision):
        raise does_not_fit(precision, scale, function)
    return UInt128(quotient)


# ===----------------------------------------------------------------------=== #
# Text
# ===----------------------------------------------------------------------=== #


def text_of(value: UInt128, scale: Int, sign: Bool) -> String:
    """Returns a magnitude as text, with all its decimal places.

    Args:
        value: The magnitude.
        scale: How many of its digits are decimal places.
        sign: Whether the number is negative.

    Returns:
        The text, such as `-5.00`.
    """
    var result = String()
    write_number(result, value, scale, sign)
    return result^


def write_number[
    W: Writer
](mut writer: W, value: UInt128, scale: Int, sign: Bool):
    """Writes a magnitude with all its decimal places, never an exponent.

    Parameters:
        W: The type of the writer.

    Args:
        writer: The writer to write to.
        value: The magnitude, of at most 39 digits.
        scale: How many of its digits are decimal places, at most 38.
        sign: Whether the number is negative.
    """
    # 39 digits, the point and the sign. The text is built from its end.
    comptime SIZE = 41
    comptime TEN19 = UInt128(10) ** 19
    var buffer = Array[UInt8, SIZE](uninitialized=True)
    var start = SIZE
    var written = 0
    var rest = value
    while True:
        # Digits are taken from 64-bit numbers, which are fast to divide.
        var has_more = rest > UInt128(UInt64.max)
        var part: UInt64
        if has_more:
            var quotient = rest // TEN19
            part = UInt64(rest - quotient * TEN19)
            rest = quotient
        else:
            part = UInt64(rest)
        # A part with others before it has all its 19 digits. The first part
        # goes on until there is a digit before the point.
        var end = written + 19 if has_more else scale + 1
        while part > 0 or written < end:
            if written == scale and scale > 0:
                start -= 1
                buffer.unsafe_ptr()[unsafe_offset=start] = UInt8(ord("."))
            var quotient = part // 10
            start -= 1
            buffer.unsafe_ptr()[unsafe_offset=start] = UInt8(
                part - quotient * 10
            ) + UInt8(ord("0"))
            part = quotient
            written += 1
        if not has_more:
            break
    if sign:
        start -= 1
        buffer.unsafe_ptr()[unsafe_offset=start] = UInt8(ord("-"))
    writer.write(
        StringSpan(
            unsafe_from_utf8=Span(
                unsafe_ptr=buffer.unsafe_ptr().unsafe_offset(start),
                length=SIZE - start,
            )
        )
    )


struct PlainNumber(TrivialRegisterPassable):
    """A number read from text that has only a sign, digits and a point."""

    var is_plain: Bool
    """False if the text has anything else, or more than 38 digits."""
    var magnitude: UInt128
    """The digits as an integer."""
    var scale: Int
    """How many of them are decimal places."""
    var sign: Bool
    """Whether the number is negative."""

    def __init__(out self, text: StringSpan):
        """Reads the text in one pass.

        Args:
            text: The text.
        """
        self.is_plain = False
        self.magnitude = 0
        self.scale = 0
        self.sign = False
        var bytes = text.as_bytes()
        var length = len(bytes)
        var index = 0
        if length > 0 and (
            bytes[0] == UInt8(ord("-")) or bytes[0] == UInt8(ord("+"))
        ):
            self.sign = bytes[0] == UInt8(ord("-"))
            index = 1
        var digits = 0
        var point = -1
        # The first 19 digits fit in 64 bits, which covers most numbers.
        var small = UInt64(0)
        while index < length:
            var digit = bytes[index] - UInt8(ord("0"))
            if digit <= 9:
                digits += 1
                if digits <= 19:
                    small = small * 10 + UInt64(digit)
                elif digits <= 38:
                    if digits == 20:
                        self.magnitude = UInt128(small)
                    self.magnitude = self.magnitude * 10 + UInt128(digit)
                else:
                    return
            elif bytes[index] == UInt8(ord(".")) and point < 0:
                point = digits
            else:
                return
            index += 1
        if digits == 0:
            return
        if digits <= 19:
            self.magnitude = UInt128(small)
        if point >= 0:
            self.scale = digits - point
        self.is_plain = True


def magnitude_of_digits(
    digits: List[UInt8],
    from_scale: Int,
    precision: Int,
    scale: Int,
    sign: Bool,
    rounding_mode: Optional[RoundingMode],
    text: StringSpan,
    function: StaticString,
) raises BaseError -> UInt128:
    """The magnitude of a number that is given by its decimal digits.

    Args:
        digits: The digits, 0 to 9, without leading zeros.
        from_scale: How many of them are decimal places. Negative if zeros
            follow the digits, above their number if zeros come before them.
        precision: The digits that the result may have.
        scale: The scale of the result.
        sign: Whether the number is negative.
        rounding_mode: How to round. None to refuse a loss of digits.
        text: The text of the number, for the error.
        function: The function that raises.

    Returns:
        The magnitude at `scale`.

    Raises:
        OverflowError: If the result has more than `precision` digits.
        ValueError: If a digit other than 0 would be lost and there is no
            rounding mode.
    """
    var is_zero = True
    for digit in digits:
        if digit != 0:
            is_zero = False
            break
    if is_zero:
        return 0

    # The digits that are left at the new scale, before rounding.
    var kept = len(digits) - from_scale + scale
    if kept > precision:
        raise does_not_fit(precision, scale, function, '"' + String(text) + '"')

    var result = UInt128(0)
    for index in range(kept):
        result *= 10
        if index < len(digits):
            result += UInt128(digits[index])

    # The first digit that is dropped, and whether any other is not zero.
    var first = UInt8(0)
    if 0 <= kept < len(digits):
        first = digits[kept]
    var has_more = False
    for index in range(max(kept + 1, 0), len(digits)):
        if digits[index] != 0:
            has_more = True
            break
    if first == 0 and not has_more:
        return result
    if not rounding_mode:
        raise loses_digits('"' + String(text) + '"', precision, scale, function)

    # Twentieths stand for the dropped part: below, at or above a half.
    if rounds_up(
        first * 2 + UInt8(has_more),
        UInt8(20),
        result & 1 == 1,
        sign,
        rounding_mode.value(),
    ):
        result += 1
        if result >= power_of_10[DType.uint128](precision):
            raise does_not_fit(
                precision, scale, function, '"' + String(text) + '"'
            )
    return result
