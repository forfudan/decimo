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
"""Reads and writes `BigInt` text in bases 2 to 36.

`parse()` reads what Python's `int(text, base)` reads, limited to ASCII:
optional whitespace around the number, an optional sign, the prefix `0x`,
`0o` or `0b` when it matches the base (or always, for base 0), and digits
with single underscores between them. Base 0 takes the base from the
prefix, or else reads decimal, where a leading zero is refused unless every
digit is zero, so that `"010"` cannot be taken for octal. Python also reads
other scripts' digits and Unicode spaces; `parse()` refuses them.

`format()` writes the magnitude with lower-case digits and no prefix.

There are three ways through, chosen by the base:

- A power of two packs or unpacks bits directly, in one linear pass.
- Base 10 uses the tuned decimal paths in `bigint.mojo`.
- Any other base works in chunks: as many digits as stay below `2^63`,
  multiplied in one word at a time. Large inputs split in halves on powers
  of the base, divide and conquer, as the decimal paths do.

Calling chain of this module:

```
BigInt.from_string(text, base=b) -> parse()
    -> check_base()
    -> _from_power_of_two_digits()                         base 2, 4, 8, 16, 32
    -> _from_decimal_digits_*() in bigint.mojo             base 10
    -> _from_digits()                                      any other base
        -> _from_digits_simple()                           short inputs
        -> _from_digits_recursive() -> _from_digits_simple()

BigInt.to_string_in_base(b) -> check_base(), then
    -> BigInt.to_string()                                  base 10
    -> format()                                            any other base
        -> _format_power_of_two()                          base 2, 4, 8, 16, 32
        -> _to_chunks_simple()                             short values
        -> _to_chunks_dc() -> _to_chunks_recursive()
            -> _to_chunks_simple()

BigInt.to_octal_string() -> format_power_of_two() -> _format_power_of_two()
```
"""

from std.bit import bit_width, count_leading_zeros
from std.math import log2
from std.memory import unsafe_memset_zero

import decimo.bigint.arithmetics as bigint_arithmetics
from decimo.bigint.bigint import (
    _DC_FROM_STR_BASE_THRESHOLD,
    _DC_FROM_STR_ENTRY_THRESHOLD,
    _DC_TO_STR_BASE_THRESHOLD,
    _DC_TO_STR_ENTRY_THRESHOLD,
    BigInt,
    Magnitude,
    _from_decimal_digits_dc,
    _from_decimal_digits_simple,
)
from decimo.errors import ConversionError, ValueError

comptime _DIGIT_CHARS = "0123456789abcdefghijklmnopqrstuvwxyz"
"""The digits of base 36, in order; a smaller base uses the first `base`."""


# ===----------------------------------------------------------------------=== #
# Shared helpers
# ===----------------------------------------------------------------------=== #


def check_base(base: Int, function: String, allow_zero: Bool) raises:
    """Raises unless `base` is 2 to 36, or 0 when that is allowed.

    Reading allows 0, since a prefix can name the base. Writing does not.
    It is public because `format()` does not check the base, so
    `BigInt.to_string_in_base()` checks it first, under its own name.

    Args:
        base: The base to check.
        function: The public function, for the error message.
        allow_zero: Whether 0 (take the base from the prefix) is valid.

    Raises:
        ValueError: If the base is out of range.
    """
    if (base >= 2 and base <= 36) or (allow_zero and base == 0):
        return
    raise ValueError(
        function=function,
        message=(
            "The base must be "
            + ("0 or " if allow_zero else "")
            + "from 2 to 36, not "
            + String(base)
            + "."
        ),
    )


def _bits_if_power_of_two(base: Int) -> Int:
    """Returns `log2(base)` when `base` is a power of two, else 0.

    A nonzero answer picks the path with no multiplication or division,
    where each digit is a fixed group of bits: 8 gives 3, 32 gives 5, and
    10 gives 0.

    Args:
        base: A base from 2 to 36.

    Returns:
        The number of bits a digit holds, or 0.
    """
    if base & (base - 1) != 0:
        return 0
    return bit_width(base) - 1


