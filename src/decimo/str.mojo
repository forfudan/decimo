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

"""String parsing and manipulation functions."""

from std.algorithm import vectorize

from decimo.errors import BaseError, OverflowError, ValueError


def rjust(s: String, width: Int, fillchar: String = " ") -> String:
    """Right-justifies a string by padding with a fill character on the left.

    Args:
        s: The string to right-justify.
        width: The minimum total width of the resulting string.
        fillchar: The character used for padding (defaults to space).

    Returns:
        The right-justified string, or the original string if it is already at least `width` characters.
    """
    var n = s.byte_length()
    if n >= width:
        return s
    return fillchar * (width - n) + s


def ljust(s: String, width: Int, fillchar: String = " ") -> String:
    """Left-justifies a string by padding with a fill character on the right.

    Args:
        s: The string to left-justify.
        width: The minimum total width of the resulting string.
        fillchar: The character used for padding (defaults to space).

    Returns:
        The left-justified string, or the original string if it is already at least `width` characters.
    """
    var n = s.byte_length()
    if n >= width:
        return s
    return s + fillchar * (width - n)


def group_digits(
    s: String, separator: String, decimal_point: String = "."
) -> String:
    """Groups the digits of a number by three and sets its decimal point.

    The digits before and after the point are grouped, those of the exponent
    are not. A comma or a point only groups the digits before the decimal
    point, as `3.141,593` would look like another number; `plain_number()`
    reads it by the same rule.

    Args:
        s: The number, as `to_string()` writes it.
        separator: What to put between two groups. Empty for no groups.
        decimal_point: What to put between the whole part and the fraction.

    Returns:
        The number with the separators, such as `1_234.567_8`.
    """
    if not separator and decimal_point == ".":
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
    if separator and int_len > 3:
        var blocks = List[String](capacity=int_len // 3 + 1)
        var end_i = int_len
        var start_i = end_i - 3
        while start_i > 0:
            blocks.append(String(int_part[byte=start_i:end_i]))
            end_i = start_i
            start_i = end_i - 3
        blocks.append(String(int_part[byte=0:end_i]))
        blocks.reverse()
        int_part = separator.join(blocks)

    # --- Group fractional part (left-to-right every 3 digits) ---
    var frac_len = frac_part.byte_length()
    var groups_fraction = separator and separator != "," and separator != "."
    if groups_fraction and frac_len > 3:
        var blocks = List[String](capacity=frac_len // 3 + 1)
        var i = 0
        while i + 3 < frac_len:
            blocks.append(String(frac_part[byte = i : i + 3]))
            i += 3
        blocks.append(String(frac_part[byte=i:]))
        frac_part = separator.join(blocks)

    # --- Rebuild ---
    var result = String(s[byte=:start])  # sign (if any)
    result += int_part
    if dot_pos >= 0:
        result += decimal_point
        result += frac_part
    if e_pos < n:
        result += String(s[byte=e_pos:])  # exponent suffix
    return result^


def shortened(text: StringSpan) -> String:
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


# ============================================================================
# Cold raise helpers for parse_numeric_string()
#
# Each helper carries the `String.format(...)` allocation that would otherwise
# bloat the parser body. Marked `@no_inline` so they never participate in
# inlining decisions for the hot scan loop -- this is the same pattern used
# for `Decimal128.from_uint128`'s raise helpers (see Lesson #4 in
# `docs/internal/archived/decimal128_enhancement.md`: extracting `.format()`
# raises lets the parent stay small enough to be inlined into its callers).
#
# Plain string-literal raises stay inline -- they are zero-cost on the cold
# path and would only add call overhead if extracted.
# ============================================================================


@no_inline
def not_a_number(
    value: StringSpan,
    reason: String,
    function: String = "parse_numeric_string()",
) -> BaseError:
    """The error for text that is not a number, which it shows.

    Args:
        value: The text.
        reason: What is wrong with it.
        function: The function that reads it.

    Returns:
        The error.
    """
    return ValueError(
        message='"' + shortened(value) + '" is not a number. ' + reason,
        function=function,
    )


@no_inline
def invalid_character(
    c: UInt8,
    value: StringSpan,
    function: String = "parse_numeric_string()",
) -> BaseError:
    """The error for a character that no number has.

    Args:
        c: The character, or the first byte of the first one beyond ASCII.
        value: The text.
        function: The function that reads it.

    Returns:
        The error.
    """
    if c < 128:
        return not_a_number(
            value, "Invalid character: " + chr(Int(c)), function
        )
    # The number says more than the character, which can look like a space.
    var code = 0
    for codepoint in value.codepoints():
        code = Int(codepoint)
        if code > 127:
            break
    return not_a_number(
        value,
        "Invalid character: U+"
        + hex(code, prefix="").upper().ascii_rjust(4, "0")
        + ".",
        function,
    )


@no_inline
def check_mark(value: StringSpan, index: Int) raises BaseError -> None:
    """Checks whitespace, a comma or an underscore inside a number.

    Only an underscore may stand there, one at a time and between two digits.

    Args:
        value: The text, without the whitespace around it.
        index: The position of the character, in bytes.

    Raises:
        ValueError: If the character is not allowed there.
    """
    var bytes = value.as_bytes()
    var mark = bytes[index]
    if mark == 0x2C:
        raise not_a_number(
            value,
            (
                'A comma needs `separator=","` if it groups the digits, or'
                ' `decimal_point=","` if it is the decimal point.'
            ),
        )
    if mark != 0x5F:
        var end = index
        while end < len(bytes) and bytes[end] == 0x20:
            end += 1
        if end > index and _is_between_digits(bytes, index, end):
            raise not_a_number(
                value, 'Spaces between the digits need `separator=" "`.'
            )
        raise not_a_number(value, "There is whitespace inside it.")
    if not _is_between_digits(bytes, index, index + 1):
        raise not_a_number(
            value, "An underscore can only stand between two digits."
        )


def trimmed(value: StringSpan) -> StringSpan[value.origin]:
    """The text without the ASCII whitespace around it.

    Args:
        value: The text.

    Returns:
        The part of it that is left.
    """
    var bytes = value.as_bytes()
    var start = 0
    var end = len(bytes)
    while start < end and _is_whitespace(bytes[start]):
        start += 1
    while end > start and _is_whitespace(bytes[end - 1]):
        end -= 1
    if end - start == len(bytes):
        return value
    return value[byte=start:end]


@no_inline
def without_marks(value: StringSpan) raises BaseError -> String:
    """Takes out the underscores of a number and the whitespace around it.

    Args:
        value: The text of the number.

    Returns:
        The text without underscores, whitespace and commas.

    Raises:
        ValueError: If an underscore is not between two digits, or there is a
            comma, or whitespace inside the number.
    """
    var text = trimmed(value)
    var bytes = text.as_bytes()
    var result = String()
    var copied = 0
    for index in range(len(bytes)):
        var byte = bytes[index]
        if byte == 0x5F or byte == 0x2C or _is_whitespace(byte):
            check_mark(text, index)
            result += text[byte=copied:index]
            copied = index + 1
    result += text[byte=copied:]
    return result^


def plain_number(
    value: StringSpan, separator: String, decimal_point: String
) raises BaseError -> String:
    """Rewrites a number in the plain form, such as `1.234,5` as `1234.5`.

    Args:
        value: The text of the number.
        separator: The character that groups the digits. It can stand between
            any two digits, as not every country groups them by three. A comma
            or a point can only group the digits before the decimal point, so
            that `1,234.56` is not read as 1.23456 when the two are mixed up.
            Empty if there is none.
        decimal_point: The character between the whole part and the fraction.

    Returns:
        The number without separators and with a point as the decimal point.
        Everything else is as it was, and may still not be a number.

    Raises:
        ValueError: If one of the characters cannot be used, both are the same,
            or the text has one of them in a wrong place.
    """
    _check_declared(separator, "separator")
    _check_declared(decimal_point, "decimal_point")
    if not decimal_point:
        raise ValueError(
            message="`decimal_point` is empty.", function="plain_number()"
        )
    if separator == decimal_point:
        raise ValueError(
            message=String(
                "`separator` and `decimal_point` are both '", separator, "'."
            ),
            function="plain_number()",
        )

    var text = trimmed(value)
    var bytes = text.as_bytes()
    var length = len(bytes)
    var result = String()
    var groups_fraction = separator != "," and separator != "."
    # Where a separator may stand: not in an exponent, and not always in the
    # fraction.
    var in_fraction = False
    var in_exponent = False
    var has_digit = False
    var copied = 0
    var index = 0
    while index < length:
        var byte = bytes[index]
        if _starts_with(bytes, index, separator):
            var end = index + separator.byte_length()
            if in_exponent or not _is_between_digits(bytes, index, end):
                raise not_a_number(
                    value,
                    "The separator can only stand between two digits.",
                    "plain_number()",
                )
            if in_fraction and not groups_fraction:
                raise not_a_number(
                    value,
                    String(
                        "The separator '",
                        separator,
                        "' cannot stand after the decimal point.",
                    ),
                    "plain_number()",
                )
            result += text[byte=copied:index]
            index = end
            copied = end
            continue
        if _starts_with(bytes, index, decimal_point):
            if in_fraction:
                raise not_a_number(
                    value,
                    String(
                        "The decimal point '",
                        decimal_point,
                        "' can only appear once.",
                    ),
                    "plain_number()",
                )
            result += text[byte=copied:index]
            result += "."
            index += decimal_point.byte_length()
            copied = index
            in_fraction = True
            continue
        if byte == 0x2C or byte == 0x2E:
            raise not_a_number(
                value,
                String(
                    "'",
                    chr(Int(byte)),
                    "' is neither the separator nor the decimal point.",
                ),
                "plain_number()",
            )
        if 0x30 <= byte <= 0x39:
            has_digit = True
        elif byte == 0x65 or byte == 0x45:
            in_exponent = True
        elif byte == 0x20:
            check_mark(text, index)
        elif byte != 0x2B and byte != 0x2D and byte != 0x5F and has_digit:
            # Without a digit it may be a name, such as `inf`.
            raise invalid_character(byte, value, "plain_number()")
        index += 1
    result += text[byte=copied:length]
    return result^


def _check_declared(mark: String, name: String) raises BaseError -> None:
    """Checks that a character can be a separator or a decimal point."""
    if not mark:
        return
    var byte = mark.as_bytes()[0]
    var is_letter_or_digit = (
        0x30 <= byte <= 0x39 or 0x41 <= byte <= 0x5A or 0x61 <= byte <= 0x7A
    )
    var is_part_of_number = byte == 0x2B or byte == 0x2D or byte == 0x2F
    if mark.count_codepoints() != 1 or is_letter_or_digit or is_part_of_number:
        raise ValueError(
            message=String(
                "`",
                name,
                "` is '",
                shortened(mark),
                (
                    "', and has to be one character that is not a letter, a"
                    " digit, a sign or '/'."
                ),
            ),
            function="plain_number()",
        )


def _is_whitespace(byte: UInt8) -> Bool:
    """Whether a byte is a space, a tab or the end of a line."""
    return byte == 0x20 or 0x09 <= byte <= 0x0D


def _is_between_digits(bytes: Span[UInt8, _], start: Int, end: Int) -> Bool:
    """Whether the bytes right before `start` and at `end` are digits."""
    return (
        start > 0
        and end < len(bytes)
        and 0x30 <= bytes[start - 1] <= 0x39
        and 0x30 <= bytes[end] <= 0x39
    )


def _starts_with(bytes: Span[UInt8, _], index: Int, mark: String) -> Bool:
    """Whether the character `mark` is at a position. An empty one never is."""
    var wanted = mark.as_bytes()
    if len(wanted) == 0 or index + len(wanted) > len(bytes):
        return False
    for offset in range(len(wanted)):
        if bytes[index + offset] != wanted[offset]:
            return False
    return True


comptime MAX_SCALE: Int = Int.max // 4
"""The largest scale, in either direction, that a parsed number may have.

`Int` wraps silently, so without a bound `1E18446744073709551916` would come
out as `1E+300`. A quarter of `Int.MAX` leaves room to add or subtract two
scales, or a scale and a digit count, without wrapping, so that `BigDecimal`
can check a result's scale after it is formed.
"""


def parse_numeric_string(
    text: StringSpan,
) raises BaseError -> Tuple[List[UInt8], Int, Bool]:
    """Parse the string of a number into normalized parts.

    Uses a two-pass architecture for performance:
    - Pass 1: Structural scan to validate characters, locate sign, decimal
      point, and exponent, and count digits.
    - Pass 2: SIMD-accelerated extraction of significant digit values.

    For contiguous digit regions (the common case), Pass 2 uses SIMD to
    batch-subtract ASCII '0' (48) from 16 bytes at a time, which is
    faster than byte-by-byte processing for large numbers.

    Args:
        text: The string representation of a number.

    Returns:
        A tuple of:
        - Normalized coefficient as List[UInt8] which represents an integer.
          Each element is a digit value 0-9.
        - Scale of the number (number of decimal digits, adjusted by
          exponent).
        - Sign of the number (True if negative).

    Notes:

    Only the following characters are allowed in the input string:
    - Digits 0-9.
    - Decimal point ".". It can only appear once.
    - Negative sign "-". It can only appear before the first digit.
    - Positive sign "+". It can only appear before the first digit or after
        exponent "e" or "E".
    - Exponential notation "e" or "E". It can only appear once after the
        digits.
    - Underscore "_". It can appear between two digits, one at a time; it is
        ignored.
    - Whitespace around the number, which is ignored.

    A number with other separators or another decimal point goes through
    `plain_number()` first.

    Examples:
    ```console
    parse_numeric_string("123")             -> ([1,2,3], 0, False)
    parse_numeric_string("123.456")         -> ([1,2,3,4,5,6], 3, False)
    parse_numeric_string("123.456e3")       -> ([1,2,3,4,5,6], 0, False)
    parse_numeric_string("123.456e-3")      -> ([1,2,3,4,5,6], 6, False)
    parse_numeric_string("123.456e+10")     -> ([1,2,3,4,5,6], -7, False)
    parse_numeric_string("0.00123456")      -> ([1,2,3,4,5,6], 8, False)
    parse_numeric_string("-123")            -> ([1,2,3], 0, True)
    ```
    End of examples.

    Raises:
        ValueError: If the string is empty, contains invalid characters, or
            has malformed numeric syntax.
        OverflowError: If the exponent, or the scale it gives, is beyond
            `MAX_SCALE`.
    """

    # [Mojo Miji]
    # The syntax of numeric values in EBNF form is as follows:
    #     number ::= integer | real
    #     integer ::= (sign | epsilon) digit ((separator | epsilon) digit)*
    #     real ::= integer exponent | decimal (exponent | epsilon)
    #     decimal ::= (sign | epsilon) ((digit ((separator | epsilon) digit)*) | epsilon) '.' (digit ((separator | epsilon) digit)* | epsilon)
    #     # At least one digit must appear either before or after the decimal point.
    #     exponent ::= ('e' | 'E') (sign | epsilon) digit ((separator | epsilon) digit)*
    #     sign ::= '+' | '-'
    #     digit ::= '0' | '1' | '2' | '3' | '4' | '5' | '6' | '7' | '8' | '9'
    #     separator ::= '_'

    var value = trimmed(text)
    var value_bytes = value.as_bytes()
    var n = len(value_bytes)

    if n == 0:
        raise not_a_number(value, "Empty string.")

    var ptr = value_bytes.unsafe_ptr()

    # ==================================================================
    # Pass 1: Structural scan and validation
    #
    # Scans every byte to:
    # - Validate characters and structural constraints.
    # - Locate sign, decimal point ('.'), and exponent ('e'/'E').
    # - Count total mantissa digits, digits after decimal, and leading
    #   zeros (for determining significant digit count).
    # - Record byte positions of the first non-zero digit and the last
    #   mantissa digit (for efficient extraction in pass 2).
    # ==================================================================

    var sign: Bool = False
    var sign_read: Bool = False
    var decimal_point_pos: Int = -1
    var exponent_pos: Int = -1
    var total_mantissa_digits: Int = 0
    var digits_after_decimal: Int = 0
    var first_nonzero_byte_pos: Int = -1
    var leading_zeros: Int = 0
    var last_mantissa_digit_byte_pos: Int = -1
    var in_exponent: Bool = False
    var exponent_sign_read: Bool = False
    var last_was_separator: Bool = False

    for i in range(n):
        var c = ptr[unsafe_offset=i]

        # Check digits first (most common case for performance)
        if c >= 48 and c <= 57:  # '0'-'9'
            last_was_separator = False

            if in_exponent:
                # Once we see a digit in the exponent, no more signs allowed.
                exponent_sign_read = True
                continue

            sign_read = True
            total_mantissa_digits += 1
            last_mantissa_digit_byte_pos = i

            if decimal_point_pos != -1:
                digits_after_decimal += 1

            if c != 48 and first_nonzero_byte_pos == -1:
                first_nonzero_byte_pos = i
                leading_zeros = total_mantissa_digits - 1

        # If the char is " ", "," or "_": only "_" can be right
        elif c == 32 or c == 44 or c == 95:
            check_mark(value, i)

        # If the char is "."
        elif c == 46:
            last_was_separator = False
            if in_exponent:
                raise not_a_number(
                    value, "Decimal point cannot appear in the exponent part."
                )
            if decimal_point_pos != -1:
                raise not_a_number(value, "Decimal point can only appear once.")
            decimal_point_pos = i
            sign_read = True

        # If the char is "e" or "E"
        elif c == 101 or c == 69:
            last_was_separator = True
            if in_exponent:
                raise not_a_number(
                    value, "Exponential notation can only appear once."
                )
            if total_mantissa_digits == 0:
                raise not_a_number(
                    value, "Exponential notation must follow a number."
                )
            exponent_pos = i
            in_exponent = True

        # If the char is "-"
        elif c == 45:
            last_was_separator = True
            if in_exponent:
                if exponent_sign_read:
                    raise not_a_number(
                        value,
                        (
                            "Exponent sign can only appear once,"
                            " before exponent digits."
                        ),
                    )
                exponent_sign_read = True
            else:
                if sign_read:
                    raise not_a_number(
                        value,
                        "Minus sign can only appear once at the beginning.",
                    )
                sign = True
                sign_read = True

        # If the char is "+"
        elif c == 43:
            last_was_separator = True
            if in_exponent:
                if exponent_sign_read:
                    raise not_a_number(
                        value,
                        (
                            "Exponent sign can only appear once,"
                            " before exponent digits."
                        ),
                    )
                exponent_sign_read = True
            else:
                if sign_read:
                    raise not_a_number(
                        value,
                        "Plus sign can only appear once at the beginning.",
                    )
                sign_read = True

        else:
            raise invalid_character(c, value)

    if last_was_separator:
        raise not_a_number(
            value, "Unexpected end character in the string of the number."
        )

    if total_mantissa_digits == 0:
        raise not_a_number(
            value, "No digits found in the string of the number."
        )

    # ==================================================================
    # Parse exponent value (separate from pass 1 to keep the main loop
    # tight; exponents are always short so this adds negligible cost)
    # ==================================================================

    var raw_exponent: Int = 0
    var exponent_is_negative: Bool = False

    if exponent_pos != -1:
        for i in range(exponent_pos + 1, n):
            var c = ptr[unsafe_offset=i]
            if c >= 48 and c <= 57:
                var digit = Int(c - 48)
                if raw_exponent > (MAX_SCALE - digit) // 10:
                    raise OverflowError(
                        message=String(
                            "The exponent of the number is beyond ",
                            MAX_SCALE,
                            ".",
                        ),
                        function="parse_numeric_string()",
                    )
                raw_exponent = raw_exponent * 10 + digit
            elif c == 45:
                exponent_is_negative = True
            # '+' and '_' are skipped

    # ==================================================================
    # Compute scale
    # ==================================================================

    var scale: Int = digits_after_decimal
    if raw_exponent != 0:
        if exponent_is_negative:
            # Negative exponent increases scale
            # e.g. 123.456e-3 -> scale = 3 + 3 = 6
            if raw_exponent > MAX_SCALE - scale:
                raise OverflowError(
                    message=String(
                        "The scale of the number is beyond ", MAX_SCALE, "."
                    ),
                    function="parse_numeric_string()",
                )
            scale += raw_exponent
        else:
            # Positive exponent decreases scale
            # e.g. 1.234e8 -> scale = 3 - 8 = -5
            scale -= raw_exponent

    # ==================================================================
    # Pass 2: Extract significant mantissa digits
    #
    # The significant digits start at the first non-zero digit and end
    # at the last mantissa digit. Depending on whether the extraction
    # range contains separators or a decimal point, one of three paths
    # is taken:
    #
    #   Fast path:   contiguous pure digits      -> SIMD bulk copy
    #   Medium path: two digit runs around '.'   -> two SIMD copies
    #   Slow path:   separators present          -> byte-by-byte
    # ==================================================================

    var significant_count = total_mantissa_digits - leading_zeros
    if significant_count == 0:
        significant_count = 1  # Keep at least one zero

    # Handle all-zeros case (e.g. "0000", "0.00", "+0")
    if first_nonzero_byte_pos == -1:
        var coef = List[UInt8](capacity=1)
        coef.append(0)
        return Tuple(coef^, scale, sign)

    var extract_start = first_nonzero_byte_pos
    var extract_end = last_mantissa_digit_byte_pos + 1

    # Determine if the extraction range is contiguous (no separators).
    # If the byte span equals the expected number of significant digits
    # (plus one for '.' if present in range), the range has no separators.
    var has_decimal_in_range = (
        decimal_point_pos >= extract_start and decimal_point_pos < extract_end
    )
    var expected_byte_count = significant_count + (
        1 if has_decimal_in_range else 0
    )
    var actual_byte_count = extract_end - extract_start
    var is_contiguous = actual_byte_count == expected_byte_count

    var coef = List[UInt8](capacity=significant_count)

    if is_contiguous and not has_decimal_in_range:
        # ---- Fast path ----
        # Pure contiguous digit bytes, no separators, no decimal point.
        # Use vectorize to batch-subtract ASCII '0' (48) using SIMD.
        coef.resize(significant_count, 0)

        def convert_fast[
            simd_width: Int
        ](i: Int) {mut coef, imm value_bytes, imm extract_start}:
            coef.unsafe_ptr().unsafe_store[width=simd_width](
                i,
                value_bytes.unsafe_ptr().unsafe_load[width=simd_width](
                    extract_start + i
                )
                - SIMD[DType.uint8, simd_width](48),
            )

        vectorize[16](significant_count, convert_fast)

    elif is_contiguous and has_decimal_in_range:
        # ---- Medium path ----
        # Two contiguous digit runs separated by '.' in between.
        coef.resize(significant_count, 0)
        var before_count = decimal_point_pos - extract_start
        var after_count = extract_end - decimal_point_pos - 1

        # Region before decimal point
        if before_count > 0:

            def convert_before[
                simd_width: Int
            ](i: Int) {mut coef, imm value_bytes, imm extract_start}:
                coef.unsafe_ptr().unsafe_store[width=simd_width](
                    i,
                    value_bytes.unsafe_ptr().unsafe_load[width=simd_width](
                        extract_start + i
                    )
                    - SIMD[DType.uint8, simd_width](48),
                )

            vectorize[16](before_count, convert_before)

        # Region after decimal point
        if after_count > 0:

            def convert_after[
                simd_width: Int
            ](i: Int) {
                mut coef,
                imm value_bytes,
                imm decimal_point_pos,
                imm before_count,
            }:
                coef.unsafe_ptr().unsafe_store[width=simd_width](
                    before_count + i,
                    value_bytes.unsafe_ptr().unsafe_load[width=simd_width](
                        decimal_point_pos + 1 + i
                    )
                    - SIMD[DType.uint8, simd_width](48),
                )

            vectorize[16](after_count, convert_after)

    else:
        # ---- Slow path ----
        # Separators (underscores) present in the range.
        # Extract digit bytes one by one.
        for i in range(extract_start, extract_end):
            var c = ptr[unsafe_offset=i]
            if c >= 48 and c <= 57:
                coef.append(c - 48)

    return Tuple(coef^, scale, sign)
