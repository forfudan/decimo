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

"""Implements the conversion between a `BigInt` and its bytes.

The bytes are those of Python's `int.to_bytes()` and `int.from_bytes()`: base
256, in either order, and in two's complement if they are signed.
"""

from decimo.bigint.bigint import BigInt, Magnitude
from decimo.errors import BaseError, OverflowError, ValueError


def _shortest_length(value: BigInt, signed: Bool) -> Int:
    """Returns how many bytes a value takes.

    Args:
        value: The value, not negative unless `signed`.
        signed: Whether one bit is for the sign.

    Returns:
        The number of bytes, zero for zero.
    """
    if value.is_zero():
        return 0
    var bits = value.bit_length()
    if signed:
        # `-2^k` takes no more bits than `2^k - 1`.
        if not (value.sign and value.trailing_zeros() == bits - 1):
            bits += 1
    return (bits + 7) // 8


def to_bytes(
    value: BigInt, length: Optional[Int], little_endian: Bool, signed: Bool
) raises BaseError -> List[UInt8]:
    """Returns the bytes of a value.

    Args:
        value: The value.
        length: The number of bytes, or `None` for as few as hold the value,
            but at least one.
        little_endian: Whether the least significant byte comes first.
        signed: Whether to use two's complement.

    Returns:
        The bytes.

    Raises:
        ValueError: If `length` is negative.
        OverflowError: If the value does not fit in `length` bytes, or is
            negative and `signed` is `False`.
    """
    if length and length.value() < 0:
        raise ValueError(
            message="The length cannot be negative.",
            function="BigInt.to_bytes()",
        )
    var is_negative = value.is_negative()
    if is_negative and not signed:
        raise OverflowError(
            message="A negative number needs signed=True.",
            function="BigInt.to_bytes()",
        )
    var shortest = _shortest_length(value, signed)
    var count = length.value() if length else max(shortest, 1)
    if shortest > count:
        raise OverflowError(
            message=(
                "The number needs "
                + String(shortest)
                + " bytes, more than the length of "
                + String(count)
                + "."
            ),
            function="BigInt.to_bytes()",
        )

    # The bytes past the last word repeat the sign.
    var result = List[UInt8](
        length=count, fill=UInt8(0xFF if is_negative else 0)
    )
    var carry = is_negative
    var index = 0
    for i in range(len(value.words)):
        var word = value.words.unsafe_get(i)
        if is_negative:
            # Two's complement: all bits turned, and one added.
            word = ~word
            if carry:
                word += 1
                carry = word == 0
        for _ in range(min(8, count - index)):
            result[index if little_endian else count - 1 - index] = UInt8(
                word & 0xFF
            )
            word >>= 8
            index += 1
    return result^


def from_bytes[
    origin: Origin, //
](bytes: Span[UInt8, origin], little_endian: Bool, signed: Bool) -> BigInt:
    """Returns the value of some bytes.

    Parameters:
        origin: The origin of the bytes.

    Args:
        bytes: The bytes. None at all give zero.
        little_endian: Whether the least significant byte comes first.
        signed: Whether they are in two's complement.

    Returns:
        The value.
    """
    var count = len(bytes)
    if count == 0:
        return BigInt()
    var is_negative = (
        signed and bytes[count - 1 if little_endian else 0] >= 0x80
    )
    var words = Magnitude(capacity=(count + 7) // 8)
    var carry = is_negative
    var index = 0
    while index < count:
        # The bits past the last byte repeat the sign.
        var word = ~UInt64(0) if is_negative else UInt64(0)
        for shift in range(0, 8 * min(8, count - index), 8):
            var byte = bytes[index if little_endian else count - 1 - index]
            word &= ~(UInt64(0xFF) << UInt64(shift))
            word |= UInt64(byte) << UInt64(shift)
            index += 1
        if is_negative:
            word = ~word
            if carry:
                word += 1
                carry = word == 0
        words.append(word)
    var result = BigInt(raw_words=words^, sign=is_negative)
    result._normalize()
    return result^