def _chunk(base: Int) -> Tuple[Int, UInt64]:
    """Returns how many digits make a chunk, and the chunk's base.

    Working in chunks makes the big-number work one word operation per chunk
    instead of one per digit. Base 3 gives `(39, 3^39)`, base 10 gives
    `(18, 10^18)` and base 36 gives `(12, 36^12)`.

    A chunk is the most digits whose value stays below `2^63`. Stopping a bit
    short of a full word means the chunk base always has a leading zero bit,
    so the division in `_to_chunks_simple()` always has a shift to make, and
    never a shift of 64.

    Args:
        base: A base from 2 to 36.

    Returns:
        The digits in a chunk and `base` to that power.
    """
    comptime LIMIT = (UInt64(1) << 63) - 1
    var power: UInt64 = 1
    var digits = 0
    while power <= LIMIT // UInt64(base):
        power *= UInt64(base)
        digits += 1
    return (digits, power)


def _digit_value(byte: UInt8) -> Int:
    """Returns the value of a digit character, or 36 if it is not one.

    No base is above 36, so a single `value >= base` test refuses both
    a non-digit and a digit too large for the base, such as `8` in base 8.

    Args:
        byte: The character, as a byte.

    Returns:
        0 to 9 for `0` to `9`, 10 to 35 for `a` to `z` in either case, and 36
        for anything else.
    """
    if byte >= UInt8(ord("0")) and byte <= UInt8(ord("9")):
        return Int(byte) - ord("0")
    var lower = byte | 0x20
    if lower >= UInt8(ord("a")) and lower <= UInt8(ord("z")):
        return Int(lower) - ord("a") + 10
    return 36


def _is_space(byte: UInt8) -> Bool:
    """Returns whether a byte is ASCII whitespace.

    This is the ASCII part of what Python's `int()` strips. Unicode spaces
    are refused, as other scripts' digits are.

    Args:
        byte: The byte.

    Returns:
        True for space, tab, newline, carriage return, form feed and vertical
        tab.
    """
    return byte == UInt8(ord(" ")) or (byte >= 9 and byte <= 13)


def _shortened(text: StringSlice) -> String:
    """Returns the text, cut to about 200 bytes for an error message.

    Python cuts the text in its error the same way, so that a bad
    megabyte-long input does not make a megabyte-long message.

    Args:
        text: The text.

    Returns:
        The text, or its first 200 bytes or so and `...`.
    """
    comptime LIMIT = 200
    var bytes = text.as_bytes()
    if len(bytes) <= LIMIT:
        return String(text)
    # Back up to the first byte of a character, so the cut stays UTF-8.
    var end = LIMIT
    while end > 0 and (bytes[end] & 0xC0) == 0x80:
        end -= 1
    return String(text[byte=0:end]) + "..."


# ===----------------------------------------------------------------------=== #
# Text to BigInt
# ===----------------------------------------------------------------------=== #


def parse(text: StringSlice, base: Int) raises -> BigInt:
    """Reads an integer in `base` with the syntax of Python's `int()`.

    It works in two passes. The first checks the syntax and collects the
    digit values, so that bad input never reaches the arithmetic and the
    error can say what is wrong. The second converts the digits on the path
    the base calls for.

    Args:
        text: The text to read.
        base: 2 to 36, or 0 to take the base from the prefix.

    Returns:
        The integer.

    Raises:
        ValueError: If the base is out of range.
        ConversionError: If the text is not an integer in that base.

    Examples:
        `parse(" -ff ", 16)` and `parse("-0x_ff", 0)` are -255.
        `parse("0b1", 16)` is 177: in base 16 the `0b` is not a prefix.
        `parse("010", 0)` raises; `parse("000", 0)` is 0.
    """
    comptime FUNCTION = "BigInt.from_string(value, base=...)"
    check_base(base, FUNCTION, allow_zero=True)

    var bytes = text.as_bytes()
    var start = 0
    var end = len(bytes)
    while start < end and _is_space(bytes[start]):
        start += 1
    while end > start and _is_space(bytes[end - 1]):
        end -= 1

    var sign = False
    if start < end and (
        bytes[start] == UInt8(ord("-")) or bytes[start] == UInt8(ord("+"))
    ):
        sign = bytes[start] == UInt8(ord("-"))
        start += 1

    # The prefix counts only where it names the base: in base 16, `0b1` is
    # the three hex digits it looks like.
    var radix = base
    var prefixed = False
    if end - start >= 2 and bytes[start] == UInt8(ord("0")):
        var letter = bytes[start + 1] | 0x20
        var named = 0
        if letter == UInt8(ord("x")):
            named = 16
        elif letter == UInt8(ord("o")):
            named = 8
        elif letter == UInt8(ord("b")):
            named = 2
        if named != 0 and (base == 0 or base == named):
            radix = named
            prefixed = True
            start += 2
    if radix == 0:
        radix = 10

    # One underscore may stand between two digits, or after the prefix.
    var digits = List[UInt8](capacity=end - start)
    var after_underscore = False
    var problem = String()
    for i in range(start, end):
        var byte = bytes[i]
        if byte == UInt8(ord("_")):
            if after_underscore or (len(digits) == 0 and not prefixed):
                problem = "An underscore must stand between two digits."
                break
            after_underscore = True
            continue
        var value = _digit_value(byte)
        if value >= radix:
            # A byte past ASCII may be part of a longer character, so only
            # an ASCII one is quoted.
            var shown = (
                "'" + chr(Int(byte)) + "'" if byte
                < 128 else "A non-ASCII character"
            )
            problem = shown + " is not a digit in base " + String(radix) + "."
            break
        digits.append(UInt8(value))
        after_underscore = False

    if not problem and len(digits) == 0:
        problem = "There are no digits."
    if not problem and after_underscore:
        problem = "An underscore must stand between two digits."

    # Skip the leading zeros; with base 0 and no prefix, any are refused
    # unless the number is zero.
    var first = 0
    while first < len(digits) and digits[first] == 0:
        first += 1
    if (
        not problem
        and base == 0
        and not prefixed
        and first > 0
        and first < len(digits)
    ):
        problem = (
            "With base 0 a decimal number cannot start with 0; use the 0o"
            " prefix for octal."
        )

    if problem:
        raise ConversionError(
            function=FUNCTION,
            message=(
                '"'
                + _shortened(text)
                + '" is not an integer in base '
                + String(base)
                + ". "
                + problem
            ),
        )

    if first == len(digits):
        return BigInt()

    var count = len(digits) - first
    var bits = _bits_if_power_of_two(radix)
    var result: BigInt
    if bits > 0:
        result = _from_power_of_two_digits(digits, first, len(digits), bits)
    elif radix == 10:
        if count <= _DC_FROM_STR_ENTRY_THRESHOLD:
            result = _from_decimal_digits_simple(digits, first, len(digits))
        else:
            result = _from_decimal_digits_dc(digits, first, len(digits))
    else:
        result = _from_digits(digits, first, len(digits), radix)
    result.sign = sign
    return result^


def _from_power_of_two_digits(
    digits: List[UInt8], start: Int, end: Int, bits: Int
) -> BigInt:
    """Packs digits of `bits` bits each straight into words.

    Digit `i` from the right sits at bit `i * bits`, so the cost grows
    linearly with the length, with no multiplication. In base 8, `"75"` is
    the bits `111 101`.

    Args:
        digits: Digit values, most significant first.
        start: The first digit, which is not zero.
        end: One past the last digit.
        bits: The bits in a digit, 1 to 5.

    Returns:
        The unsigned value.
    """
    var word_count = ((end - start) * bits + 63) // 64
    var words = Magnitude(unsafe_uninit_length=word_count)
    unsafe_memset_zero(ptr=words.unsafe_ptr(), count=word_count)
    var wp = words.unsafe_ptr()

    var position = 0
    for i in range(end - 1, start - 1, -1):
        var value = UInt64(digits[i])
        var index = position >> 6
        var offset = position & 63
        wp[unsafe_offset=index] |= value << UInt64(offset)
        # A digit can straddle two words when 64 is not a multiple of `bits`.
        if offset + bits > 64:
            wp[unsafe_offset=index + 1] |= value >> UInt64(64 - offset)
        position += bits

    # The leading digit may have leading zero bits of its own.
    while len(words) > 1 and words[len(words) - 1] == 0:
        words.shrink(len(words) - 1)
    return BigInt(raw_words=words^, sign=False)


def _from_digits(
    digits: List[UInt8], start: Int, end: Int, base: Int
) raises -> BigInt:
    """Converts digits in a base that is neither 10 nor a power of two.

    It chooses between multiply-and-add, which is quadratic but fastest when
    short, and divide and conquer, whose cost is that of a few big products.
    For the second, it builds the table of powers that the recursion shares.

    The thresholds are the decimal ones, scaled to the same number of bits:
    a base-3 digit holds about half the bits of a decimal one, so base 3
    switches at about twice as many digits.

    Args:
        digits: Digit values, most significant first.
        start: The first digit.
        end: One past the last digit.
        base: The base, 3 to 36.

    Returns:
        The unsigned value.

    Raises:
        Error: If an arithmetic error occurs during the internal products.
    """
    var scale = log2(10.0) / log2(Float64(base))
    var entry = Int(Float64(_DC_FROM_STR_ENTRY_THRESHOLD) * scale)
    if end - start <= entry:
        return _from_digits_simple(digits, start, end, base)

    var base_case = Int(Float64(_DC_FROM_STR_BASE_THRESHOLD) * scale)

    # As `_from_decimal_digits_dc()`: the top split is at the largest power
    # of two not above half the digits, so the table stops there.
    var half = (end - start) >> 1
    var top_level = bit_width(half) - 1
    var power_table = List[BigInt](capacity=top_level + 1)
    power_table.append(BigInt(base))
    for k in range(1, top_level + 1):
        power_table.append(power_table[k - 1] * power_table[k - 1])

    return _from_digits_recursive(
        digits, start, end, base, base_case, power_table, top_level
    )


def _from_digits_recursive(
    digits: List[UInt8],
    start: Int,
    end: Int,
    base: Int,
    base_case: Int,
    power_table: List[BigInt],
    max_level: Int,
) raises -> BigInt:
    """Converts `digits[start:end]`, splitting on a power of the base.

    The low part takes exactly `2^level` digits, for the largest level whose
    count is at most half; the result is `high * base^(2^level) + low`.
    The low part is a power-of-two length so that every split uses a power
    from the table, built once, instead of computing one per call. In base
    36, of 4000 digits, the low part is the last 1024 and the high part the
    first 2976.

    Args:
        digits: Digit values, most significant first.
        start: The first digit.
        end: One past the last digit.
        base: The base.
        base_case: At or below this many digits, convert directly.
        power_table: `power_table[k]` is `base^(2^k)`.
        max_level: The highest level this part may split at.

    Returns:
        The unsigned value.

    Raises:
        Error: If an arithmetic error occurs during the internal products.
    """
    var count = end - start
    if count <= base_case:
        return _from_digits_simple(digits, start, end, base)

    var level = min(max_level, len(power_table) - 1)
    var half = count >> 1
    while level >= 0 and (1 << level) > half:
        level -= 1
    if level < 0:
        return _from_digits_simple(digits, start, end, base)

    var split = end - (1 << level)
    var high = _from_digits_recursive(
        digits, start, split, base, base_case, power_table, level
    )
    var low = _from_digits_recursive(
        digits, split, end, base, base_case, power_table, level - 1
    )
    var result = high * power_table[level]
    bigint_arithmetics._add_magnitudes_inplace(result.words, low.words)
    return result^


def _from_digits_simple(
    digits: List[UInt8], start: Int, end: Int, base: Int
) -> BigInt:
    """Converts digits by multiply-and-add, one chunk at a time.

    This is the path for short inputs and the base case of the recursion.
    It reads a chunk of digits into one word, then does
    `words = words * chunk_base + chunk` in one pass over the words. In base
    3 a chunk is 39 digits, so 100 digits read as 22, 39 and 39.

    Args:
        digits: Digit values, most significant first.
        start: The first digit.
        end: One past the last digit.
        base: The base, 3 to 36.

    Returns:
        The unsigned value.
    """
    if start >= end:
        return BigInt()

    var chunk = _chunk(base)
    var chunk_digits = chunk[0]
    var multiplier = UInt128(chunk[1])
    var count = end - start

    # `bit_width(base)` bits a digit is an upper bound; the 2 leave room for
    # the carry word of the last pass.
    var capacity = (count * bit_width(base) + 63) // 64 + 2
    var words = Magnitude(unsafe_uninit_length=capacity)
    var wp = words.unsafe_ptr()

    # The first chunk is the short one, so that the rest are whole.
    var first = count % chunk_digits
    if first == 0:
        first = chunk_digits
    var dp = digits.unsafe_ptr().unsafe_offset(start)
    var value: UInt64 = 0
    for j in range(first):
        value = value * UInt64(base) + UInt64(dp[unsafe_offset=j])
    wp[] = value
    var word_count = 1
    dp = dp.unsafe_offset(first)
    var remaining = count - first

    while remaining > 0:
        var carry: UInt64 = 0
        for j in range(chunk_digits):
            carry = carry * UInt64(base) + UInt64(dp[unsafe_offset=j])
        dp = dp.unsafe_offset(chunk_digits)
        remaining -= chunk_digits

        # words = words * base^chunk_digits + carry. The carry out of each
        # word stays below the multiplier, and so inside a word.
        for k in range(word_count):
            var product = UInt128(wp[unsafe_offset=k]) * multiplier + UInt128(
                carry
            )
            wp[unsafe_offset=k] = UInt64(product)
            carry = UInt64(product >> 64)
        if carry > 0:
            wp[unsafe_offset=word_count] = carry
            word_count += 1

    words.shrink(word_count)
    while len(words) > 1 and words[len(words) - 1] == 0:
        words.shrink(len(words) - 1)
    return BigInt(raw_words=words^, sign=False)


# ===----------------------------------------------------------------------=== #
# BigInt to text
# ===----------------------------------------------------------------------=== #


def format(value: BigInt, base: Int) raises -> String:
    """Writes the magnitude of `value` in `base`, lower case, no prefix.

    The caller adds the sign. The number is first split into chunks, which
    are then written out as digits. Every chunk below the top one is padded
    to its full width, since a chunk inside the number stands for that many
    digits even when it is small. In base 36, `36^12 + 5` has chunks
    `[5, 1]` and is written as `"1"` followed by `"000000000005"`.

    Args:
        value: The integer; its sign is ignored.
        base: 2 to 36.

    Returns:
        The digits.

    Raises:
        Error: If an arithmetic error occurs during the internal divisions.
    """
    var eff = len(value.words)
    while eff > 1 and value.words[eff - 1] == 0:
        eff -= 1
    if eff == 1 and value.words[0] == 0:
        return String("0")

    var bits = _bits_if_power_of_two(base)
    if bits > 0:
        return _format_power_of_two(value.words, eff, bits)

    var chunk = _chunk(base)
    var chunk_digits = chunk[0]
    var chunks: List[UInt64]
    if eff <= _DC_TO_STR_ENTRY_THRESHOLD:
        chunks = _to_chunks_simple(value.words, eff, chunk[1])
    else:
        chunks = _to_chunks_dc(value.words, eff, chunk[1])

    var digit_chars = _DIGIT_CHARS.as_bytes()
    var top = chunks[len(chunks) - 1]
    var top_digits = List[UInt8](capacity=chunk_digits)
    while top > 0:
        top_digits.append(digit_chars[Int(top % UInt64(base))])
        top //= UInt64(base)

    var buffer = List[UInt8](
        capacity=len(top_digits) + (len(chunks) - 1) * chunk_digits
    )
    for j in range(len(top_digits) - 1, -1, -1):
        buffer.append(top_digits[j])

    # Every chunk below the top one is padded to its full width.
    var padded = List[UInt8](length=chunk_digits, fill=0)
    for i in range(len(chunks) - 2, -1, -1):
        var rest = chunks[i]
        for j in range(chunk_digits - 1, -1, -1):
            padded[j] = digit_chars[Int(rest % UInt64(base))]
            rest //= UInt64(base)
        for j in range(chunk_digits):
            buffer.append(padded[j])
    return String(unsafe_from_utf8=buffer)


def format_power_of_two(value: BigInt, bits: Int) -> String:
    """Writes the magnitude of `value` in base `2^bits`, without dividing.

    This is the entry for `BigInt.to_octal_string()`. That method knows its
    base, so it needs neither the base check nor the choice of path that
    `format()` makes.

    Args:
        value: The integer; its sign is ignored.
        bits: The bits in a digit, 1 to 5.

    Returns:
        The digits, lower case, no prefix.
    """
    var eff = len(value.words)
    while eff > 1 and value.words[eff - 1] == 0:
        eff -= 1
    if eff == 1 and value.words[0] == 0:
        return String("0")
    return _format_power_of_two(value.words, eff, bits)


def _format_power_of_two(words: Magnitude, eff: Int, bits: Int) -> String:
    """Unpacks the digits of a power-of-two base straight from the words.

    This is the reverse of `_from_power_of_two_digits()`: digit `i` is the
    `bits` bits at position `i * bits`, written from the top digit down. It
    is shared by `format()` and `format_power_of_two()`, which differ only
    in what they check first.

    Args:
        words: The magnitude, little-endian.
        eff: The words in use; the top one is not zero.
        bits: The bits in a digit, 1 to 5.

    Returns:
        The digits.
    """
    var total_bits = (eff - 1) * 64 + Int(bit_width(words[eff - 1]))
    var count = (total_bits + bits - 1) // bits
    var mask = (UInt64(1) << UInt64(bits)) - 1
    var digit_chars = _DIGIT_CHARS.as_bytes()
    var buffer = List[UInt8](capacity=count)
    for i in range(count - 1, -1, -1):
        var position = i * bits
        var index = position >> 6
        var offset = position & 63
        var value = words[index] >> UInt64(offset)
        if offset + bits > 64 and index + 1 < eff:
            value |= words[index + 1] << UInt64(64 - offset)
        buffer.append(digit_chars[Int(value & mask)])
    return String(unsafe_from_utf8=buffer)


def _to_chunks_simple(
    words: Magnitude, eff: Int, chunk_base: UInt64
) -> List[UInt64]:
    """Converts a magnitude to base `chunk_base` by repeated division.

    Each pass divides the whole number by `chunk_base` in place and keeps the
    remainder as the next chunk, lowest first. This is quadratic, so it
    serves short values and the base case of `_to_chunks_dc()`.

    The same walk as `_magnitude_to_chunks_simple()` in `bigint.mojo`, with
    the divisor and its shift worked out at run time. A word is divided with
    a precomputed reciprocal, which is much cheaper than a 128-by-64-bit
    division. The reciprocal needs the divisor's top bit set, so the divisor
    is shifted left. Each dividend word is shifted on the fly, so the
    quotient comes out unshifted and only the remainder is shifted back.

    Args:
        words: The magnitude, little-endian.
        eff: The words in use.
        chunk_base: The divisor, below `2^63`.

    Returns:
        The chunks, little-endian, with no zero chunk at the top except for
        the value zero.
    """
    var dividend = Magnitude(capacity=eff)
    for i in range(eff):
        dividend.append(words.unsafe_get(i))
    var dp = dividend.unsafe_ptr()

    # Each chunk holds at least `bit_width(chunk_base) - 1` bits.
    var chunk_bits = Int(bit_width(chunk_base)) - 1
    var chunks = List[UInt64](capacity=(eff * 64) // chunk_bits + 2)

    # The divisor is normalized for the reciprocal; `_chunk()` keeps it below
    # `2^63`, so the shift is 1 to 63 and the carry shift never 64.
    var shift = UInt64(count_leading_zeros(chunk_base))
    var carry_shift = 64 - shift
    var divisor = chunk_base << shift
    var reciprocal = bigint_arithmetics._reciprocal_word(divisor)

    var length = eff
    while length > 0:
        var remainder = dp[unsafe_offset=length - 1] >> carry_shift
        for i in range(length - 1, -1, -1):
            var below = dp[
                unsafe_offset=i - 1
            ] >> carry_shift if i > 0 else UInt64(0)
            var step = bigint_arithmetics._divide_two_by_one(
                remainder,
                (dp[unsafe_offset=i] << shift) | below,
                divisor,
                reciprocal,
            )
            dp[unsafe_offset=i] = step[0]
            remainder = step[1]
        while length > 0 and dp[unsafe_offset=length - 1] == 0:
            length -= 1
        chunks.append(remainder >> shift)

    if len(chunks) == 0:
        chunks.append(UInt64(0))
    return chunks^


def _to_chunks_dc(
    words: Magnitude, eff: Int, chunk_base: UInt64
) raises -> List[UInt64]:
    """Converts a magnitude to base `chunk_base`, divide and conquer.

    The same recursion as `_magnitude_to_chunks_dc()` in `bigint.mojo`: the
    remainder by `chunk_base^(2^k)` fills exactly `2^k` chunks.

    One division by a power of the chunk base splits the number into two
    parts that convert on their own, so the cost follows that of division
    and is no longer quadratic. For about 1000 chunks, dividing by
    `chunk_base^512` gives the low 512 chunks from the remainder and the
    rest from the quotient. This function builds the power table and the
    zero-filled output, then starts the recursion.

    Args:
        words: The magnitude, little-endian.
        eff: The words in use; the top one is not zero.
        chunk_base: The chunk base, below `2^63`.

    Returns:
        The chunks, little-endian, with no zero chunk at the top.

    Raises:
        Error: If an arithmetic error occurs during the internal divisions.
    """
    var total_bits = (eff - 1) * 64 + Int(bit_width(words[eff - 1]))
    var chunk_bits = Int(bit_width(chunk_base)) - 1
    var estimate = total_bits // chunk_bits + 1

    # The smallest level with `2^max_level >= estimate`; every split is
    # strictly below it.
    var max_level = bit_width(estimate - 1)
    var power_table = List[BigInt](capacity=max_level)
    power_table.append(BigInt(raw_words=[chunk_base], sign=False))
    for k in range(1, max_level):
        power_table.append(power_table[k - 1] * power_table[k - 1])

    var trimmed = Magnitude(capacity=eff)
    for i in range(eff):
        trimmed.append(words.unsafe_get(i))
    var n = BigInt(raw_words=trimmed^, sign=False)

    var capacity = 1 << max_level
    var out = List[UInt64](capacity=capacity)
    out.resize(unsafe_uninit_length=capacity)
    unsafe_memset_zero(ptr=out.unsafe_ptr(), count=capacity)

    _to_chunks_recursive(n, chunk_base, power_table, max_level - 1, out, 0)

    var length = capacity
    while length > 1 and out[length - 1] == 0:
        length -= 1
    out.shrink(length)
    return out^


def _to_chunks_recursive(
    n: BigInt,
    chunk_base: UInt64,
    power_table: List[BigInt],
    max_level: Int,
    mut out: List[UInt64],
    offset: Int,
) raises:
    """Writes the chunks of `n` into `out` from `offset` on.

    `out` is zero-filled and long enough, so a short value leaves the top of
    its slot alone.

    It splits at the largest power `chunk_base^(2^level)` not above `n`, up
    to `max_level`. The remainder goes to `out[offset:]` and the quotient to
    `out[offset + 2^level:]`. Writing at fixed places keeps the zero chunks
    a small remainder has at its top: a remainder of 5 writes only
    `out[offset]`, and the zero-fill gives the other `2^level - 1` chunks.

    Args:
        n: The non-negative value.
        chunk_base: The chunk base.
        power_table: `power_table[k]` is `chunk_base^(2^k)`.
        max_level: The highest level this part may split at.
        out: The chunks, little-endian.
        offset: Where this part's chunks begin.

    Raises:
        Error: If an arithmetic error occurs during the internal divisions.
    """
    var eff = len(n.words)
    while eff > 1 and n.words[eff - 1] == 0:
        eff -= 1

    var level = -1
    if eff > _DC_TO_STR_BASE_THRESHOLD:
        for k in range(min(max_level + 1, len(power_table))):
            if n >= power_table[k]:
                level = k
            else:
                break

    if level < 0:
        var chunks = _to_chunks_simple(n.words, eff, chunk_base)
        for i in range(len(chunks)):
            out[offset + i] = chunks[i]
        return

    var qr = bigint_arithmetics.floor_divmod(n, power_table[level])
    _to_chunks_recursive(qr[1], chunk_base, power_table, level - 1, out, offset)
    _to_chunks_recursive(
        qr[0], chunk_base, power_table, level - 1, out, offset + (1 << level)
    )
